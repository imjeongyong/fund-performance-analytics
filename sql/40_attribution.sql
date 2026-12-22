-- 월간 Brinson-Fachler 성과요인분해 (섹터 단위)
--   배분(allocation)    = (wp - wb)(rb - Rb)
--   선택(selection)     = wb(rp - rb)
--   상호작용(interaction) = (wp - wb)(rp - rb)
--   세 효과의 합 = Rp - Rb
-- 포트폴리오가 담지 않은 섹터(wp = 0)는 rp = rb로 보아 선택·상호작용을 0으로 한다.

CREATE OR REPLACE PROCEDURE mart.sp_calc_attribution(
    p_portfolio_id text,
    p_benchmark_id text,
    p_from_month   date,
    p_to_month     date
)
LANGUAGE plpgsql AS $$
DECLARE
    v_month   date;
    v_missing text;
BEGIN
    FOR v_month IN
        SELECT DISTINCT month FROM mart.instrument_return_monthly
         WHERE month BETWEEN date_trunc('month', p_from_month) AND p_to_month
         ORDER BY month
    LOOP
        -- 포트폴리오 섹터가 벤치마크에 없으면 rb를 정할 수 없다
        SELECT string_agg(DISTINCT i.sector, ', ') INTO v_missing
          FROM ref.fn_weight_for_month(p_portfolio_id, v_month) w
          JOIN ref.instrument i USING (instrument_id)
         WHERE w.weight > 0
           AND i.sector NOT IN (SELECT bi.sector
                                  FROM ref.fn_weight_for_month(p_benchmark_id, v_month) bw
                                  JOIN ref.instrument bi USING (instrument_id));
        IF v_missing IS NOT NULL THEN
            RAISE EXCEPTION '% 벤치마크에 없는 섹터: %', v_month, v_missing;
        END IF;

        DELETE FROM mart.attribution_brinson
         WHERE portfolio_id = p_portfolio_id AND benchmark_id = p_benchmark_id
           AND month = v_month;

        INSERT INTO mart.attribution_brinson
            (portfolio_id, benchmark_id, month, sector, wp, wb, rp, rb,
             allocation, selection, interaction)
        WITH ps AS (   -- 포트폴리오 섹터별 비중·수익률
            SELECT i.sector, sum(w.weight) AS wp,
                   sum(w.weight * m.ret) / nullif(sum(w.weight), 0) AS rp,
                   count(m.ret) = count(*) AS complete
              FROM ref.fn_weight_for_month(p_portfolio_id, v_month) w
              JOIN ref.instrument i USING (instrument_id)
              LEFT JOIN mart.instrument_return_monthly m
                ON m.instrument_id = w.instrument_id AND m.month = v_month
             GROUP BY i.sector
        ),
        bs AS (        -- 벤치마크 섹터별 비중·수익률
            SELECT i.sector, sum(w.weight) AS wb,
                   sum(w.weight * m.ret) / nullif(sum(w.weight), 0) AS rb,
                   count(m.ret) = count(*) AS complete
              FROM ref.fn_weight_for_month(p_benchmark_id, v_month) w
              JOIN ref.instrument i USING (instrument_id)
              LEFT JOIN mart.instrument_return_monthly m
                ON m.instrument_id = w.instrument_id AND m.month = v_month
             GROUP BY i.sector
        ),
        s AS (         -- 벤치마크 섹터 기준으로 붙이기
            SELECT bs.sector,
                   coalesce(ps.wp, 0) AS wp,
                   bs.wb,
                   CASE WHEN coalesce(ps.wp, 0) > 0 THEN ps.rp END AS rp,
                   bs.rb,
                   coalesce(ps.complete, true) AND bs.complete AS complete
              FROM bs LEFT JOIN ps USING (sector)
        ),
        tot AS (SELECT sum(wb * rb) AS rb_total, bool_and(complete) AS complete FROM s)
        SELECT p_portfolio_id, p_benchmark_id, v_month, s.sector, s.wp, s.wb, s.rp, s.rb,
               (s.wp - s.wb) * (s.rb - tot.rb_total),
               s.wb * (coalesce(s.rp, s.rb) - s.rb),
               (s.wp - s.wb) * (coalesce(s.rp, s.rb) - s.rb)
          FROM s CROSS JOIN tot
         WHERE tot.complete;   -- 월간 수익률이 빠진 종목이 있으면 그 달은 만들지 않음
    END LOOP;
END;
$$;
