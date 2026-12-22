-- 펕드 성과분석 스키마
-- raw   : 공공데이터포털 응답을 거의 그대로 보관 (재처리 원천)
-- ref   : 종목·포트폴리오·벤치마크 기준 정보
-- core  : 정제된 일별 가격
-- mart  : 수익률·성과지표·성과요인분해 결과
-- dq    : 정합성 검증 결과 이력

CREATE SCHEMA IF NOT EXISTS raw;
CREATE SCHEMA IF NOT EXISTS ref;
CREATE SCHEMA IF NOT EXISTS core;
CREATE SCHEMA IF NOT EXISTS mart;
CREATE SCHEMA IF NOT EXISTS dq;

-- ETF 시세 (금융위원회_증권상품시세정보 getETFPriceInfo)
CREATE TABLE IF NOT EXISTS raw.etf_price (
    bas_dt      varchar(8)  NOT NULL,   -- 기준일자 YYYYMMDD
    srtn_cd     varchar(12) NOT NULL,   -- 단축코드
    itms_nm     varchar(200),           -- 종목명
    clpr        varchar(30),            -- 종가
    nav         varchar(30),            -- 순자산가치(기준가)
    loaded_at   timestamptz NOT NULL DEFAULT now(),
    batch_id    varchar(40) NOT NULL,
    PRIMARY KEY (bas_dt, srtn_cd)
);

-- 지수 시세 (금융위원회_지수시세정보 getStockMarketIndex)
CREATE TABLE IF NOT EXISTS raw.index_price (
    bas_dt      varchar(8)   NOT NULL,
    idx_nm      varchar(200) NOT NULL,  -- 지수명
    clpr        varchar(30),
    loaded_at   timestamptz NOT NULL DEFAULT now(),
    batch_id    varchar(40)  NOT NULL,
    PRIMARY KEY (bas_dt, idx_nm)
);

-- 분석 대상 종목 (ETF와 지수를 한 테이블에서 관리)
CREATE TABLE IF NOT EXISTS ref.instrument (
    instrument_id   varchar(20)  PRIMARY KEY,  -- ETF 단축코드 또는 지수 코드(IDX_*)
    instrument_nm   varchar(200) NOT NULL,
    instrument_type varchar(10)  NOT NULL CHECK (instrument_type IN ('ETF', 'INDEX')),
    source_key      varchar(200) NOT NULL,     -- raw에서 찾을 키(단축코드 또는 지수명)
    sector          varchar(50)                -- 성과요인분해용 섹터
);

-- 포트폴리오 목표 비중 (월초 리밸런싱)
CREATE TABLE IF NOT EXISTS ref.portfolio_weight (
    portfolio_id  varchar(30)   NOT NULL,
    eff_month     date          NOT NULL,   -- 적용 월(1일)
    instrument_id varchar(20)   NOT NULL REFERENCES ref.instrument,
    weight        numeric(12,8) NOT NULL CHECK (weight >= 0),
    PRIMARY KEY (portfolio_id, eff_month, instrument_id)
);

-- 벤치마크 비중 (섹터 지수)
CREATE TABLE IF NOT EXISTS ref.benchmark_weight (
    benchmark_id  varchar(30)   NOT NULL,
    eff_month     date          NOT NULL,
    instrument_id varchar(20)   NOT NULL REFERENCES ref.instrument,
    weight        numeric(12,8) NOT NULL CHECK (weight >= 0),
    PRIMARY KEY (benchmark_id, eff_month, instrument_id)
);

-- 정제된 일별 가격
CREATE TABLE IF NOT EXISTS core.price_daily (
    instrument_id varchar(20)   NOT NULL REFERENCES ref.instrument,
    base_date     date          NOT NULL,
    price         numeric(20,4) NOT NULL,   -- ETF는 NAV, 지수는 종가
    PRIMARY KEY (instrument_id, base_date)
);

-- 종목 일간 수익률
CREATE TABLE IF NOT EXISTS mart.instrument_return_daily (
    instrument_id varchar(20)    NOT NULL,
    base_date     date           NOT NULL,
    prev_date     date           NOT NULL,   -- 직전 거래일
    ret           numeric(20,12) NOT NULL,   -- P_t / P_{t-1} - 1
    PRIMARY KEY (instrument_id, base_date)
);

-- 종목 월간 수익률
CREATE TABLE IF NOT EXISTS mart.instrument_return_monthly (
    instrument_id varchar(20)    NOT NULL,
    month         date           NOT NULL,   -- 그 달 1일
    ret           numeric(20,12) NOT NULL,   -- 월말 가격 / 전월말 가격 - 1
    PRIMARY KEY (instrument_id, month)
);

-- 포트폴리오·벤치마크 일간 수익률
CREATE TABLE IF NOT EXISTS mart.portfolio_return_daily (
    portfolio_id varchar(30)    NOT NULL,    -- 포트폴리오 또는 벤치마크 ID
    base_date    date           NOT NULL,
    ret          numeric(20,12) NOT NULL,
    PRIMARY KEY (portfolio_id, base_date)
);

-- 기간 성과지표
CREATE TABLE IF NOT EXISTS mart.perf_summary (
    portfolio_id      varchar(30) NOT NULL,
    benchmark_id      varchar(30) NOT NULL,
    from_date         date        NOT NULL,
    to_date           date        NOT NULL,
    n_days            integer     NOT NULL,
    cum_return        numeric(20,12),
    ann_return        numeric(20,12),
    ann_volatility    numeric(20,12),
    max_drawdown      numeric(20,12),
    sharpe            numeric(20,12),
    bm_cum_return     numeric(20,12),
    excess_return     numeric(20,12),          -- 누적 초과수익 (포트폴리오 - 벤치마크)
    tracking_error    numeric(20,12),          -- 연환산 추적오차
    information_ratio numeric(20,12),
    rf_annual         numeric(10,6) NOT NULL,  -- 샤프에 쓴 무위험수익률(연)
    calculated_at     timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (portfolio_id, benchmark_id, from_date, to_date)
);

-- 월간 Brinson-Fachler 성과요인분해 (섹터 단위)
CREATE TABLE IF NOT EXISTS mart.attribution_brinson (
    portfolio_id  varchar(30)    NOT NULL,
    benchmark_id  varchar(30)    NOT NULL,
    month         date           NOT NULL,
    sector        varchar(50)    NOT NULL,
    wp            numeric(20,12) NOT NULL,  -- 포트폴리오 섹터 비중
    wb            numeric(20,12) NOT NULL,  -- 벤치마크 섹터 비중
    rp            numeric(20,12),           -- 포트폴리오 섹터 수익률 (비중 0이면 NULL)
    rb            numeric(20,12) NOT NULL,  -- 벤치마크 섹터 수익률
    allocation    numeric(20,12) NOT NULL,  -- (wp - wb)(rb - Rb)
    selection     numeric(20,12) NOT NULL,  -- wb (rp - rb)
    interaction   numeric(20,12) NOT NULL,  -- (wp - wb)(rp - rb)
    PRIMARY KEY (portfolio_id, benchmark_id, month, sector)
);

-- 정합성 검증 결과 이력
CREATE TABLE IF NOT EXISTS dq.check_result (
    check_id   bigserial   PRIMARY KEY,
    run_at     timestamptz NOT NULL DEFAULT now(),
    rule_nm    varchar(60) NOT NULL,
    severity   varchar(10) NOT NULL CHECK (severity IN ('error', 'warn')),
    target     varchar(100),
    detail     text,
    passed     boolean     NOT NULL
);
