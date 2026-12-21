-- raw → core 적재
-- 기간 단위 delete-insert라서 같은 기간을 다시 돌려도 결과가 같다(멱등).

-- 문자열이 숫자 형식인지 검사
CREATE OR REPLACE FUNCTION core.fn_is_numeric(p_text text)
RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
    SELECT p_text ~ '^\s*-?[0-9]+(\.[0-9]+)?\s*$'
$$;

CREATE OR REPLACE PROCEDURE core.sp_load_price(p_from date, p_to date)
LANGUAGE plpgsql AS $$
DECLARE
    v_deleted  integer;
    v_inserted integer;
BEGIN
    IF p_from > p_to THEN
        RAISE EXCEPTION 'p_from(%)이 p_to(%)보다 늦습니다', p_from, p_to;
    END IF;

    -- 1) 대상 기간을 먼저 지운다
    DELETE FROM core.price_daily
     WHERE base_date BETWEEN p_from AND p_to;
    GET DIAGNOSTICS v_deleted = ROW_COUNT;

    -- 2) ETF(NAV)와 지수(종가)를 같은 모양으로 넣는다
    INSERT INTO core.price_daily (instrument_id, base_date, price)
    SELECT i.instrument_id,
           to_date(e.bas_dt, 'YYYYMMDD'),
           e.nav::numeric
      FROM raw.etf_price e
      JOIN ref.instrument i
        ON i.instrument_type = 'ETF' AND i.source_key = e.srtn_cd
     WHERE to_date(e.bas_dt, 'YYYYMMDD') BETWEEN p_from AND p_to
       AND CASE WHEN core.fn_is_numeric(e.nav)
                THEN e.nav::numeric > 0 ELSE false END
    UNION ALL
    SELECT i.instrument_id,
           to_date(x.bas_dt, 'YYYYMMDD'),
           x.clpr::numeric
      FROM raw.index_price x
      JOIN ref.instrument i
        ON i.instrument_type = 'INDEX' AND i.source_key = x.idx_nm
     WHERE to_date(x.bas_dt, 'YYYYMMDD') BETWEEN p_from AND p_to
       AND CASE WHEN core.fn_is_numeric(x.clpr)
                THEN x.clpr::numeric > 0 ELSE false END;
    GET DIAGNOSTICS v_inserted = ROW_COUNT;

    RAISE NOTICE 'core.price_daily % ~ %: 삭제 %건, 적재 %건',
                 p_from, p_to, v_deleted, v_inserted;
END;
$$;
