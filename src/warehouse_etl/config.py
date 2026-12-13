"""Environment-based configuration for the ETL pipeline."""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path


PROJECT_ROOT = Path(__file__).resolve().parents[2]
SQL_DIR = PROJECT_ROOT / "sql"
DEFAULT_RAW_DIR = PROJECT_ROOT / "data" / "raw"


@dataclass(frozen=True)
class Settings:
    db_host: str = os.getenv("DB_HOST", "localhost")
    db_port: int = int(os.getenv("DB_PORT", "5433"))
    db_name: str = os.getenv("DB_NAME", "subscription_warehouse")
    db_user: str = os.getenv("DB_USER", "warehouse_user")
    db_password: str = os.getenv("DB_PASSWORD", "local_dev_password")
    random_seed: int = int(os.getenv("RANDOM_SEED", "42"))
    customer_count: int = int(os.getenv("CUSTOMER_COUNT", "250"))
    data_end_date: str = os.getenv("DATA_END_DATE", "2026-11-30")

    @property
    def database_url(self) -> str:
        """Build a libpq connection string without logging the password."""
        return (
            f"host={self.db_host} port={self.db_port} dbname={self.db_name} "
            f"user={self.db_user} password={self.db_password}"
        )


settings = Settings()
