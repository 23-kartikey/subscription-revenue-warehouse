# Subscription & Revenue Analytics Warehouse

A reproducible, end-to-end analytics engineering project for a fictional SaaS business. It generates synthetic subscription data, loads it into PostgreSQL, builds a dimensional warehouse, validates data quality, and exposes business-ready SQL views for revenue and retention analysis.

> **Data notice:** Every customer, subscription, invoice, and payment status in this repository is synthetic. No real customer or payment data is included. The default credentials are for local development only.

## Business questions

The warehouse is designed to answer questions such as:

- How is monthly recurring revenue (MRR) changing over time?
- What is the annualized recurring revenue (ARR) run rate?
- How many subscriptions and customers are active at each month end?
- How much MRR comes from new subscriptions, upgrades, downgrades, and cancellations?
- What is the monthly subscription churn rate?
- Which plans and acquisition channels contribute the most revenue?
- How does customer retention differ by signup cohort?
- How much paid invoice revenue has each customer generated so far?

## Architecture

```mermaid
flowchart TD
    A[Deterministic synthetic data generator] --> B[CSV source files]
    B --> C[Python ETL container]
    C --> D[PostgreSQL staging tables]
    D --> E[Data quality checks]
    E --> F[Dimensional warehouse]
    F --> G[SQL analytics views]
    G --> H[Power BI / SQL analysis]
    C --> I[ETL audit log]
```

The project uses two Docker services:

- `postgres`: PostgreSQL 16, exposed to the host on port **5433** by default.
- `etl`: a one-off Python container that generates the CSV data and runs the pipeline. It connects to PostgreSQL over the Docker network using the service name `postgres` and the internal port `5432`.

The ETL container is run on demand; it is not a continuously running application.

## Technology

- PostgreSQL 16
- Python 3.12
- Psycopg 3
- Docker and Docker Compose
- SQL (staging, dimensional modelling, transformations, marts, and validation)
- GitHub Actions for Python tests
- Power BI-ready SQL views (dashboard creation is a separate next step)

## Quick start

### 1. Get the repository and configure it

```bash
git clone https://github.com/<your-username>/subscription-revenue-warehouse.git
cd subscription-revenue-warehouse
cp .env.example .env
```

The `.env` file is ignored by Git. You can change the local database settings there. The default host port is `5433`, which avoids the common local PostgreSQL port `5432`.

### 2. Start PostgreSQL

```bash
docker compose up -d postgres
docker compose ps
```

Wait until the `postgres` service reports `healthy`.

### 3. Generate data and run the complete ETL

```bash
docker compose --profile etl run --build --rm etl
```

The `--build` flag builds the Python ETL image from the included Dockerfile before running it. This command:

1. Generates deterministic source CSVs under `data/raw/`.
2. Creates the staging and warehouse tables if they do not exist.
3. Loads the CSVs into staging tables.
4. Runs data-quality checks and stops if any check reports violations.
5. Rebuilds the dimensions and fact tables.
6. Creates or refreshes the analytics views.
7. Writes source/warehouse row counts and run status to `etl_audit_log`.

The generated CSVs are written to your local `data/raw/` directory through a Docker bind mount. They are ignored by Git so the repository stays small and the data can be regenerated.

### 4. Query the warehouse

Open a PostgreSQL shell inside the database container:

```bash
docker compose exec postgres psql -U warehouse_user -d subscription_warehouse
```

Then try:

```sql
SELECT *
FROM mart_monthly_revenue
ORDER BY month_end;

SELECT *
FROM mart_cohort_retention
ORDER BY cohort_month, month_number;

SELECT *
FROM mart_customer_value
ORDER BY lifetime_paid_revenue DESC
LIMIT 20;
```

You can also connect from Ubuntu or another host tool using `localhost:5433`. From another container on the same Compose network, use `postgres:5432` instead.

### 5. Stop the services

```bash
docker compose down
```

This stops and removes the containers but **keeps** the named PostgreSQL volume. To permanently delete the local database volume and all data in it, use `docker compose down -v`. Be careful: that operation is destructive.

## Regenerate data or rerun the pipeline

The default seed is `42`, so the generator creates the same data on every run with the same settings.

```bash
# Generate CSVs without loading them
docker compose --profile etl run --build --rm etl \
  python -m warehouse_etl.cli generate --output-dir /app/data/raw

# Load existing CSVs and rebuild the warehouse
docker compose --profile etl run --build --rm etl \
  python -m warehouse_etl.cli run --input-dir /app/data/raw
```

Configuration can be changed in `.env`:

| Variable | Default | Purpose |
|---|---:|---|
| `POSTGRES_DB` | `subscription_warehouse` | Local database name |
| `POSTGRES_USER` | `warehouse_user` | Local database user |
| `POSTGRES_PASSWORD` | `local_dev_password` | Local development password |
| `POSTGRES_PORT` | `5433` | Host port mapped to container port 5432 |
| `RANDOM_SEED` | `42` | Random seed for reproducibility |
| `CUSTOMER_COUNT` | `250` | Number of synthetic customers |
| `DATA_END_DATE` | `2026-11-30` | End of the synthetic reporting period |

These credentials are strictly for a local learning environment. Use managed secrets and stronger credentials for any shared or production deployment.

## Data model

The warehouse follows a star-schema-oriented design with shared dimensions and separate facts at different grains.

