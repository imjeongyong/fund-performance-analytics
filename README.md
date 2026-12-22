# 펀드 성과분석 파이프라인 (PostgreSQL · PL/pgSQL)

섹터 ETF로 만든 모델 포트폴리오의 1년 성과를 **벤치마크 대비 초과수익, 위험지표, Brinson 성과요인분해**로 분석하는 SQL 중심 데이터 파이프라인입니다. 공공데이터포털(금융위원회) 시세를 수집해 raw → core → mart로 적재하고, 모든 계산은 PL/pgSQL 프로시저로 수행하며, 정합성 규칙 6개로 결과를 검증합니다.

![tests](https://github.com/imjeongyong/fund-performance-analytics/actions/workflows/tests.yml/badge.svg)

## 질문

> IT 섹터 비중을 늘린 모델 포트폴리오가 코스피 200 섹터 동일가중 벤치마크를 앞섰는가?
> 앞섰다면 그 초과수익은 **섹터 배분** 덕인가, **섹터 내 선택** 덕인가?

| 구분 | 구성 |
| --- | --- |
| 포트폴리오 `MODEL_OW_IT` | TIGER 200 섹터 ETF 5종: IT 35%, 금융 25%, 경기소비재 15%, 산업재 15%, 헬스케어 10% |
| 벤치마크 `K200_SECTOR_EW` | 코스피 200 섹터지수 5개 각 20% (각 ETF의 기초지수. API 응답 `bssIdxIdxNm`으로 확인) |
| 리밸런싱 | 매월 초 목표 비중으로 재조정, 월중에는 buy-and-hold |
| 기간 | 2025-12-01 ~ 2026-11-30 (244영업일) |

## 결과

| 지표 | 포트폴리오 | 벤치마크 |
| --- | --- | --- |
| 누적 수익률 | **44.6%** | 28.3% |
| 초과수익 | **+16.3%p** | |
| 연환산 변동성 | 45.0% | |
| 최대낙폭 (MDD) | −37.5% | |
| 샤프지수 | 0.96 | |
| 추적오차 | 9.7% | |
| 정보비율 | **1.75** | |

샤프지수 계산에는 분석 기간(2025-12 ~ 2026-11) CD 91일물 금리 월평균 12개의 평균 `2.95%`를 무위험수익률로 사용했습니다(한국은행 ECOS 시장금리).

### 성과요인분해 (월간 Brinson-Fachler, 12개월 합계)

| 섹터 | 배분 효과 | 선택 효과 | 상호작용 | 합계 |
| --- | --- | --- | --- | --- |
| 정보기술 | +12.30%p | −0.35%p | −0.26%p | +11.69%p |
| 헬스케어 | +4.09%p | −0.12%p | +0.06%p | +4.03%p |
| 산업재 | +1.29%p | −0.45%p | +0.11%p | +0.95%p |
| 경기소비재 | 0.00%p | +0.06%p | −0.01%p | +0.04%p |
| 금융 | −0.76%p | +0.04%p | +0.01%p | −0.71%p |
| **합계** | **+16.92%p** | **−0.82%p** | **−0.09%p** | **+16.00%p** |

**해석**

- 초과수익은 대부분 **섹터 배분**에서 나왔습니다. IT 비중 확대(+12.3%p)와 부진한 헬스케어 비중 축소(+4.1%p)가 핵심입니다.
- **선택 효과는 −0.8%p**입니다. 각 섹터 ETF가 해당 기초지수를 약간 밑돌았다는 뜻으로, 운용보수와 추적오차 비용으로 볼 수 있습니다.
- 위험도 컸습니다. 변동성 45%, MDD −37.5%로, 초과수익이 IT 섹터 집중에서 나온 만큼 집중 위험도 함께 감수했습니다.
- 12개월 효과 합계(16.00%p)와 누적 초과수익(16.25%p)의 차이는 월간 효과를 단순 합산했기 때문입니다(아래 한계 참고). **월 단위로는 세 효과의 합이 초과수익과 1e-9 이내로 일치**한다는 점을 정합성 규칙으로 검증했습니다.

## 아키텍처

```
공공데이터포털 API ─(collect.py)→ raw ─(sp_load_price)→ core ─(수익률·성과·분해 프로시저)→ mart
                                    ↑                                                    │
                              ref (seeds CSV)                          dq.fn_run_checks ←┘
```

| 계층 | 역할 | 주요 객체 |
| --- | --- | --- |
| raw | API 응답을 문자열 그대로 보관 (재처리 원천) | `raw.etf_price`, `raw.index_price` |
| ref | 종목·비중 기준 정보 (`seeds/*.csv`) | `ref.instrument`, `ref.portfolio_weight`, `ref.benchmark_weight` |
| core | 정제 가격 (ETF는 NAV, 지수는 종가) | `core.price_daily` |
| mart | 수익률, 성과지표 9종, 성과요인분해 | `mart.instrument_return_daily/monthly`, `mart.portfolio_return_daily`, `mart.perf_summary`, `mart.attribution_brinson` |
| dq | 정합성 검증 이력 | `dq.check_result` |

## 정합성 규칙

| 규칙 | 등급 | 내용 |
| --- | --- | --- |
| weights_sum_to_one | error | 비중 합계 = 1 |
| raw_core_count | error | raw 대상 행 수 = core 행 수 (변환 실패·누락 탐지) |
| attribution_reconciles | error | 매월 Σ(배분+선택+상호작용) = 일간 수익률을 복리로 묶은 초과수익 (서로 다른 계산 경로 대사, 허용 오차 1e-9) |
| month_coverage | error | 분석 기간의 모든 달에 수익률과 요인분해가 빠짐없이 있음 |
| missing_price_day | warn | 다른 종목의 가격은 있는데 특정 종목만 빠진 날 |
| return_spike | warn | 일간 수익률 ±15% 초과 |

실데이터 실행 결과 error 36건 모두 통과. warn 2건은 2026-07-31 TIGER 200 IT(+25.7%)와 해당 기초지수인 코스피 200 정보기술(+25.2%)이 **같은 날 함께** 움직인 건으로, 데이터 오류가 아닌 시장 움직임으로 판단했습니다.

## 설계 결정

- **raw는 전부 문자열:** 이상한 값이 와도 적재는 성공시키고, 숫자 변환은 core에서 합니다. 변환 실패 건수는 `raw_core_count`가 잡습니다.
- **멱등 적재:** raw는 PK 기준 upsert, core는 기간 단위 delete-insert. 같은 기간을 몇 번 돌려도 결과가 같습니다.
- **형변환 순서 보장:** `fn_is_numeric(x) AND x::numeric > 0` 대신 `CASE`를 씁니다. WHERE 조건의 평가 순서는 보장되지 않기 때문입니다.
- **numeric 사용:** 비중·수익률에 float를 쓰지 않습니다(수익률 `numeric(20,12)`).
- **월초 리밸런싱 + 월중 buy-and-hold:** 매일 같은 비중을 곱하지 않고 포트폴리오 가치를 직접 추적합니다. 그래야 월간 수익률 = Σ 월초 비중 × 종목 월간 수익률이 정확히 성립하고, Brinson 분해가 초과수익과 맞아떨어집니다.
- **틀린 숫자보다 빈칸:** 전월 말 기준가가 없거나 구성 종목 가격이 빠진 날·달은 계산하지 않고, `month_coverage`가 error로 보고합니다.
- **무위험수익률은 필수 인자:** 코드에 고정하지 않고 실행할 때 입력받아 결과 행(`rf_annual`)에 함께 저장합니다.
- **연환산 252영업일, 표준편차는 표본(`stddev_samp`).**

## 실행

```bash
docker compose up -d                     # PostgreSQL 16 (localhost:5434)
python -m venv .venv && .venv\Scripts\activate
pip install -r requirements.txt && pip install -e .
cp .env.example .env                     # DATA_GO_KR_KEY에 공공데이터포털 일반 인증키(Decoding)

python -m fpa.collect --check-names                      # seeds 코드·지수명 확인
python -m fpa.collect --from 2025-11-01 --to 2026-11-30  # 첫 달 기준가를 위해 한 달 앞부터
python -m fpa.pipeline --from 2025-12-01 --to 2026-11-30 \
    --portfolio MODEL_OW_IT --benchmark K200_SECTOR_EW --rf 0.029467
python -m pytest -q                                      # 손 검산 예시 기반 테스트 7종
```

## 한계

- **ETF NAV vs 가격지수:** ETF NAV는 분배금 지급일에 떨어지지만 벤치마크(가격지수)는 배당을 반영하지 않아, 선택 효과가 소폭 불리하게 나올 수 있습니다.
- **다기간 연결 미적용:** 월간 효과를 단순 합산했습니다. Carino 등 연결(linking) 기법을 쓰면 12개월 합계를 누적 초과수익과 정확히 맞출 수 있습니다.
- **섹터 5개만 사용:** 코스피 200 전체가 아닌 5개 섹터 지수로 만든 벤치마크입니다.
- **거래비용·세금 미반영.**

## 참고: Oracle / Tibero로 옮길 때

| PostgreSQL | Oracle / Tibero |
| --- | --- |
| `GET DIAGNOSTICS v = ROW_COUNT` | `v := SQL%ROWCOUNT` |
| `RAISE NOTICE` / `RAISE EXCEPTION` | `DBMS_OUTPUT.PUT_LINE` / `RAISE_APPLICATION_ERROR` |
| `DISTINCT ON (key) … ORDER BY key, d DESC` | `ROW_NUMBER() OVER (PARTITION BY key ORDER BY d DESC) = 1` |
| `date_trunc('month', d)` | `TRUNC(d, 'MM')` |
| `RETURNS TABLE (…)` 함수 | `PIPELINED` 테이블 함수 |
| `CROSS JOIN LATERAL f(x)` | `CROSS APPLY` |
| `sum(x) FILTER (WHERE …)` | `SUM(CASE WHEN … THEN x END)` |
| `INSERT … ON CONFLICT DO UPDATE` | `MERGE INTO … WHEN MATCHED THEN UPDATE` |
| `WINDOW w AS (…)` | `OVER (…)` 반복 |

## 데이터 출처

- 금융위원회_증권상품시세정보 `GetSecuritiesProductInfoService_V3/getETFPriceInfo_V3` (공공데이터포털)
- 금융위원회_지수시세정보 `GetMarketIndexInfoService_V3/getStockMarketIndex_V3` (공공데이터포털)
