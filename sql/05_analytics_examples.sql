-- 1. Latest monthly recurring revenue and annualized run rate.
SELECT month_end, mrr, arr, active_subscriptions, active_customers
FROM mart_monthly_revenue
ORDER BY month_end DESC
LIMIT 12;

-- 2. Monthly subscription churn rate.
SELECT month_end, starting_subscriptions, churned_subscriptions, subscription_churn_rate
FROM mart_monthly_subscription_metrics
ORDER BY month_end;

-- 3. Plan mix and MRR for the latest available month.
SELECT plan_name, active_subscriptions, active_customers, mrr
FROM mart_revenue_by_plan
WHERE month_end = (SELECT MAX(month_end) FROM mart_revenue_by_plan)
ORDER BY mrr DESC;

-- 4. Cohort retention by month since signup (useful for a heatmap).
SELECT cohort_month, month_number, cohort_size, active_customers, retention_rate
FROM mart_cohort_retention
ORDER BY cohort_month, month_number;

-- 5. Observed lifetime paid revenue by acquisition channel.
SELECT
    acquisition_channel,
    COUNT(*) AS customers,
    ROUND(AVG(lifetime_paid_revenue), 2) AS average_observed_paid_revenue,
    ROUND(SUM(lifetime_paid_revenue), 2) AS total_observed_paid_revenue
FROM mart_customer_value
GROUP BY acquisition_channel
ORDER BY total_observed_paid_revenue DESC;

-- 6. Expansion and contraction MRR by month.
SELECT month_end, expansion_mrr, contraction_mrr, churned_mrr,
       expansion_mrr - contraction_mrr - churned_mrr AS net_existing_customer_mrr_change
FROM mart_monthly_revenue
ORDER BY month_end;
