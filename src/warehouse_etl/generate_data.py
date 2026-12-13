"""Generate deterministic, fictional SaaS source-system CSV files.

All generated records are synthetic. No real customer or payment information is used.
"""

from __future__ import annotations

import csv
import json
import random
from calendar import monthrange
from datetime import date, timedelta
from pathlib import Path
from typing import Iterable


PLANS = [
    {"plan_id": "starter_monthly", "plan_name": "Starter", "billing_interval_months": 1, "price": 19.00},
    {"plan_id": "pro_monthly", "plan_name": "Pro", "billing_interval_months": 1, "price": 49.00},
    {"plan_id": "business_monthly", "plan_name": "Business", "billing_interval_months": 1, "price": 99.00},
    {"plan_id": "starter_annual", "plan_name": "Starter", "billing_interval_months": 12, "price": 190.00},
    {"plan_id": "pro_annual", "plan_name": "Pro", "billing_interval_months": 12, "price": 490.00},
    {"plan_id": "business_annual", "plan_name": "Business", "billing_interval_months": 12, "price": 990.00},
]

COUNTRIES = ["United States", "United Kingdom", "India", "Canada", "Australia", "Germany"]
CHANNELS = ["organic", "paid_search", "referral", "social", "partner"]
SEGMENTS = ["startup", "small_business", "mid_market", "enterprise"]
CANCEL_REASONS = ["price", "missing_features", "low_usage", "competitor", "business_closed"]
CHANGE_REASONS = ["feature_needs", "business_growth", "cost_optimization", "annual_preference"]


def add_months(value: date, months: int) -> date:
    """Add calendar months while keeping the day valid for the target month."""
    month_index = value.month - 1 + months
    year = value.year + month_index // 12
    month = month_index % 12 + 1
    day = min(value.day, monthrange(year, month)[1])
    return date(year, month, day)


def _write_csv(path: Path, fieldnames: list[str], rows: Iterable[dict]) -> int:
    path.parent.mkdir(parents=True, exist_ok=True)
    count = 0
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fieldnames)
        writer.writeheader()
        for row in rows:
            writer.writerow(row)
            count += 1
    return count


