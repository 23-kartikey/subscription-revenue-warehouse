CREATE OR REPLACE VIEW mart_monthly_revenue AS
WITH snapshot_metrics AS (
    SELECT
        snapshot_date,
        COALESCE(SUM(mrr) FILTER (WHERE is_active), 0) AS mrr,
        COUNT(DISTINCT subscription_id) FILTER (WHERE is_active) AS active_subscriptions,
        COUNT(DISTINCT customer_key) FILTER (WHERE is_active) AS active_customers
    FROM fact_subscription_snapshot
    GROUP BY snapshot_date
), event_metrics AS (
    SELECT
        DATE_TRUNC('month', event_date)::date AS month_start,
        SUM(mrr_delta) FILTER (WHERE event_type = 'created') AS new_mrr,
        SUM(mrr_delta) FILTER (WHERE event_type = 'upgraded') AS expansion_mrr,
        SUM(-mrr_delta) FILTER (WHERE event_type = 'downgraded') AS contraction_mrr,
        SUM(-mrr_delta) FILTER (WHERE event_type = 'cancelled') AS churned_mrr,
        COUNT(*) FILTER (WHERE event_type = 'created') AS new_subscriptions,
        COUNT(*) FILTER (WHERE event_type = 'cancelled') AS churned_subscriptions
    FROM fact_subscription_event
    GROUP BY DATE_TRUNC('month', event_date)::date
)
SELECT
    s.snapshot_date AS month_end,
    DATE_TRUNC('month', s.snapshot_date)::date AS month_start,
    ROUND(s.mrr, 2) AS mrr,
    ROUND(s.mrr * 12, 2) AS arr,
    s.active_subscriptions,
    s.active_customers,
    COALESCE(e.new_mrr, 0)::numeric(12, 2) AS new_mrr,
    COALESCE(e.expansion_mrr, 0)::numeric(12, 2) AS expansion_mrr,
    COALESCE(e.contraction_mrr, 0)::numeric(12, 2) AS contraction_mrr,
    COALESCE(e.churned_mrr, 0)::numeric(12, 2) AS churned_mrr,
    COALESCE(e.new_subscriptions, 0) AS new_subscriptions,
    COALESCE(e.churned_subscriptions, 0) AS churned_subscriptions
FROM snapshot_metrics s
LEFT JOIN event_metrics e
    ON e.month_start = DATE_TRUNC('month', s.snapshot_date)::date;

CREATE OR REPLACE VIEW mart_monthly_subscription_metrics AS
WITH monthly AS (
    SELECT
        month_end,
        active_subscriptions,
        active_customers,
        new_subscriptions,
        churned_subscriptions,
        LAG(active_subscriptions) OVER (ORDER BY month_end) AS starting_subscriptions
    FROM mart_monthly_revenue
)
SELECT
    month_end,
    active_subscriptions,
    active_customers,
    starting_subscriptions,
    new_subscriptions,
    churned_subscriptions,
    ROUND(
        churned_subscriptions::numeric / NULLIF(starting_subscriptions, 0),
        4
    ) AS subscription_churn_rate
FROM monthly;

CREATE OR REPLACE VIEW mart_revenue_by_plan AS
SELECT
    s.snapshot_date AS month_end,
    p.plan_name,
    p.plan_id,
    COUNT(DISTINCT s.subscription_id) FILTER (WHERE s.is_active) AS active_subscriptions,
    COUNT(DISTINCT s.customer_key) FILTER (WHERE s.is_active) AS active_customers,
    ROUND(COALESCE(SUM(s.mrr) FILTER (WHERE s.is_active), 0), 2) AS mrr
FROM fact_subscription_snapshot s
JOIN dim_plan p ON p.plan_key = s.plan_key
GROUP BY s.snapshot_date, p.plan_name, p.plan_id;

CREATE OR REPLACE VIEW mart_cohort_retention AS
WITH cohort_sizes AS (
    SELECT
        DATE_TRUNC('month', signup_date)::date AS cohort_month,
        COUNT(*) AS cohort_size
    FROM dim_customer
    GROUP BY DATE_TRUNC('month', signup_date)::date
), active_by_month AS (
    SELECT
        DATE_TRUNC('month', c.signup_date)::date AS cohort_month,
        DATE_TRUNC('month', s.snapshot_date)::date AS activity_month,
        (
            (EXTRACT(YEAR FROM s.snapshot_date) - EXTRACT(YEAR FROM c.signup_date)) * 12
            + EXTRACT(MONTH FROM s.snapshot_date) - EXTRACT(MONTH FROM c.signup_date)
        )::integer AS month_number,
        COUNT(DISTINCT c.customer_key) AS active_customers
    FROM fact_subscription_snapshot s
    JOIN dim_customer c ON c.customer_key = s.customer_key
    WHERE s.is_active
    GROUP BY 1, 2, 3
)
SELECT
    a.cohort_month,
    a.activity_month,
    a.month_number,
    cs.cohort_size,
    a.active_customers,
    ROUND(a.active_customers::numeric / NULLIF(cs.cohort_size, 0), 4) AS retention_rate
FROM active_by_month a
JOIN cohort_sizes cs USING (cohort_month);

-- This is observed historical paid revenue, not a predictive lifetime-value model.
CREATE OR REPLACE VIEW mart_customer_value AS
WITH paid_revenue AS (
    SELECT
        customer_key,
        SUM(amount) AS lifetime_paid_revenue,
        COUNT(*) AS paid_invoice_count,
        MAX(invoice_date) AS last_paid_invoice_date
    FROM fact_invoice
    WHERE status = 'paid'
    GROUP BY customer_key
), latest_snapshot AS (
    SELECT DISTINCT ON (customer_key)
        customer_key,
        mrr AS latest_mrr,
        is_active AS is_active_at_latest_snapshot,
        snapshot_date AS latest_snapshot_date
    FROM fact_subscription_snapshot
    ORDER BY customer_key, snapshot_date DESC
)
SELECT
    c.customer_id,
    c.country,
    c.acquisition_channel,
    c.segment,
    COALESCE(r.lifetime_paid_revenue, 0)::numeric(12, 2) AS lifetime_paid_revenue,
    COALESCE(r.paid_invoice_count, 0) AS paid_invoice_count,
    r.last_paid_invoice_date,
    COALESCE(s.latest_mrr, 0)::numeric(12, 2) AS latest_mrr,
    COALESCE(s.is_active_at_latest_snapshot, FALSE) AS is_active_at_latest_snapshot,
    s.latest_snapshot_date
FROM dim_customer c
LEFT JOIN paid_revenue r USING (customer_key)
LEFT JOIN latest_snapshot s USING (customer_key);
