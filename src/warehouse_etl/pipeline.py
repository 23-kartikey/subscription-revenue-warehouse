"""Orchestrate schema creation, staging load, validation, and transformations."""

from __future__ import annotations

from pathlib import Path

import psycopg
from psycopg.types.json import Jsonb

from warehouse_etl.config import DEFAULT_RAW_DIR
from warehouse_etl.db import execute_sql_file, get_connection
from warehouse_etl.load import load_staging


def _fetch_counts(conn: psycopg.Connection, tables: list[str]) -> dict[str, int]:
    counts: dict[str, int] = {}
    for table in tables:
        # Table names are an internal, fixed allowlist defined in this module.
        counts[table] = int(conn.execute(f"SELECT COUNT(*) FROM {table}").fetchone()[0])
    return counts


def run_pipeline(raw_dir: str | Path = DEFAULT_RAW_DIR) -> dict[str, dict[str, int]]:
    """Run the complete ETL. Re-running rebuilds facts/dimensions from staging."""
    with get_connection() as conn:
        execute_sql_file(conn, "01_schema.sql")
        conn.commit()

        run_id = conn.execute(
            "INSERT INTO etl_audit_log (status) VALUES ('running') RETURNING run_id"
        ).fetchone()[0]
        conn.commit()

        try:
            source_counts = load_staging(conn, raw_dir)
            checks = conn.execute((Path(__file__).resolve().parents[2] / "sql" / "04_data_quality.sql").read_text(encoding="utf-8")).fetchall()
            failures = [(name, int(count)) for name, count in checks if int(count) > 0]
            if failures:
                detail = ", ".join(f"{name}={count}" for name, count in failures)
                raise ValueError(f"Data quality checks failed: {detail}")

            execute_sql_file(conn, "02_transform.sql")
            execute_sql_file(conn, "03_marts.sql")
            warehouse_counts = _fetch_counts(
                conn,
                [
                    "dim_date",
                    "dim_customer",
                    "dim_plan",
                    "fact_subscription_event",
                    "fact_subscription_snapshot",
                    "fact_invoice",
                ],
            )
            conn.execute(
                """UPDATE etl_audit_log
                   SET finished_at = NOW(), status = 'success',
                       source_row_counts = %s, warehouse_row_counts = %s
                   WHERE run_id = %s""",
                (Jsonb(source_counts), Jsonb(warehouse_counts), run_id),
            )
            conn.commit()
            return {"source": source_counts, "warehouse": warehouse_counts}
        except Exception as exc:
            conn.rollback()
            conn.execute(
                """UPDATE etl_audit_log
                   SET finished_at = NOW(), status = 'failed', error_message = %s
                   WHERE run_id = %s""",
                (str(exc)[:4000], run_id),
            )
            conn.commit()
            raise


def run_quality_checks() -> list[tuple[str, int]]:
    """Run staging-layer data quality checks and return their counts."""
    query_path = Path(__file__).resolve().parents[2] / "sql" / "04_data_quality.sql"
    with get_connection() as conn:
        return [(name, int(count)) for name, count in conn.execute(query_path.read_text(encoding="utf-8")).fetchall()]
