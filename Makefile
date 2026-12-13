.PHONY: help up down logs generate pipeline check test shell

help:
	@echo "Targets: up, down, logs, generate, pipeline, check, test, shell"

up:
	docker compose up -d postgres

down:
	docker compose down

logs:
	docker compose logs -f postgres

generate:
	docker compose --profile etl run --build --rm --no-deps etl python -m warehouse_etl.cli generate --output-dir /app/data/raw

pipeline:
	docker compose --profile etl run --build --rm etl

check:
	docker compose --profile etl run --build --rm etl python -m warehouse_etl.cli check

test:
	PYTHONPATH=src python -m unittest discover -s tests -v

shell:
	docker compose exec postgres sh -lc 'psql -U "$$POSTGRES_USER" -d "$$POSTGRES_DB"'
