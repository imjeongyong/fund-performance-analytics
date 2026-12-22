-- 기간 성과지표 (연환산 252 거래일, 표준편차는 표본 stddev_samp)
CREATE OR REPLACE PROCEDURE mart.sp_calc_perf_summary(
    p_portfolio_id text,
    p_benchmark_id text,
    p_from         date,
    p_to           date,
    p_rf_annual    numeric      -- 무위험수익률(연). 예: 0.0275
)
LANGUAGE plpgsql AS $$
DECLARE
    r record;
BEGIN
    -- 1) 포트폴리오·벤치마크 일간 수익률을 같은 날짜로 붙이고 기본 통계 계산
    WITH d AS (
        SELECT p.base_date, p.ret AS rp, b.ret AS rb
          FROM mart.portfolio_return_daily p
          JOIN mart.portfolio_return_daily b
            ON b.base_date = p.base_date AND b.portfolio_id = p_benchmark_id
         WHERE p.portfolio_id = p_portfolio_id
           AND p.base_date BETWEEN p_from AND p_to
    ),
    wealth AS (   -- 누적 가치 (시작 = 1)
        SELECT base_date,
               exp(sum(ln(1 + rp)) OVER (ORDER BY base_date)) AS wp
          FROM d
    ),
    dd AS (       -- 그날까지 최고 가치 대비 낙폭
        SELECT wp / greatest(1, max(wp) OVER (ORDER BY base_date)) - 1 AS drawdown
          FROM wealth
    )
    SELECT count(*)                          AS n,
           exp(sum(ln(1 + rp))) - 1          AS cum_p,
           exp(sum(ln(1 + rb))) - 1          AS cum_b,
           stddev_samp(rp) * sqrt(252)       AS vol_p,
           stddev_samp(rp - rb) * sqrt(252)  AS te,
           (SELECT min(drawdown) FROM dd)    AS mdd
      INTO r
      FROM d;

    IF r.n < 2 THEN
        RAISE WARNING '% ~ %: 공통 수익률이 %일뿐이라 계산하지 않음', p_from, p_to, r.n;
        RETURN;
    END IF;

    -- 2) 같은 키의 이전 결과를 지우고 다시 넣기 (멱등)
    DELETE FROM mart.perf_summary
     WHERE portfolio_id = p_portfolio_id AND benchmark_id = p_benchmark_id
       AND from_date = p_from AND to_date = p_to;

    INSERT INTO mart.perf_summary (
        portfolio_id, benchmark_id, from_date, to_date, n_days,
        cum_return, ann_return, ann_volatility, max_drawdown, sharpe,
        bm_cum_return, excess_return, tracking_error, information_ratio, rf_annual)
    SELECT p_portfolio_id, p_benchmark_id, p_from, p_to, r.n,
           r.cum_p,
           a.ann_p,
           r.vol_p,
           least(r.mdd, 0),
           (a.ann_p - p_rf_annual) / nullif(r.vol_p, 0),
           r.cum_b,
           r.cum_p - r.cum_b,
           r.te,
           (a.ann_p - a.ann_b) / nullif(r.te, 0),
           p_rf_annual
      FROM (SELECT power(1 + r.cum_p, 252.0 / r.n) - 1 AS ann_p,
                   power(1 + r.cum_b, 252.0 / r.n) - 1 AS ann_b) a;
END;
$$;