### Dimensions

| Table | Grain | Purpose |
|---|---|---|
| `dim_date` | One row per calendar date | Calendar attributes used for event and reporting dates |
| `dim_customer` | One row per customer | Signup date, country, acquisition channel, and segment |
| `dim_plan` | One row per plan/billing option | Plan name, billing interval, list price, and monthly-equivalent price |

### Fact tables

| Table | Grain | Main measures / attributes |
|---|---|---|
| `fact_subscription_event` | One row per subscription lifecycle event | Created, upgraded, downgraded, cancelled; from/to plan; MRR delta |
| `fact_subscription_snapshot` | One row per subscription per calendar month-end | Active/cancelled state and month-end MRR |
| `fact_invoice` | One row per invoice | Invoice amount, billing period, currency, and payment status |

`subscription_id` is retained as a degenerate identifier in the fact tables rather than introducing a separate subscription dimension in this first version.

### Source and operational tables

- `stg_*`: replaceable staging copies of generated CSV source data.
- `stg_dataset_control`: the reporting as-of date used to cap monthly snapshots.
- `etl_audit_log`: one row per ETL run, including run status and row counts.

## Analytics views

| View | Description |
|---|---|
| `mart_monthly_revenue` | Month-end MRR/ARR, active customers/subscriptions, and MRR movement components |
| `mart_monthly_subscription_metrics` | Active base, new/churned subscriptions, and subscription churn rate |
| `mart_revenue_by_plan` | Month-end active subscription count and MRR by plan |
| `mart_cohort_retention` | Signup cohort retention by month number |
| `mart_customer_value` | Customer attributes, current snapshot MRR, and observed paid invoice revenue |

Useful starting queries live in [`sql/05_analytics_examples.sql`](sql/05_analytics_examples.sql).

## Metric definitions and assumptions

- **MRR:** Sum of monthly-equivalent list prices for subscriptions active at the calendar month-end. Annual plans are normalized as annual price divided by 12.
- **ARR:** Month-end MRR multiplied by 12. This is an annualized run rate, not recognized accounting revenue or cash collected.
- **New MRR:** Monthly-equivalent price added by `created` events in that month.
- **Expansion MRR:** Positive monthly-equivalent price change from `upgraded` events.
- **Contraction MRR:** Absolute value of negative monthly-equivalent price change from `downgraded` events.
- **Churned MRR:** MRR removed by `cancelled` events.
- **Subscription churn rate:** Subscriptions cancelled during the month divided by active subscriptions at the previous month-end. The first month has no prior-month denominator and therefore has a null rate.
- **Cohort retention:** Active customers in a cohort/month divided by all customers who signed up in that cohort. Customers who never subscribe remain in the cohort denominator, so this is a broad customer retention/activation measure.
- **Observed paid revenue:** Sum of invoices whose status is `paid`. It is historical revenue observed in this generated dataset, not a prediction of future customer lifetime value.

The synthetic company uses USD list prices. The model does not attempt to implement revenue recognition, refunds, taxes, foreign-exchange conversion, proration, failed-payment retries, or accounting-grade deferred revenue.

## Data quality checks

The pipeline checks for:

- Missing dataset control metadata.
- Orphan subscriptions, events, and invoices.
- Unknown plan IDs and invalid event/payment statuses.
- Duplicate customer, plan, subscription, event, and invoice IDs.
- Negative invoice amounts and reversed billing periods.
- Subscription start dates earlier than customer signup dates.

The ETL stops before building the warehouse if any check reports a violation. Target table constraints provide an additional line of defence.

## Testing

The data generator and its referential integrity assumptions can be tested without Docker or PostgreSQL:

```bash
python -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
PYTHONPATH=src python -m unittest discover -s tests -v
```

GitHub Actions runs Python compilation and the unit tests on pushes and pull requests. A live PostgreSQL integration test can be added as the pipeline grows.

## Repository layout

```text
.
├── .github/workflows/ci.yml
├── data/raw/                  # Generated CSVs; ignored by Git
├── sql/
│   ├── 01_schema.sql           # Staging, dimensions, facts, audit log
│   ├── 02_transform.sql        # Staging -> dimensions and facts
│   ├── 03_marts.sql            # Analytics views
│   ├── 04_data_quality.sql     # Validation queries
│   └── 05_analytics_examples.sql
├── src/warehouse_etl/
│   ├── cli.py                  # Command-line interface
│   ├── config.py               # Environment configuration
│   ├── db.py                   # Database helpers
│   ├── generate_data.py        # Synthetic source generator
│   ├── load.py                 # CSV -> staging loader
│   └── pipeline.py              # ETL orchestration and audit logging
├── tests/
├── .env.example
├── Dockerfile
├── docker-compose.yml
├── Makefile
└── requirements.txt
```

## Next improvements

1. Add a Power BI dashboard with revenue overview, plan mix, churn, and cohort-retention pages.
2. Add dbt models and schema tests if the project is extended into a dbt workflow.
3. Add slowly changing dimensions for customer and plan history.
4. Add payment retries, refunds, coupons, taxes, and multiple subscriptions per customer.
5. Add integration tests against a disposable PostgreSQL service in CI.

---

Built as a portfolio project to demonstrate reproducible data generation, Python ETL, PostgreSQL dimensional modelling, SQL analytics, data-quality controls, Docker, and version-controlled testing.
