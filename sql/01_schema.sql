-- Source/staging layer: raw columns stay close to the supplied CSV structure.
CREATE TABLE IF NOT EXISTS stg_dataset_control (
    as_of_date DATE NOT NULL
);

CREATE TABLE IF NOT EXISTS stg_customers (
    customer_id TEXT,
    signup_date DATE,
    country TEXT,
    acquisition_channel TEXT,
    segment TEXT
);

CREATE TABLE IF NOT EXISTS stg_plans (
    plan_id TEXT,
    plan_name TEXT,
    billing_interval_months INTEGER,
    price NUMERIC(12, 2),
    currency TEXT
);

CREATE TABLE IF NOT EXISTS stg_subscriptions (
    subscription_id TEXT,
    customer_id TEXT,
    start_date DATE
);

CREATE TABLE IF NOT EXISTS stg_subscription_events (
    event_id TEXT,
    subscription_id TEXT,
    customer_id TEXT,
    event_type TEXT,
    event_date DATE,
    old_plan_id TEXT,
    new_plan_id TEXT,
    event_reason TEXT
);

CREATE TABLE IF NOT EXISTS stg_invoices (
    invoice_id TEXT,
    subscription_id TEXT,
    plan_id TEXT,
    invoice_date DATE,
    period_start DATE,
    period_end DATE,
    amount NUMERIC(12, 2),
    currency TEXT,
    status TEXT
);

-- Dimensional warehouse layer.
CREATE TABLE IF NOT EXISTS dim_date (
    date_key INTEGER PRIMARY KEY,
    full_date DATE NOT NULL UNIQUE,
    calendar_year SMALLINT NOT NULL,
    quarter_number SMALLINT NOT NULL,
    month_number SMALLINT NOT NULL,
    month_name TEXT NOT NULL,
    day_of_month SMALLINT NOT NULL,
    day_of_week SMALLINT NOT NULL,
    month_start DATE NOT NULL,
    month_end DATE NOT NULL
);

CREATE TABLE IF NOT EXISTS dim_customer (
    customer_key BIGSERIAL PRIMARY KEY,
    customer_id TEXT NOT NULL UNIQUE,
    signup_date_key INTEGER REFERENCES dim_date(date_key),
    signup_date DATE NOT NULL,
    country TEXT NOT NULL,
    acquisition_channel TEXT NOT NULL,
    segment TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS dim_plan (
    plan_key BIGSERIAL PRIMARY KEY,
    plan_id TEXT NOT NULL UNIQUE,
    plan_name TEXT NOT NULL,
    billing_interval_months INTEGER NOT NULL CHECK (billing_interval_months > 0),
    price_per_interval NUMERIC(12, 2) NOT NULL CHECK (price_per_interval >= 0),
    currency TEXT NOT NULL,
    monthly_equivalent_price NUMERIC(12, 2) NOT NULL CHECK (monthly_equivalent_price >= 0)
);

CREATE TABLE IF NOT EXISTS fact_subscription_event (
    event_key BIGSERIAL PRIMARY KEY,
    event_id TEXT NOT NULL UNIQUE,
    subscription_id TEXT NOT NULL,
    customer_key BIGINT NOT NULL REFERENCES dim_customer(customer_key),
    event_date_key INTEGER NOT NULL REFERENCES dim_date(date_key),
    event_date DATE NOT NULL,
    event_type TEXT NOT NULL CHECK (event_type IN ('created', 'upgraded', 'downgraded', 'cancelled')),
    from_plan_key BIGINT REFERENCES dim_plan(plan_key),
    to_plan_key BIGINT REFERENCES dim_plan(plan_key),
    mrr_delta NUMERIC(12, 2) NOT NULL,
    event_reason TEXT
);

CREATE INDEX IF NOT EXISTS idx_fact_event_date ON fact_subscription_event(event_date);
CREATE INDEX IF NOT EXISTS idx_fact_event_subscription ON fact_subscription_event(subscription_id);

-- Grain: one row per subscription at each calendar month end.
CREATE TABLE IF NOT EXISTS fact_subscription_snapshot (
    snapshot_key BIGSERIAL PRIMARY KEY,
    snapshot_date_key INTEGER NOT NULL REFERENCES dim_date(date_key),
    snapshot_date DATE NOT NULL,
    subscription_id TEXT NOT NULL,
    customer_key BIGINT NOT NULL REFERENCES dim_customer(customer_key),
    plan_key BIGINT REFERENCES dim_plan(plan_key),
    subscription_status TEXT NOT NULL CHECK (subscription_status IN ('active', 'cancelled')),
    is_active BOOLEAN NOT NULL,
    mrr NUMERIC(12, 2) NOT NULL CHECK (mrr >= 0),
    UNIQUE (subscription_id, snapshot_date)
);

CREATE INDEX IF NOT EXISTS idx_fact_snapshot_date ON fact_subscription_snapshot(snapshot_date);
CREATE INDEX IF NOT EXISTS idx_fact_snapshot_customer ON fact_subscription_snapshot(customer_key);

CREATE TABLE IF NOT EXISTS fact_invoice (
    invoice_key BIGSERIAL PRIMARY KEY,
    invoice_id TEXT NOT NULL UNIQUE,
    subscription_id TEXT NOT NULL,
    customer_key BIGINT NOT NULL REFERENCES dim_customer(customer_key),
    plan_key BIGINT NOT NULL REFERENCES dim_plan(plan_key),
    invoice_date_key INTEGER NOT NULL REFERENCES dim_date(date_key),
    invoice_date DATE NOT NULL,
    period_start DATE NOT NULL,
    period_end DATE NOT NULL,
    amount NUMERIC(12, 2) NOT NULL CHECK (amount >= 0),
    currency TEXT NOT NULL,
    status TEXT NOT NULL CHECK (status IN ('paid', 'failed', 'past_due'))
);

CREATE INDEX IF NOT EXISTS idx_fact_invoice_date ON fact_invoice(invoice_date);
CREATE INDEX IF NOT EXISTS idx_fact_invoice_customer ON fact_invoice(customer_key);

-- One row per ETL execution, retained across dimensional/fact rebuilds.
CREATE TABLE IF NOT EXISTS etl_audit_log (
    run_id BIGSERIAL PRIMARY KEY,
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    finished_at TIMESTAMPTZ,
    status TEXT NOT NULL CHECK (status IN ('running', 'success', 'failed')),
    source_row_counts JSONB NOT NULL DEFAULT '{}'::jsonb,
    warehouse_row_counts JSONB NOT NULL DEFAULT '{}'::jsonb,
    error_message TEXT
);
