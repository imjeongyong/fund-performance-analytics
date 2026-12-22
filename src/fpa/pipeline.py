"""raw → core → mart → dq를 순서대로 실행한다.

    python -m fpa.pipeline --from 2025-12-01 --to 2026-11-30 \
        --portfolio MODEL_OW_IT --benchmark K200_SECTOR_EW --rf 0.028
"""
import argparse
from datetime import date

from fpa.db import connect, install, load_seeds


def prev_month_start(d: date) -> date:
    return date(d.year - 1, 12, 1) if d.month == 1 else date(d.year, d.month - 1, 1)


def run(conn, d_from: date, d_to: date, portfolio: str, benchmark: str, rf: float) -> int:
    # 첫 달 수익률의 기준가(전월 말 가격)가 필요하므로 적재는 한 달 앞에서 시작한다
    conn.execute("CALL core.sp_load_price(%s::date, %s::date)", (prev_month_start(d_from), d_to))
    conn.execute("CALL mart.sp_calc_instrument_returns()")
    conn.execute("CALL mart.sp_calc_portfolio_returns(%s::text)", (portfolio,))
    conn.execute("CALL mart.sp_calc_portfolio_returns(%s::text)", (benchmark,))
    conn.execute("CALL mart.sp_calc_perf_summary(%s::text, %s::text, %s::date, %s::date, %s::numeric)",
                 (portfolio, benchmark, d_from, d_to, rf))
    conn.execute("CALL mart.sp_calc_attribution(%s::text, %s::text, %s::date, %s::date)",
                 (portfolio, benchmark, d_from, d_to))
    return conn.execute("SELECT dq.fn_run_checks(%s::text, %s::text, %s::date, %s::date)",
                        (portfolio, benchmark, d_from, d_to)).fetchone()[0]


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--from", dest="d_from", type=date.fromisoformat, required=True)
    ap.add_argument("--to", dest="d_to", type=date.fromisoformat, required=True)
    ap.add_argument("--portfolio", required=True)
    ap.add_argument("--benchmark", required=True)
    ap.add_argument("--rf", type=float, required=True, help="연 무위험수익률 (예: 0.028)")
    a = ap.parse_args()

    with connect() as conn:
        install(conn)
        load_seeds(conn)
        failed = run(conn, a.d_from, a.d_to, a.portfolio, a.benchmark, a.rf)
    print(f"정합성 error 실패 {failed}건")
    raise SystemExit(1 if failed else 0)


if __name__ == "__main__":
    main()
