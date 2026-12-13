-- Each row reports a named check and the number of violating records.
-- The Python runner fails the pipeline if any violation_count is greater than 0.
SELECT 'missing_dataset_control' AS check_name, CASE WHEN COUNT(*) = 1 THEN 0 ELSE 1 END::bigint AS violation_count
FROM stg_dataset_control
UNION ALL
SELECT 'subscriptions_without_customer' AS check_name, COUNT(*)::bigint AS violation_count
FROM stg_subscriptions s
LEFT JOIN stg_customers c USING (customer_id)
WHERE c.customer_id IS NULL
UNION ALL
SELECT 'events_without_subscription', COUNT(*)::bigint
FROM stg_subscription_events e
LEFT JOIN stg_subscriptions s USING (subscription_id)
WHERE s.subscription_id IS NULL
UNION ALL
SELECT 'events_without_customer', COUNT(*)::bigint
FROM stg_subscription_events e
LEFT JOIN stg_customers c USING (customer_id)
WHERE c.customer_id IS NULL
UNION ALL
SELECT 'events_with_customer_mismatch', COUNT(*)::bigint
FROM stg_subscription_events e
JOIN stg_subscriptions s USING (subscription_id)
WHERE e.customer_id <> s.customer_id
UNION ALL
SELECT 'subscriptions_without_created_event', COUNT(*)::bigint
FROM stg_subscriptions s
WHERE NOT EXISTS (
    SELECT 1 FROM stg_subscription_events e
    WHERE e.subscription_id = s.subscription_id AND e.event_type = 'created'
)
UNION ALL
SELECT 'events_before_subscription_start', COUNT(*)::bigint
FROM stg_subscription_events e
JOIN stg_subscriptions s USING (subscription_id)
WHERE e.event_date < s.start_date
UNION ALL
SELECT 'events_with_invalid_type', COUNT(*)::bigint
FROM stg_subscription_events
WHERE event_type NOT IN ('created', 'upgraded', 'downgraded', 'cancelled')
UNION ALL
SELECT 'plans_with_invalid_price_or_interval', COUNT(*)::bigint
FROM stg_plans
WHERE price < 0 OR billing_interval_months <= 0
UNION ALL
SELECT 'events_with_unknown_plan', COUNT(*)::bigint
FROM stg_subscription_events e
LEFT JOIN stg_plans old_plan ON old_plan.plan_id = NULLIF(e.old_plan_id, '')
LEFT JOIN stg_plans new_plan ON new_plan.plan_id = NULLIF(e.new_plan_id, '')
WHERE (e.old_plan_id <> '' AND old_plan.plan_id IS NULL)
   OR (e.new_plan_id <> '' AND new_plan.plan_id IS NULL)
UNION ALL
SELECT 'invoices_without_subscription', COUNT(*)::bigint
FROM stg_invoices i
LEFT JOIN stg_subscriptions s USING (subscription_id)
WHERE s.subscription_id IS NULL
UNION ALL
SELECT 'invoices_with_unknown_plan', COUNT(*)::bigint
FROM stg_invoices i
LEFT JOIN stg_plans p USING (plan_id)
WHERE p.plan_id IS NULL
UNION ALL
SELECT 'invoices_with_invalid_amount', COUNT(*)::bigint
FROM stg_invoices
WHERE amount < 0
UNION ALL
SELECT 'invoices_with_invalid_status', COUNT(*)::bigint
FROM stg_invoices
WHERE status NOT IN ('paid', 'failed', 'past_due')
UNION ALL
SELECT 'invoices_with_reversed_period', COUNT(*)::bigint
FROM stg_invoices
WHERE period_end < period_start
UNION ALL
SELECT 'subscriptions_with_start_before_signup', COUNT(*)::bigint
FROM stg_subscriptions s
JOIN stg_customers c USING (customer_id)
WHERE s.start_date < c.signup_date
UNION ALL
SELECT 'duplicate_customer_ids', COUNT(*)::bigint
FROM (SELECT customer_id FROM stg_customers GROUP BY customer_id HAVING COUNT(*) > 1) q
UNION ALL
SELECT 'duplicate_plan_ids', COUNT(*)::bigint
FROM (SELECT plan_id FROM stg_plans GROUP BY plan_id HAVING COUNT(*) > 1) q
UNION ALL
SELECT 'duplicate_subscription_ids', COUNT(*)::bigint
FROM (SELECT subscription_id FROM stg_subscriptions GROUP BY subscription_id HAVING COUNT(*) > 1) q
UNION ALL
SELECT 'duplicate_event_ids', COUNT(*)::bigint
FROM (SELECT event_id FROM stg_subscription_events GROUP BY event_id HAVING COUNT(*) > 1) q
UNION ALL
SELECT 'duplicate_invoice_ids', COUNT(*)::bigint
FROM (SELECT invoice_id FROM stg_invoices GROUP BY invoice_id HAVING COUNT(*) > 1) q;
