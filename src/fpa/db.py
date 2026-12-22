"""DB 연결, SQL 설치, 기준 정보(seeds) 적재."""
import csv
import os
from pathlib import Path

import psycopg

ROOT = Path(__file__).resolve().parents[2]
SQL_DIR = ROOT / "sql"
SEED_DIR = ROOT / "seeds"


def load_env(path: Path = ROOT / ".env") -> None:
    """.env의 KEY=VALUE를 환경변수로 올린다. 이미 있는 환경변수는 덮어쓰지 않는다."""
    if not path.exists():
        return
    for line in path.read_text(encoding="utf-8").splitlines():
        if "=" in line and not line.lstrip().startswith("#"):
            k, v = line.split("=", 1)
            os.environ.setdefault(k.strip(), v.strip())


def connect(url: str | None = None) -> psycopg.Connection:
    load_env()
    url = url or os.environ["DATABASE_URL"]
    return psycopg.connect(url, autocommit=True)


def install(conn: psycopg.Connection) -> None:
    """sql/ 아래 파일을 번호 순서대로 실행한다. 여러 번 실행해도 된다."""
    for path in sorted(SQL_DIR.glob("*.sql")):
        conn.execute(path.read_text(encoding="utf-8"))


def read_csv(name: str) -> list[dict]:
    with open(SEED_DIR / name, encoding="utf-8-sig") as f:
        return list(csv.DictReader(f))


def load_seeds(conn: psycopg.Connection) -> None:
    """seeds/*.csv를 ref 테이블에 반영한다. 종목은 갱신(upsert), 비중은 통째로 교체."""
    with conn.transaction(), conn.cursor() as cur:
        cur.executemany(
            "INSERT INTO ref.instrument VALUES (%(instrument_id)s, %(instrument_nm)s, "
            "%(instrument_type)s, %(source_key)s, %(sector)s) "
            "ON CONFLICT (instrument_id) DO UPDATE SET instrument_nm = EXCLUDED.instrument_nm, "
            "instrument_type = EXCLUDED.instrument_type, source_key = EXCLUDED.source_key, "
            "sector = EXCLUDED.sector",
            read_csv("instruments.csv"))
        cur.execute("DELETE FROM ref.portfolio_weight")
        cur.executemany("INSERT INTO ref.portfolio_weight VALUES (%(portfolio_id)s, "
                        "%(eff_month)s, %(instrument_id)s, %(weight)s)",
                        read_csv("portfolio_weights.csv"))
        cur.execute("DELETE FROM ref.benchmark_weight")
        cur.executemany("INSERT INTO ref.benchmark_weight VALUES (%(benchmark_id)s, "
                        "%(eff_month)s, %(instrument_id)s, %(weight)s)",
                        read_csv("benchmark_weights.csv"))
