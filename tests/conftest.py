import os

import pytest

from fpa.db import connect, install

TEST_URL = os.environ.get(
    "TEST_DATABASE_URL", "postgresql://postgres:postgres@localhost:5434/fpa_test")


@pytest.fixture
def conn():
    """테스트마다 빈 스키마에서 시작한다 (테스트 전용 DB라서 지워도 안전)."""
    c = connect(TEST_URL)
    c.execute("DROP SCHEMA IF EXISTS raw, ref, core, mart, dq CASCADE")
    install(c)
    yield c
    c.close()


# 손으로 검산한 예시 (11/30 가격이 12월 기준가)
#              11/30  12/01  12/02  12/03   12월
# ETF A (IT)    100    110     99   104.5   +4.5%
# ETF B (FIN)    50     50     51     51    +2.0%
# 지수 IA (IT)  1000   1050   1000   1030   +3.0%
# 지수 IB (FIN)  200    202    204    204   +2.0%
# 포트폴리오 A 60% / B 40% → Rp 3.5%,  벤치마크 IA 50% / IB 50% → Rb 2.5%
DATES = ["20261130", "20261201", "20261202", "20261203"]
PRICES = {
    "A":  ("ETF",   "000001", "IT",  ["100", "110", "99", "104.5"]),
    "B":  ("ETF",   "000002", "FIN", ["50", "50", "51", "51"]),
    "IA": ("INDEX", "IDX A",  "IT",  ["1000", "1050", "1000", "1030"]),
    "IB": ("INDEX", "IDX B",  "FIN", ["200", "202", "204", "204"]),
}


def seed_example(conn, prices=PRICES):
    """raw와 ref에 예시 데이터를 넣는다."""
    for iid, (typ, key, sector, px) in prices.items():
        conn.execute("INSERT INTO ref.instrument VALUES (%s, %s, %s, %s, %s)",
                     (iid, iid, typ, key, sector))
        for d, p in zip(DATES, px):
            if p is None:
                continue
            if typ == "ETF":
                conn.execute("INSERT INTO raw.etf_price (bas_dt, srtn_cd, nav, batch_id) "
                             "VALUES (%s, %s, %s, 't')", (d, key, p))
            else:
                conn.execute("INSERT INTO raw.index_price (bas_dt, idx_nm, clpr, batch_id) "
                             "VALUES (%s, %s, %s, 't')", (d, key, p))
    conn.execute("INSERT INTO ref.portfolio_weight VALUES "
                 "('P', '2026-11-01', 'A', 0.6), ('P', '2026-11-01', 'B', 0.4)")
    conn.execute("INSERT INTO ref.benchmark_weight VALUES "
                 "('BM', '2026-11-01', 'IA', 0.5), ('BM', '2026-11-01', 'IB', 0.5)")


def run_all(conn):
    """적재 → 수익률 → 성과지표 → 요인분해 → 정합성. 실패한 error 규칙 수를 돌려준다."""
    conn.execute("CALL core.sp_load_price('2026-11-01', '2026-12-31')")
    conn.execute("CALL mart.sp_calc_instrument_returns()")
    conn.execute("CALL mart.sp_calc_portfolio_returns('P')")
    conn.execute("CALL mart.sp_calc_portfolio_returns('BM')")
    conn.execute("CALL mart.sp_calc_perf_summary('P', 'BM', '2026-12-01', '2026-12-31', 0.03)")
    conn.execute("CALL mart.sp_calc_attribution('P', 'BM', '2026-12-01', '2026-12-31')")
    return conn.execute(
        "SELECT dq.fn_run_checks('P', 'BM', '2026-12-01', '2026-12-31')").fetchone()[0]