def generate_dataset(
    output_dir: str | Path,
    customer_count: int = 250,
    seed: int = 42,
    data_end_date: str = "2026-11-30",
) -> dict[str, int]:
    """Create customers, subscriptions, lifecycle events, and invoices as CSVs."""
    if customer_count < 10:
        raise ValueError("customer_count must be at least 10 to create a useful dataset")

    output_path = Path(output_dir)
    output_path.mkdir(parents=True, exist_ok=True)
    rng = random.Random(seed)
    end_date = date.fromisoformat(data_end_date)
    earliest_signup = date(2023, 1, 1)
    latest_signup = end_date - timedelta(days=60)
    if latest_signup < earliest_signup:
        raise ValueError("data_end_date must be at least 60 days after 2023-01-01")

    customers: list[dict] = []
    for index in range(1, customer_count + 1):
        signup = earliest_signup + timedelta(days=rng.randint(0, (latest_signup - earliest_signup).days))
        customers.append(
            {
                "customer_id": f"CUS-{index:05d}",
                "signup_date": signup.isoformat(),
                "country": rng.choice(COUNTRIES),
                "acquisition_channel": rng.choices(CHANNELS, weights=[35, 25, 18, 12, 10])[0],
                "segment": rng.choices(SEGMENTS, weights=[35, 35, 22, 8])[0],
            }
        )

    plan_by_id = {plan["plan_id"]: plan for plan in PLANS}
    customer_lookup = {row["customer_id"]: row for row in customers}
    chosen_customers = rng.sample(customers, k=max(1, int(customer_count * 0.82)))
    subscriptions: list[dict] = []
    events: list[dict] = []
    invoices: list[dict] = []
    event_counter = 0
    invoice_counter = 0

    def add_event(
        subscription_id: str,
        customer_id: str,
        event_type: str,
        event_date: date,
        old_plan_id: str | None,
        new_plan_id: str | None,
        reason: str,
    ) -> None:
        nonlocal event_counter
        event_counter += 1
        events.append(
            {
                "event_id": f"EVT-{event_counter:07d}",
                "subscription_id": subscription_id,
                "customer_id": customer_id,
                "event_type": event_type,
                "event_date": event_date.isoformat(),
                "old_plan_id": old_plan_id or "",
                "new_plan_id": new_plan_id or "",
                "event_reason": reason,
            }
        )

    for index, customer in enumerate(chosen_customers, start=1):
        customer_id = customer["customer_id"]
        signup_date = date.fromisoformat(customer_lookup[customer_id]["signup_date"])
        start_date = min(signup_date + timedelta(days=rng.randint(0, 45)), end_date)
        subscription_id = f"SUB-{index:05d}"
        subscriptions.append(
            {
                "subscription_id": subscription_id,
                "customer_id": customer_id,
                "start_date": start_date.isoformat(),
            }
        )

        current_plan = rng.choice(["starter_monthly", "pro_monthly", "business_monthly", "starter_annual", "pro_annual"])
        add_event(subscription_id, customer_id, "created", start_date, None, current_plan, "initial_signup")
        lifecycle: list[tuple[date, str, str | None]] = [(start_date, "created", current_plan)]
        cursor_date = start_date

        # A subset of subscriptions change plan once or twice.
        for _ in range(rng.choices([0, 1, 2], weights=[48, 40, 12])[0]):
            change_date = add_months(cursor_date, rng.randint(2, 9)) + timedelta(days=rng.randint(0, 10))
            if change_date > end_date - timedelta(days=30):
                break
            old_plan = current_plan
            old_value = plan_by_id[old_plan]["price"] / plan_by_id[old_plan]["billing_interval_months"]
            alternatives = [
                plan_id
                for plan_id, plan in plan_by_id.items()
                if plan_id != old_plan
                and abs((plan["price"] / plan["billing_interval_months"]) - old_value) > 0.01
            ]
            current_plan = rng.choice(alternatives)
            new_value = plan_by_id[current_plan]["price"] / plan_by_id[current_plan]["billing_interval_months"]
            event_type = "upgraded" if new_value > old_value else "downgraded"
            add_event(
                subscription_id,
                customer_id,
                event_type,
                change_date,
                old_plan,
                current_plan,
                rng.choice(CHANGE_REASONS),
            )
            lifecycle.append((change_date, event_type, current_plan))
            cursor_date = change_date

        cancellation_date: date | None = None
        if rng.random() < 0.27:
            earliest_cancel = max(start_date + timedelta(days=90), cursor_date + timedelta(days=30))
            if earliest_cancel <= end_date:
                cancellation_date = earliest_cancel + timedelta(
                    days=rng.randint(0, (end_date - earliest_cancel).days)
                )
                add_event(
                    subscription_id,
                    customer_id,
                    "cancelled",
                    cancellation_date,
                    current_plan,
                    None,
                    rng.choice(CANCEL_REASONS),
                )
                lifecycle.append((cancellation_date, "cancelled", None))

        # Create invoices on each plan's billing cadence. The plan in effect on
        # the invoice date determines the billed amount and billing interval.
        invoice_date = start_date
        while invoice_date <= end_date and (cancellation_date is None or invoice_date <= cancellation_date):
            applicable = [item for item in lifecycle if item[0] <= invoice_date]
            latest = max(applicable, key=lambda item: item[0])
            if latest[1] == "cancelled":
                break
            active_plan_id = latest[2]
            if active_plan_id is None:
                break
            plan = plan_by_id[active_plan_id]
            invoice_counter += 1
            payment_status = rng.choices(["paid", "failed", "past_due"], weights=[92, 5, 3])[0]
            period_end = add_months(invoice_date, plan["billing_interval_months"]) - timedelta(days=1)
            invoices.append(
                {
                    "invoice_id": f"INV-{invoice_counter:07d}",
                    "subscription_id": subscription_id,
                    "plan_id": active_plan_id,
                    "invoice_date": invoice_date.isoformat(),
                    "period_start": invoice_date.isoformat(),
                    "period_end": period_end.isoformat(),
                    "amount": f"{plan['price']:.2f}",
                    "currency": "USD",
                    "status": payment_status,
                }
            )
            invoice_date = add_months(invoice_date, plan["billing_interval_months"])

    # Stable ordering makes generated files easy to diff and inspect.
    events.sort(key=lambda row: (row["event_date"], row["event_id"]))
    invoices.sort(key=lambda row: (row["invoice_date"], row["invoice_id"]))

    counts = {
        "customers": _write_csv(
            output_path / "customers.csv",
            ["customer_id", "signup_date", "country", "acquisition_channel", "segment"],
            customers,
        ),
        "plans": _write_csv(
            output_path / "plans.csv",
            ["plan_id", "plan_name", "billing_interval_months", "price", "currency"],
            [dict(plan, currency="USD") for plan in PLANS],
        ),
        "subscriptions": _write_csv(
            output_path / "subscriptions.csv",
            ["subscription_id", "customer_id", "start_date"],
            subscriptions,
        ),
        "subscription_events": _write_csv(
            output_path / "subscription_events.csv",
            ["event_id", "subscription_id", "customer_id", "event_type", "event_date", "old_plan_id", "new_plan_id", "event_reason"],
            events,
        ),
        "invoices": _write_csv(
            output_path / "invoices.csv",
            ["invoice_id", "subscription_id", "plan_id", "invoice_date", "period_start", "period_end", "amount", "currency", "status"],
            invoices,
        ),
    }
    manifest = {
        "description": "Synthetic SaaS subscription dataset; no real personal or payment data.",
        "seed": seed,
        "data_end_date": end_date.isoformat(),
        "row_counts": counts,
    }
    (output_path / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    return counts
