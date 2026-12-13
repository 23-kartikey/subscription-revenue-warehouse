"""Command-line entry point for the warehouse project."""

from __future__ import annotations

import argparse
import json
from pathlib import Path

from warehouse_etl.config import DEFAULT_RAW_DIR, settings
from warehouse_etl.generate_data import generate_dataset
from warehouse_etl.pipeline import run_pipeline, run_quality_checks


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Subscription revenue warehouse ETL")
    subparsers = parser.add_subparsers(dest="command", required=True)

    generate = subparsers.add_parser("generate", help="generate synthetic source CSV files")
    generate.add_argument("--output-dir", type=Path, default=DEFAULT_RAW_DIR)
    generate.add_argument("--customers", type=int, default=settings.customer_count)
    generate.add_argument("--seed", type=int, default=settings.random_seed)
    generate.add_argument("--end-date", default=settings.data_end_date)

    run = subparsers.add_parser("run", help="load CSVs and build the warehouse")
    run.add_argument("--input-dir", type=Path, default=DEFAULT_RAW_DIR)

    all_command = subparsers.add_parser("all", help="generate data and run the complete pipeline")
    all_command.add_argument("--output-dir", type=Path, default=DEFAULT_RAW_DIR)
    all_command.add_argument("--customers", type=int, default=settings.customer_count)
    all_command.add_argument("--seed", type=int, default=settings.random_seed)
    all_command.add_argument("--end-date", default=settings.data_end_date)

    subparsers.add_parser("check", help="run data quality checks on loaded staging data")
    return parser


def main() -> None:
    args = build_parser().parse_args()
    if args.command in {"generate", "all"}:
        counts = generate_dataset(
            args.output_dir,
            customer_count=args.customers,
            seed=args.seed,
            data_end_date=args.end_date,
        )
        print("Generated source data:")
        print(json.dumps(counts, indent=2))
        if args.command == "generate":
            return
        input_dir = args.output_dir
    else:
        input_dir = DEFAULT_RAW_DIR
        if args.command == "run":
            input_dir = args.input_dir

    if args.command in {"run", "all"}:
        result = run_pipeline(input_dir)
        print("ETL completed successfully:")
        print(json.dumps(result, indent=2))
    elif args.command == "check":
        checks = run_quality_checks()
        print(json.dumps({name: count for name, count in checks}, indent=2))
        failed = [(name, count) for name, count in checks if count > 0]
        if failed:
            raise SystemExit(f"Data quality checks failed: {failed}")


if __name__ == "__main__":
    main()
