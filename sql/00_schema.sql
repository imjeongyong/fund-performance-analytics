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
