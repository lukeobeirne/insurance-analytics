"""Independently reconstruct renewals and policy portfolio movements."""

import csv
from collections import defaultdict
from datetime import date
from decimal import Decimal

from src.generation.common import ROOT, load_config


RAW = ROOT / "data" / "raw"
OUTPUT = ROOT / "private" / "retention-validation"

DIMENSIONS = (
    "product_id",
    "region_id",
    "broker_id",
    "risk_segment",
)

RENEWAL_COLUMNS = (
    "renewal_id",
    "prior_policy_term_id",
    "policy_id",
    "product_id",
    "region_id",
    "broker_id",
    "risk_segment",
    "renewal_due_date",
    "renewal_month",
    "renewal_outcome",
    "decision_date",
    "prior_initial_premium",
    "renewal_offer_premium",
    "renewed_policy_term_id",
    "renewed_initial_premium",
    "eligible_count",
    "resolved_count",
    "pending_count",
    "renewed_count",
    "customer_nonrenewal_count",
    "insurer_nonrenewal_count",
    "offered_count",
    "resolved_offered_count",
    "offer_premium_change",
    "accepted_premium_change",
)

MOVEMENT_COLUMNS = (
    "opening_in_force",
    "new_business_terms",
    "renewal_terms",
    "cancelled_terms",
    "expired_terms",
    "closing_in_force",
)

ACTIVITY_COLUMNS = (
    "active_terms",
    "cancelled_active_terms",
    "opening_boundary_cancellations",
)


def read(name):
    with (RAW / f"{name}.csv").open(
        encoding="utf-8-sig", newline=""
    ) as handle:
        yield from csv.DictReader(handle)


def export(name, columns, records):
    with (OUTPUT / name).open(
        "w", encoding="utf-8", newline=""
    ) as handle:
        writer = csv.DictWriter(
            handle,
            fieldnames=columns,
            lineterminator="\n",
        )

        writer.writeheader()

        for row in records:
            writer.writerow({
                key: format(value, "f")
                if isinstance(value, Decimal)
                else value
                for key, value in row.items()
            })


def parse(value):
    return date.fromisoformat(value)


def month_start(value):
    return value.replace(day=1)


def next_month(value):
    if value.month == 12:
        return date(value.year + 1, 1, 1)

    return date(value.year, value.month + 1, 1)


def main():
    OUTPUT.mkdir(parents=True, exist_ok=True)

    config = load_config()
    cutoff = parse(config["valuation_date"])

    if next_month(month_start(cutoff)).toordinal() != (
        cutoff.toordinal() + 1
    ):
        raise ValueError("Valuation must be at month-end.")

    policies = {
        row["policy_id"]: row["product_id"]
        for row in read("policies")
    }

    terms = {
        row["policy_term_id"]: row
        for row in read("policy_terms")
    }

    def dimensions(term):
        return (
            policies[term["policy_id"]],
            term["region_id"],
            term["broker_id"],
            term["risk_segment"],
        )

    renewals = []

    for row in read("renewal_outcomes"):
        prior = terms[row["prior_policy_term_id"]]
        outcome = row["renewal_outcome"]

        offer = (
            Decimal(row["renewal_offer_premium"])
            if row["renewal_offer_premium"]
            else None
        )

        renewed = (
            terms[row["renewed_policy_term_id"]]
            if row["renewed_policy_term_id"]
            else None
        )

        prior_premium = Decimal(
            prior["initial_term_premium"]
        )

        renewed_premium = (
            Decimal(renewed["initial_term_premium"])
            if renewed else None
        )

        resolved = outcome != "pending"

        renewals.append({
            "renewal_id": row["renewal_id"],
            "prior_policy_term_id": row["prior_policy_term_id"],
            "policy_id": prior["policy_id"],

            **dict(zip(DIMENSIONS, dimensions(prior))),

            "renewal_due_date": row["renewal_due_date"],
            "renewal_month": row["renewal_due_date"][:7] + "-01",
            "renewal_outcome": outcome,
            "decision_date": row["decision_date"],
            "prior_initial_premium": prior_premium,
            "renewal_offer_premium": offer,
            "renewed_policy_term_id": row["renewed_policy_term_id"],
            "renewed_initial_premium": renewed_premium,
            "eligible_count": 1,
            "resolved_count": int(resolved),
            "pending_count": int(not resolved),
            "renewed_count": int(outcome == "renewed"),

            "customer_nonrenewal_count":
                int(outcome == "customer_nonrenewal"),

            "insurer_nonrenewal_count":
                int(outcome == "insurer_nonrenewal"),

            "offered_count": int(offer is not None),

            "resolved_offered_count":
                int(resolved and offer is not None),

            "offer_premium_change":
                offer - prior_premium
                if offer is not None else None,

            "accepted_premium_change":
                renewed_premium - prior_premium
                if renewed_premium is not None else None,
        })

    export(
        "renewal_performance.csv",
        RENEWAL_COLUMNS,
        renewals,
    )

    monthly = defaultdict(
        lambda: dict.fromkeys(MOVEMENT_COLUMNS, 0)
    )

    annual = defaultdict(
        lambda: dict.fromkeys(ACTIVITY_COLUMNS, 0)
    )

    for term in terms.values():
        start = parse(term["inception_date"])
        expiry = parse(term["scheduled_expiry_date"])

        cancelled = bool(term["cancellation_date"])

        end = (
            parse(term["cancellation_date"])
            if cancelled else expiry
        )

        segment = dimensions(term)

        month = month_start(start)

        while month <= cutoff and month <= end:
            following = next_month(month)

            key = (month.isoformat(), *segment)

            values = monthly[key]

            values["opening_in_force"] += int(
                start < month <= end
            )

            if month <= start < following:
                field = (
                    "new_business_terms"
                    if term["business_type"] == "new"
                    else "renewal_terms"
                )

                values[field] += 1

            if month <= end < following:
                field = (
                    "cancelled_terms"
                    if cancelled else "expired_terms"
                )

                values[field] += 1

            values["closing_in_force"] += int(
                start < following <= end
            )

            month = following

        for year in range(
            start.year,
            min(end.year, cutoff.year) + 1,
        ):
            first = date(year, 1, 1)
            following = date(year + 1, 1, 1)

            values = annual[(year, *segment)]

            active = (
                start < following and end > first
            )

            values["active_terms"] += int(active)

            if cancelled and first <= end < following:
                if active:
                    values["cancelled_active_terms"] += 1
                else:
                    values["opening_boundary_cancellations"] += 1

    monthly_keys = ("month_start", *DIMENSIONS)

    export(
        "monthly_policy_movements.csv",
        monthly_keys + MOVEMENT_COLUMNS,
        (
            {
                **dict(zip(monthly_keys, key)),
                **values,
            }
            for key, values in sorted(monthly.items())
        ),
    )

    annual_keys = ("year", *DIMENSIONS)

    export(
        "annual_policy_activity.csv",
        annual_keys + ACTIVITY_COLUMNS,
        (
            {
                **dict(zip(annual_keys, key)),
                **values,
            }
            for key, values in sorted(annual.items())
            if any(values.values())
        ),
    )

    print(f"Renewal opportunities: {len(renewals):,}")
    print(f"Monthly movement segments: {len(monthly):,}")

    for field in (
        "resolved_count",
        "pending_count",
        "renewed_count",
        "customer_nonrenewal_count",
        "insurer_nonrenewal_count",
    ):
        total = sum(row[field] for row in renewals)
        print(f"{field:32s} {total:>12,}")

    print(f"\nReference files exported to {OUTPUT}")


if __name__ == "__main__":
    main()
