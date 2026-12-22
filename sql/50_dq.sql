-- 정합성 검증. 결과는 dq.check_result에 이력으로 쌓고, 실패한 error 규칙 수를 돌려준다.
--   weights_sum_to_one     (error) 비중 합계 = 1
--   raw_core_count         (error) raw 대상 종목 행 수 = core 행 수
--   missing_price_day      (warn)  다른 종목은 가격이 있는 날에 빠진 종목
--   return_spike           (warn)  일간 수익률 절댓값 15% 초과
--   attribution_reconciles (error) 매월 Σ(세 효과) = 일간 복리로 구한 Rp - Rb
--   month_coverage         (error) 기간 내 모든 달에 수익률과 요인분해가 있는지

CREATE OR REPLACE FUNCTION dq.fn_run_checks(
    p_portfolio_id text, p_benchmark_id text, p_from date, p_to date)
RETURNS integer
LANGUAGE plpgsql AS $$
DECLARE
    v_run_at timestamptz := clock_timestamp();
    v_failed integer;
BEGIN
    -- 1. 비중 합계
    INSERT INTO dq.check_result (run_at, rule_nm, severity, target, detail, passed)
    SELECT v_run_at, 'weights_sum_to_one', 'error',
           weight_set_id || ' ' || eff_month,
           'sum=' || round(sum(weight), 8),
           abs(sum(weight) - 1) < 1e-8
      FROM ref.v_weight
     WHERE weight_set_id IN (p_portfolio_id, p_benchmark_id)
     GROUP BY weight_set_id, eff_month;

    -- 2. raw ↔ core 건수 대사
    INSERT INTO dq.check_result (run_at, rule_nm, severity, target, detail, passed)
    SELECT v_run_at, 'raw_core_count', 'error', r.instrument_id,
           'raw=' || r.n || ' core=' || coalesce(c.n, 0),
           r.n = coalesce(c.n, 0)
      FROM (SELECT i.instrument_id, count(*) AS n
              FROM ref.instrument i
              JOIN raw.etf_price e ON i.instrument_type = 'ETF' AND e.srtn_cd = i.source_key
             GROUP BY i.instrument_id
            UNION ALL
            SELECT i.instrument_id, count(*)
              FROM ref.instrument i
              JOIN raw.index_price x ON i.instrument_type = 'INDEX' AND x.idx_nm = i.source_key
             GROUP BY i.instrument_id) r
      LEFT JOIN (SELECT instrument_id, count(*) AS n
                   FROM core.price_daily GROUP BY instrument_id) c
        USING (instrument_id);

    -- 3. 빠진 거래일 (어느 종목이든 가격이 있는 날을 거래일로 본다)
    INSERT INTO dq.check_result (run_at, rule_nm, severity, target, detail, passed)
    SELECT v_run_at, 'missing_price_day', 'warn', i.instrument_id,
           'missing=' || count(*) || ' first=' || min(cal.base_date),
           false
      FROM (SELECT DISTINCT base_date FROM core.price_daily) cal
      CROSS JOIN (SELECT instrument_id, min(base_date) AS first_dt, max(base_date) AS last_dt
                    FROM core.price_daily GROUP BY instrument_id) i
     WHERE cal.base_date BETWEEN i.first_dt AND i.last_dt
       AND NOT EXISTS (SELECT 1 FROM core.price_daily p
                        WHERE p.instrument_id = i.instrument_id
                          AND p.base_date = cal.base_date)
     GROUP BY i.instrument_id;

    -- 4. 수익률 급변
    INSERT INTO dq.check_result (run_at, rule_nm, severity, target, detail, passed)
    SELECT v_run_at, 'return_spike', 'warn', instrument_id || ' ' || base_date,
           'ret=' || round(ret, 6), false
      FROM mart.instrument_return_daily
     WHERE abs(ret) > 0.15;

    -- 5. 요인분해 합계 = 초과수익 (월간 가중합이 아닌 일간 복리 경로와 대사)
    INSERT INTO dq.check_result (run_at, rule_nm, severity, target, detail, passed)
    SELECT v_run_at, 'attribution_reconciles', 'error',
           p_portfolio_id || ' vs ' || p_benchmark_id || ' ' || a.month,
           'effects=' || round(a.effects, 10) || ' excess=' || round(d.excess, 10),
           abs(a.effects - d.excess) < 1e-9
      FROM (SELECT month, sum(allocation + selection + interaction) AS effects
              FROM mart.attribution_brinson
             WHERE portfolio_id = p_portfolio_id AND benchmark_id = p_benchmark_id
             GROUP BY month) a
      JOIN (SELECT date_trunc('month', base_date)::date AS month,
                   exp(sum(ln(1 + ret)) FILTER (WHERE portfolio_id = p_portfolio_id))
                 - exp(sum(ln(1 + ret)) FILTER (WHERE portfolio_id = p_benchmark_id)) AS excess
              FROM mart.portfolio_return_daily
             WHERE portfolio_id IN (p_portfolio_id, p_benchmark_id)
             GROUP BY 1) d
        USING (month);

    -- 6. 기간 내 월 누락
    INSERT INTO dq.check_result (run_at, rule_nm, severity, target, detail, passed)
    SELECT v_run_at, 'month_coverage', 'error',
           p_portfolio_id || ' vs ' || p_benchmark_id || ' ' || m.month,
           'checked portfolio/benchmark returns and attribution',
           EXISTS (SELECT 1 FROM mart.portfolio_return_daily
                    WHERE portfolio_id = p_portfolio_id
                      AND date_trunc('month', base_date) = m.month)
       AND EXISTS (SELECT 1 FROM mart.portfolio_return_daily
                    WHERE portfolio_id = p_benchmark_id
                      AND date_trunc('month', base_date) = m.month)
       AND EXISTS (SELECT 1 FROM mart.attribution_brinson
                    WHERE portfolio_id = p_portfolio_id AND benchmark_id = p_benchmark_id
                      AND month = m.month)
      FROM (SELECT DISTINCT date_trunc('month', base_date)::date AS month
              FROM core.price_daily
             WHERE base_date BETWEEN p_from AND p_to) m;

    SELECT count(*) INTO v_failed
      FROM dq.check_result
     WHERE run_at = v_run_at AND severity = 'error' AND NOT passed;
    RETURN v_failed;
END;
$$;
