"""DB 연결과 SQL 설치."""
import os
from pathlib import Path

import psycopg

ROOT = Path(__file__).resolve().parents[2]
SQL_DIR = ROOT / "sql"


def connect(url: str | None = None) -> psycopg.Connection:
    url = url or os.environ["DATABASE_URL"]
    return psycopg.connect(url, autocommit=True)


def install(conn: psycopg.Connection) -> None:
    """sql/ 아래 파일을 번호 순서대로 실행한다. 여러 번 실행해도 된다."""
    for path in sorted(SQL_DIR.glob("*.sql")):
        conn.execute(path.read_text(encoding="utf-8"))
