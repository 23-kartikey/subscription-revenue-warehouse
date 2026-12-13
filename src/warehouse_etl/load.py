"""Load source CSV files into PostgreSQL staging tables."""

from __future__ import annotations

import csv
import json
from datetime import date
from decimal import Decimal
from pathlib import Path

import psycopg


CSV_TABLES = {
    "customers.csv": (
        "stg_customers",
        ["customer_id", "signup_date", "country", "acquisition_channel", "segment"],
        {"signup_date"},
        set(),
    ),
    "plans.csv": (
        "stg_plans",
        ["plan_id", "plan_name", "billing_interval_months", "price", "currency"],
        set(),
        {"billing_interval_months"},
    ),
    "subscriptions.csv": (
        "stg_subscriptions",
        ["subscription_id", "customer_id", "start_date"],
        {"start_date"},
        set(),
    ),
    "subscription_events.csv": (
        "stg_subscription_events",
        ["event_id", "subscription_id", "customer_id", "event_type", "event_date", "old_plan_id", "new_plan_id", "event_reason"],
        {"event_date"},
        set(),
    ),
    "invoices.csv": (
        "stg_invoices",
        ["invoice_id", "subscription_id", "plan_id", "invoice_date", "period_start", "period_end", "amount", "currency", "status"],
        {"invoice_date", "period_start", "period_end"},
        set(),
    ),
}

DECIMAL_FIELDS = {
    "plans.csv": {"price"},
    "invoices.csv": {"amount"},
}

STAGING_TABLES = ["stg_dataset_control", "stg_subscription_events", "stg_invoices", "stg_subscriptions", "stg_plans", "stg_customers"]


def _convert_row(row: dict[str, str], date_fields: set[str], int_fields: set[str], decimal_fields: set[str]) -> tuple:
    converted: list[object] = []
    for key, value in row.items():
        if value == "":
            converted.append(None)
        elif key in date_fields:
            converted.append(date.fromisoformat(value))
        elif key in int_fields:
            converted.append(int(value))
        elif key in decimal_fields:
            converted.append(Decimal(value))
        else:
            converted.append(value)
    return tuple(converted)


def load_staging(conn: psycopg.Connection, raw_dir: str | Path) -> dict[str, int]:
    """Replace staging rows from the CSV files and return row counts."""
    raw_path = Path(raw_dir)
    missing = [filename for filename in CSV_TABLES if not (raw_path / filename).is_file()]
    if not (raw_path / "manifest.json").is_file():
        missing.append("manifest.json")
    if missing:
        raise FileNotFoundError(f"Missing source CSV file(s) in {raw_path}: {', '.join(missing)}")

    for table in STAGING_TABLES:
        conn.execute(f"TRUNCATE TABLE {table}")

    manifest = json.loads((raw_path / "manifest.json").read_text(encoding="utf-8"))
    as_of_date = date.fromisoformat(manifest["data_end_date"])
    conn.execute("INSERT INTO stg_dataset_control (as_of_date) VALUES (%s)", (as_of_date,))

    counts: dict[str, int] = {"stg_dataset_control": 1}
    for filename, (table, columns, date_fields, int_fields) in CSV_TABLES.items():
        placeholders = ", ".join(["%s"] * len(columns))
        column_sql = ", ".join(columns)
        insert_sql = f"INSERT INTO {table} ({column_sql}) VALUES ({placeholders})"
        decimal_fields = DECIMAL_FIELDS.get(filename, set())
        rows: list[tuple] = []
        with (raw_path / filename).open(newline="", encoding="utf-8") as handle:
            reader = csv.DictReader(handle)
            for row in reader:
                rows.append(_convert_row(row, date_fields, int_fields, decimal_fields))
        if rows:
            with conn.cursor() as cursor:
                cursor.executemany(insert_sql, rows)
        counts[table] = len(rows)
    return counts
