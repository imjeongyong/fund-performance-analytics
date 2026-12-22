"""공공데이터포털(금융위원회) 시세 수집 → raw 테이블 적재.

    python -m fpa.collect --check-names
    python -m fpa.collect --from 2025-11-01 --to 2026-11-30

키는 .env의 DATA_GO_KR_KEY(일반 인증키, Decoding)로만 받는다.
"""
import argparse
import json
import os
import time
import urllib.parse
import urllib.request
from datetime import date, datetime, timedelta

from fpa.db import connect, install, load_seeds

# 2026-12 확인: V3 서비스. 경로에 /service 없음, 기능 이름 끝에 _V3
BASE = "https://apis.data.go.kr/1160100"
ETF_URL = f"{BASE}/GetSecuritiesProductInfoService_V3/getETFPriceInfo_V3"
INDEX_URL = f"{BASE}/GetMarketIndexInfoService_V3/getStockMarketIndex_V3"
PAGE_SIZE = 1000


def fetch_all(url: str, params: dict) -> list[dict]:
    """페이지를 넘기며 전부 가져온다."""
    items, page = [], 1
    while True:
        q = {"serviceKey": os.environ["DATA_GO_KR_KEY"], "resultType": "json",
             "numOfRows": PAGE_SIZE, "pageNo": page, **params}
        with urllib.request.urlopen(f"{url}?{urllib.parse.urlencode(q)}", timeout=30) as resp:
            body = json.load(resp)["response"]["body"]
        got = body["items"]["item"] if body.get("items") else []
        items.extend(got if isinstance(got, list) else [got])
        if page * PAGE_SIZE >= int(body.get("totalCount", 0)):
            return items
        page += 1
        time.sleep(0.2)


def ymd(d: date) -> str:
    return d.strftime("%Y%m%d")


def collect(conn, d_from: date, d_to: date) -> None:
    batch_id = datetime.now().strftime("%Y%m%d%H%M%S")
    rng = {"beginBasDt": ymd(d_from), "endBasDt": ymd(d_to + timedelta(days=1))}
    for typ, key in conn.execute("SELECT instrument_type, source_key FROM ref.instrument ORDER BY 1, 2"):
        if typ == "ETF":
            rows = [r for r in fetch_all(ETF_URL, {**rng, "likeSrtnCd": key}) if r["srtnCd"] == key]
            data = [(r["basDt"], r["srtnCd"], r["itmsNm"], r.get("clpr"), r.get("nav"), batch_id)
                    for r in rows]
            sql = ("INSERT INTO raw.etf_price (bas_dt, srtn_cd, itms_nm, clpr, nav, batch_id) "
                   "VALUES (%s, %s, %s, %s, %s, %s) ON CONFLICT (bas_dt, srtn_cd) DO UPDATE SET "
                   "itms_nm = EXCLUDED.itms_nm, clpr = EXCLUDED.clpr, nav = EXCLUDED.nav, "
                   "batch_id = EXCLUDED.batch_id, loaded_at = now()")
        else:
            rows = [r for r in fetch_all(INDEX_URL, {**rng, "idxNm": key}) if r["idxNm"] == key]
            data = [(r["basDt"], r["idxNm"], r.get("clpr"), batch_id) for r in rows]
            sql = ("INSERT INTO raw.index_price (bas_dt, idx_nm, clpr, batch_id) "
                   "VALUES (%s, %s, %s, %s) ON CONFLICT (bas_dt, idx_nm) DO UPDATE SET "
                   "clpr = EXCLUDED.clpr, batch_id = EXCLUDED.batch_id, loaded_at = now()")
        with conn.transaction(), conn.cursor() as cur:
            cur.executemany(sql, data)
        print(f"{typ:5} {key}: {len(data)}건")


def check_names(conn) -> None:
    """최근 데이터로 seeds의 코드·지수명이 API에 실제로 있는지 확인한다."""
    rng = {"beginBasDt": ymd(date.today() - timedelta(days=10))}
    for iid, typ, key in conn.execute(
            "SELECT instrument_id, instrument_type, source_key FROM ref.instrument ORDER BY 2, 1"):
        if typ == "ETF":
            rows = [r for r in fetch_all(ETF_URL, {**rng, "likeSrtnCd": key}) if r["srtnCd"] == key]
            info = sorted({f"{r['itmsNm']} (기초지수: {r.get('bssIdxIdxNm')})" for r in rows})
        else:
            rows = [r for r in fetch_all(INDEX_URL, {**rng, "idxNm": key}) if r["idxNm"] == key]
            info = sorted({r["idxNm"] for r in rows})
        print(f"{'OK  ' if rows else '없음'} {iid:13} {key} → {info}")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--from", dest="d_from", type=date.fromisoformat)
    ap.add_argument("--to", dest="d_to", type=date.fromisoformat)
    ap.add_argument("--check-names", action="store_true")
    a = ap.parse_args()
    with connect() as conn:
        install(conn)
        load_seeds(conn)
        if a.check_names:
            check_names(conn)
        else:
            collect(conn, a.d_from, a.d_to)


if __name__ == "__main__":
    main()
