"""Generate monthly allocated underwriting expenses."""

import calendar
from collections import defaultdict
from datetime import date, timedelta
from decimal import Decimal

from .common import money
from .premiums import interval_earned


ZERO = Decimal("0.00")

COLUMNS = (
    "expense_id",
    "month_start",
    "product_id",
    "region_id",
    "expense_category",
    "amount",
)

CATEGORIES = (
    "commission",
    "underwriting",
    "administration",
)


def next_month(value):
    if value.month == 12:
        return date(value.year + 1, 1, 1)

    return date(value.year, value.month + 1, 1)


def months(start, end):
    """Yield month starts within a half-open interval."""

    current = start.replace(day=1)

    while current < end:
        yield current
        current = next_month(current)


def generate(config, lifecycle, premium_transactions):
    history = date.fromisoformat(config["history_start"])

    cutoff_end = (
        date.fromisoformat(config["valuation_date"])
        + timedelta(days=1)
    )

    products = {
        row["product_id"]: row["product_code"]
        for row in lifecycle["products"]
    }

    policies = {
        row["policy_id"]: row
        for row in lifecycle["policies"]
    }

    regions = sorted(
        row["region_id"] for row in lifecycle["regions"]
    )

    originals = defaultdict(list)

    for transaction in premium_transactions:
        if transaction["transaction_type"] != "cancellation":
            originals[transaction["policy_term_id"]].append(
                transaction
            )

    earned = defaultdict(lambda: ZERO)
    exposure = defaultdict(lambda: Decimal("0"))

    for term in lifecycle["policy_terms"]:
        policy = policies[term["policy_id"]]

        product_id = policy["product_id"]
        region_id = term["region_id"]

        start = max(
            history,
            term["inception_date"],
        )

        end = min(
            term["cancellation_date"]
            or term["scheduled_expiry_date"],
            cutoff_end,
        )

        if end <= start:
            continue

        for month in months(start, end):
            interval_start = max(start, month)

            interval_end = min(
                end, next_month(month)
            )

            active_days = (
                interval_end - interval_start
            ).days

            year_days = (
                366 if calendar.isleap(month.year) else 365
            )

            key = (month, product_id, region_id)

            exposure[key] += (
                Decimal(active_days) / Decimal(year_days)
            )

            earned[key] += sum(
                (
                    interval_earned(
                        transaction,
                        interval_start,
                        interval_end,
                    )
                    for transaction in originals[
                        term["policy_term_id"]
                    ]
                ),
                ZERO,
            )

    expenses = []

    for month in months(history, cutoff_end):
        for product_id in sorted(products):
            settings = config["products"][
                products[product_id]
            ]

            for region_id in regions:
                key = (month, product_id, region_id)

                amounts = {
                    "commission": money(
                        earned[key]
                        * Decimal(str(settings["commission_rate"]))
                    ),
                    "underwriting": money(
                        exposure[key]
                        * Decimal(str(
                            settings["annual_underwriting_cost"]
                        ))
                    ),
                    "administration": money(
                        exposure[key]
                        * Decimal(str(
                            settings["annual_administration_cost"]
                        ))
                    ),
                }

                for category in CATEGORIES:
                    amount = amounts[category]

                    if amount < ZERO:
                        raise ValueError(
                            f"Negative expense: {key}, {category}"
                        )

                    expenses.append({
                        "expense_id": len(expenses) + 1,
                        "month_start": month,
                        "product_id": product_id,
                        "region_id": region_id,
                        "expense_category": category,
                        "amount": amount,
                    })

    return expenses
