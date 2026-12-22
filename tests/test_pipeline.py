from pytest import approx

from conftest import PRICES, run_all, seed_example


def q(conn, sql):
    return conn.execute(sql).fetchall()


def test_load_is_idempotent(conn):
    seed_example(conn)
    for _ in range(2):
        conn.execute("CALL core.sp_load_price('2026-11-01', '2026-12-31')")
    assert q(conn, "SELECT count(*) FROM core.price_daily")[0][0] == 16


def test_load_skips_non_numeric_price(conn):
    prices = dict(PRICES)
    prices["A"] = ("ETF", "000001", "IT", ["100", "-", "99", "104.5"])
    seed_example(conn, prices=prices)
    conn.execute("CALL core.sp_load_price('2026-11-01', '2026-12-31')")
    assert q(conn, "SELECT count(*) FROM core.price_daily WHERE instrument_id = 'A'")[0][0] == 3


def test_portfolio_daily_returns(conn):
    seed_example(conn)
    run_all(conn)
    rets = [float(r) for (r,) in q(conn, "SELECT ret FROM mart.portfolio_return_daily "
                                          "WHERE portfolio_id = 'P' ORDER BY base_date")]
    assert rets == approx([0.06, 1.002 / 1.06 - 1, 1.035 / 1.002 - 1])


def test_perf_summary(conn):
    seed_example(conn)
    run_all(conn)
    cum, bm, excess, mdd = q(conn, "SELECT cum_return, bm_cum_return, excess_return, "
                                   "max_drawdown FROM mart.perf_summary")[0]
    assert float(cum) == approx(0.035)
    assert float(bm) == approx(0.025)
    assert float(excess) == approx(0.01)
    assert float(mdd) == approx(1.002 / 1.06 - 1)


def test_brinson_matches_hand_calculation(conn):
    seed_example(conn)
    run_all(conn)
    e = {s: (float(a), float(b), float(c)) for s, a, b, c in q(
        conn, "SELECT sector, allocation, selection, interaction FROM mart.attribution_brinson")}
    assert e["IT"] == approx((0.0005, 0.0075, 0.0015))
    assert e["FIN"] == approx((0.0005, 0.0, 0.0))


def test_all_error_rules_pass(conn):
    seed_example(conn)
    assert run_all(conn) == 0


def test_missing_base_price_is_caught(conn):
    prices = dict(PRICES)
    prices["B"] = ("ETF", "000002", "FIN", [None, "50", "51", "51"])  # 11/30 기준가 없음
    seed_example(conn, prices=prices)
    assert run_all(conn) > 0   # 틀린 숫자 대신 빈칸 → month_coverage가 잡는다
    