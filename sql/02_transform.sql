-- The pipeline is intentionally repeatable: rebuild warehouse dimensions/facts
-- from the staging layer while preserving ETL audit history.
TRUNCATE TABLE
    fact_subscription_snapshot,
    fact_subscription_event,
    fact_invoice,
    dim_customer,
    dim_plan,
    dim_date
RESTART IDENTITY CASCADE;

-- Build a complete date dimension covering all source dates.
WITH source_dates AS (
    SELECT signup_date AS d FROM stg_customers
    UNION ALL SELECT start_date FROM stg_subscriptions
    UNION ALL SELECT event_date FROM stg_subscription_events
    UNION ALL SELECT invoice_date FROM stg_invoices
    UNION ALL SELECT period_start FROM stg_invoices
    UNION ALL SELECT period_end FROM stg_invoices
    UNION ALL SELECT as_of_date FROM stg_dataset_control
), bounds AS (
    SELECT
        MIN(d) AS min_date,
        (DATE_TRUNC('month', MAX(d)) + INTERVAL '1 month - 1 day')::date AS max_date
    FROM source_dates
), calendar AS (
    SELECT generate_series(min_date, max_date, INTERVAL '1 day')::date AS d
    FROM bounds
    WHERE min_date IS NOT NULL
)
INSERT INTO dim_date (
    date_key, full_date, calendar_year, quarter_number, month_number,
    month_name, day_of_month, day_of_week, month_start, month_end
)
SELECT
    TO_CHAR(d, 'YYYYMMDD')::integer,
    d,
    EXTRACT(YEAR FROM d)::smallint,
    EXTRACT(QUARTER FROM d)::smallint,
    EXTRACT(MONTH FROM d)::smallint,
    TO_CHAR(d, 'FMMonth'),
    EXTRACT(DAY FROM d)::smallint,
    EXTRACT(ISODOW FROM d)::smallint,
    DATE_TRUNC('month', d)::date,
    (DATE_TRUNC('month', d) + INTERVAL '1 month - 1 day')::date
FROM calendar;

INSERT INTO dim_customer (
    customer_id, signup_date_key, signup_date, country, acquisition_channel, segment
)
SELECT
    c.customer_id,
    TO_CHAR(c.signup_date, 'YYYYMMDD')::integer,
    c.signup_date,
    c.country,
    c.acquisition_channel,
    c.segment
FROM stg_customers c;

INSERT INTO dim_plan (
    plan_id, plan_name, billing_interval_months, price_per_interval,
    currency, monthly_equivalent_price
)
SELECT
    plan_id,
    plan_name,
    billing_interval_months,
    price,
    currency,
    ROUND(price / billing_interval_months, 2)
FROM stg_plans;

INSERT INTO fact_subscription_event (
    event_id, subscription_id, customer_key, event_date_key, event_date,
    event_type, from_plan_key, to_plan_key, mrr_delta, event_reason
)
SELECT
    e.event_id,
    e.subscription_id,
    c.customer_key,
    TO_CHAR(e.event_date, 'YYYYMMDD')::integer,
    e.event_date,
    e.event_type,
    old_plan.plan_key,
    new_plan.plan_key,
    COALESCE(new_plan.monthly_equivalent_price, 0)
        - COALESCE(old_plan.monthly_equivalent_price, 0),
    e.event_reason
FROM stg_subscription_events e
JOIN dim_customer c ON c.customer_id = e.customer_id
LEFT JOIN dim_plan old_plan ON old_plan.plan_id = NULLIF(e.old_plan_id, '')
LEFT JOIN dim_plan new_plan ON new_plan.plan_id = NULLIF(e.new_plan_id, '');

-- Generate end-of-month state. A cancellation becomes inactive from the
-- cancellation month-end onward, while the event table retains the exact event date.
WITH month_ends AS (
    SELECT DISTINCT month_end AS snapshot_date
    FROM dim_date
    WHERE month_end <= (
        SELECT (DATE_TRUNC('month', as_of_date) + INTERVAL '1 month - 1 day')::date
        FROM stg_dataset_control
        LIMIT 1
    )
), subscription_months AS (
    SELECT s.subscription_id, s.customer_id, m.snapshot_date
    FROM stg_subscriptions s
    JOIN month_ends m
      ON m.snapshot_date >= (DATE_TRUNC('month', s.start_date) + INTERVAL '1 month - 1 day')::date
), state_as_of_month_end AS (
    SELECT
        sm.subscription_id,
        sm.customer_id,
        sm.snapshot_date,
        latest.event_type,
        latest.old_plan_id,
        latest.new_plan_id
    FROM subscription_months sm
    JOIN LATERAL (
        SELECT e.event_type, e.old_plan_id, e.new_plan_id
        FROM stg_subscription_events e
        WHERE e.subscription_id = sm.subscription_id
          AND e.event_date <= sm.snapshot_date
        ORDER BY e.event_date DESC, e.event_id DESC
        LIMIT 1
    ) latest ON TRUE
)
INSERT INTO fact_subscription_snapshot (
    snapshot_date_key, snapshot_date, subscription_id, customer_key,
    plan_key, subscription_status, is_active, mrr
)
SELECT
    TO_CHAR(s.snapshot_date, 'YYYYMMDD')::integer,
    s.snapshot_date,
    s.subscription_id,
    c.customer_key,
    p.plan_key,
    CASE WHEN s.event_type = 'cancelled' THEN 'cancelled' ELSE 'active' END,
    s.event_type <> 'cancelled',
    CASE
        WHEN s.event_type = 'cancelled' THEN 0
        ELSE COALESCE(p.monthly_equivalent_price, 0)
    END
FROM state_as_of_month_end s
JOIN dim_customer c ON c.customer_id = s.customer_id
LEFT JOIN dim_plan p
    ON p.plan_id = CASE
        WHEN s.event_type = 'cancelled' THEN NULLIF(s.old_plan_id, '')
        ELSE NULLIF(s.new_plan_id, '')
    END;

INSERT INTO fact_invoice (
    invoice_id, subscription_id, customer_key, plan_key, invoice_date_key,
    invoice_date, period_start, period_end, amount, currency, status
)
SELECT
    i.invoice_id,
    i.subscription_id,
    c.customer_key,
    p.plan_key,
    TO_CHAR(i.invoice_date, 'YYYYMMDD')::integer,
    i.invoice_date,
    i.period_start,
    i.period_end,
    i.amount,
    i.currency,
    i.status
FROM stg_invoices i
JOIN stg_subscriptions s ON s.subscription_id = i.subscription_id
JOIN dim_customer c ON c.customer_id = s.customer_id
JOIN dim_plan p ON p.plan_id = i.plan_id;
