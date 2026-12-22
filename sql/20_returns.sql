-- 수익률 산출

-- 비중 테이블 두 개를 같은 모양으로 본다
CREATE OR REPLACE VIEW ref.v_weight AS
SELECT portfolio_id AS weight_set_id, eff_month, instrument_id, weight
  FROM ref.portfolio_weight
UNION ALL
SELECT benchmark_id, eff_month, instrument_id, weight
  FROM ref.benchmark_weight;

-- 그 달에 적용되는 비중: 그 달 이전(포함) 가장 최근 eff_month의 비중
CREATE OR REPLACE FUNCTION ref.fn_weight_for_month(p_weight_set_id text, p_month date)
RETURNS TABLE (instrument_id varchar, weight numeric)
LANGUAGE sql STABLE AS $$
    SELECT w.instrument_id, w.weight
      FROM ref.v_weight w
     WHERE w.weight_set_id = p_weight_set_id
       AND w.eff_month = (SELECT max(eff_month)
                            FROM ref.v_weight
                           WHERE weight_set_id = p_weight_set_id
                             AND eff_month <= p_month)
$$;

CREATE OR REPLACE PROCEDURE mart.sp_calc_instrument_returns()
LANGUAGE plpgsql AS $$
BEGIN
    -- 종목 일간: 오늘 가격 / 직전 거래일 가격 - 1
    TRUNCATE mart.instrument_return_daily;

    INSERT INTO mart.instrument_return_daily (instrument_id, base_date, prev_date, ret)
    SELECT instrument_id, base_date, prev_date, price / prev_price - 1
      FROM (SELECT instrument_id, base_date, price,
                   lag(base_date) OVER w AS prev_date,
                   lag(price)     OVER w AS prev_price
              FROM core.price_daily
            WINDOW w AS (PARTITION BY instrument_id ORDER BY base_date)) t
     WHERE prev_price IS NOT NULL;

        -- 종목 월간: 이번 달 마지막 가격 / 지난달 마지막 가격 - 1
    TRUNCATE mart.instrument_return_monthly;

    INSERT INTO mart.instrument_return_monthly (instrument_id, month, ret)
    SELECT instrument_id, month, end_price / prev_end_price - 1
      FROM (SELECT instrument_id, month, end_price,
                   lag(end_price) OVER w AS prev_end_price,
                   lag(month)     OVER w AS prev_month
              FROM (SELECT DISTINCT ON (instrument_id, date_trunc('month', base_date))
                           instrument_id,
                           date_trunc('month', base_date)::date AS month,
                           price AS end_price
                      FROM core.price_daily
                     ORDER BY instrument_id, date_trunc('month', base_date), base_date DESC
                   ) m
            WINDOW w AS (PARTITION BY instrument_id ORDER BY month)) t
     WHERE prev_end_price IS NOT NULL
       AND prev_month = (month - interval '1 month')::date;  -- 중간에 빈 달이 있으면 계산 안 함
END;
$$;

-- 포트폴리오(또는 벤치마크) 일간 수익률
-- 월초 비중으로 리밸런싱, 월중에는 buy-and-hold
CREATE OR REPLACE PROCEDURE mart.sp_calc_portfolio_returns(p_weight_set_id text)
LANGUAGE plpgsql AS $$
DECLARE
    v_cnt integer;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM ref.v_weight WHERE weight_set_id = p_weight_set_id) THEN
        RAISE EXCEPTION '비중이 없는 포트폴리오/벤치마크: %', p_weight_set_id;
    END IF;

    DELETE FROM mart.portfolio_return_daily WHERE portfolio_id = p_weight_set_id;

    INSERT INTO mart.portfolio_return_daily (portfolio_id, base_date, ret)
    WITH months AS (       -- ① 가격이 있는 달 목록
        SELECT DISTINCT date_trunc('month', base_date)::date AS month
          FROM core.price_daily
    ),
    w AS (                 -- ② 달마다 적용할 비중
        SELECT m.month, fw.instrument_id, fw.weight
          FROM months m
          CROSS JOIN LATERAL ref.fn_weight_for_month(p_weight_set_id, m.month) fw
    ),
    base AS (              -- ③ 월초 기준가 = 전월 마지막 가격
        SELECT w.month, w.instrument_id, w.weight,
               (SELECT p.price FROM core.price_daily p
                 WHERE p.instrument_id = w.instrument_id
                   AND p.base_date < w.month
                 ORDER BY p.base_date DESC LIMIT 1) AS base_price
          FROM w
    ),
    v AS (                 -- ④ 날마다 포트폴리오 가치 (월초 = 1)
        SELECT p.base_date, b.month,
               sum(b.weight * p.price / b.base_price) AS value,
               count(*) AS n_priced,
               (SELECT count(*) FROM base b2 WHERE b2.month = b.month) AS n_members
          FROM base b
          JOIN core.price_daily p
            ON p.instrument_id = b.instrument_id
           AND date_trunc('month', p.base_date)::date = b.month
         WHERE b.base_price IS NOT NULL
         GROUP BY p.base_date, b.month
    )
    SELECT p_weight_set_id, base_date,
           value / coalesce(lag(value) OVER (PARTITION BY month ORDER BY base_date), 1) - 1
      FROM v
     WHERE n_priced = n_members;   -- 구성 종목 가격이 모두 있는 날만

    GET DIAGNOSTICS v_cnt = ROW_COUNT;
    RAISE NOTICE '% 일간 수익률 %건', p_weight_set_id, v_cnt;
END;
$$;
