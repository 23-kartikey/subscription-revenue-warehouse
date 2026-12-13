"""Small database helpers. SQL is kept in version-controlled files."""

from __future__ import annotations

from contextlib import contextmanager
from pathlib import Path
from typing import Iterator

import psycopg

from warehouse_etl.config import SQL_DIR, settings


@contextmanager
def get_connection() -> Iterator[psycopg.Connection]:
    """Yield a PostgreSQL connection and always close it."""
    conn = psycopg.connect(settings.database_url)
    try:
        yield conn
    finally:
        conn.close()


def execute_sql_file(conn: psycopg.Connection, relative_path: str) -> None:
    """Execute one SQL file inside the caller's transaction."""
    path = SQL_DIR / relative_path
    if not path.is_file():
        raise FileNotFoundError(f"SQL file not found: {path}")
    # These repository-owned SQL files contain plain DDL/DML statements (no
    # procedural blocks), so executing them one by one avoids PostgreSQL
    # extended-protocol limitations around multi-statement prepared queries.
    sql_text = path.read_text(encoding="utf-8")
    for statement in sql_text.split(";"):
        if statement.strip():
            conn.execute(statement)


def fetch_scalar(conn: psycopg.Connection, sql: str) -> int:
    row = conn.execute(sql).fetchone()
    return int(row[0]) if row and row[0] is not None else 0
