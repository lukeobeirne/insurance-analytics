"""Independently reconstruct underwriting and distribution measures."""

import csv
from collections import defaultdict
from datetime import date
from decimal import Decimal

from src.generation.common import ROOT


RAW = ROOT / "data" / "raw"

OUTPUT = ROOT / "private" / "underwriting-validation"

EARNINGS = (
    ROOT / "private" / "earnings-validation"
    / "monthly_earnings.csv"
)

CLAIMS = (
    ROOT / "private" / "claims-experience-validation"
    / "claims_at_valuation.csv"
)

ZERO = Decimal("0")

SUBMISSION_COLUMNS = (
    "submission_id",
    "submission_date",
    "submission_month",
    "product_id",
    "region_id",
    "broker_id",
    "risk_segment",
    "quote_date",
    "bind_date",
    "decision_date",
    "final_outcome",
    "quoted_premium",
    "bound_policy_term_id",
    "bound_inception_date",
    "bound_initial_premium",
    "bound_insured_value",
    "bound_deductible",
    "submission_count",
    "quoted_count",
    "resolved_count",
    "pending_count",
    "resolved_quoted_count",
    "bound_count",
    "declined_count",
    "withdrawn_count",
    "expired_count",
    "quote_delay_days",
    "decision_delay_days",
    "bind_to_inception_days",
)

KEYS = (
    "month_start",
    "product_id",
    "region_id",
    "broker_id",
    "risk_segment",
    "business_type",
)

MEASURES = (
    "active_days",
    "earned_exposure",
    "earned_premium",
    "claim_count",
    "incurred_indemnity",
    "incurred_lae",
    "large_loss_count",
    "large_loss_indemnity",
)


def read(path):
    with path.open(
        encoding="utf-8-sig", newline=""
    ) as handle:
        yield from csv.DictReader(handle)


def export(path, columns, records):
    with path.open(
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


def days_between(start, end):
    if not start or not end:
        return None

    return (
        date.fromisoformat(end)
        - date.fromisoformat(start)
    ).days


def main():
    OUTPUT.mkdir(parents=True, exist_ok=True)

    policies = {
        row["policy_id"]: row["product_id"]
        for row in read(RAW / "policies.csv")
    }

    terms = {
        row["policy_term_id"]: row
        for row in read(RAW / "policy_terms.csv")
    }

    submissions = []

    for row in read(RAW / "submissions.csv"):
        outcome = row["final_outcome"]
        quoted = bool(row["quote_date"])
        resolved = outcome != "pending"
        bound = outcome == "bound"

        term = (
            terms[row["bound_policy_term_id"]]
            if bound else {}
        )

        record = {
            field: row[field]
            for field in SUBMISSION_COLUMNS
            if field in row
        }

        record.update({
            "submission_month":
                row["submission_date"][:7] + "-01",

            "bound_inception_date":
                term.get("inception_date"),

            "bound_initial_premium":
                term.get("initial_term_premium"),

            "bound_insured_value":
                term.get("insured_value"),

            "bound_deductible":
                term.get("deductible"),

            "submission_count": 1,
            "quoted_count": int(quoted),
            "resolved_count": int(resolved),
            "pending_count": int(not resolved),

            "resolved_quoted_count":
                int(resolved and quoted),

            "bound_count": int(bound),
            "declined_count": int(outcome == "declined"),
            "withdrawn_count": int(outcome == "withdrawn"),
            "expired_count": int(outcome == "expired"),

            "quote_delay_days": days_between(
                row["submission_date"],
                row["quote_date"],
            ),

            "decision_delay_days": days_between(
                row["submission_date"],
                row["decision_date"],
            ),

            "bind_to_inception_days": days_between(
                row["bind_date"],
                term.get("inception_date"),
            ),
        })

        submissions.append(record)

    export(
        OUTPUT / "submission_performance.csv",
        SUBMISSION_COLUMNS,
        submissions,
    )

    monthly = defaultdict(
        lambda: dict.fromkeys(MEASURES, ZERO)
    )

    def segment_key(month, term_id):
        term = terms[term_id]

        return (
            month,
            policies[term["policy_id"]],
            term["region_id"],
            term["broker_id"],
            term["risk_segment"],
            term["business_type"],
        )

    for row in read(EARNINGS):
        key = segment_key(
            row["month_start"],
            row["policy_term_id"],
        )

        for field in (
            "active_days",
            "earned_exposure",
            "earned_premium",
        ):
            monthly[key][field] += Decimal(row[field])

    for row in read(CLAIMS):
        key = segment_key(
            row["accident_date"][:7] + "-01",
            row["policy_term_id"],
        )

        metrics = monthly[key]

        indemnity = Decimal(row["incurred_indemnity"])

        metrics["claim_count"] += 1
        metrics["incurred_indemnity"] += indemnity
        metrics["incurred_lae"] += Decimal(
            row["incurred_lae"]
        )

        if indemnity >= Decimal("100000"):
            metrics["large_loss_count"] += 1
            metrics["large_loss_indemnity"] += indemnity

    export(
        OUTPUT / "monthly_underwriting_exposure.csv",
        KEYS + MEASURES,
        (
            {
                **dict(zip(KEYS, key)),
                **metrics,
            }
            for key, metrics in sorted(monthly.items())
        ),
    )

    print(f"Submission records: {len(submissions):,}")

    for field in (
        "quoted_count",
        "resolved_count",
        "pending_count",
        "bound_count",
        "declined_count",
        "withdrawn_count",
        "expired_count",
    ):
        total = sum(
            row[field] for row in submissions
        )

        print(f"{field:28s} {total:>12,}")

    bound_premium = sum(
        Decimal(row["bound_initial_premium"])
        for row in submissions
        if row["bound_count"]
    )

    print(
        f"Bound initial premium: "
        f"CAD {bound_premium:,.2f}"
    )

    print(
        f"\nMonthly underwriting segments: "
        f"{len(monthly):,}"
    )

    for field in MEASURES:
        total = sum(
            row[field] for row in monthly.values()
        )

        print(f"{field:28s} {total:>20,.6f}")

    print(f"\nReference files exported to {OUTPUT}")


if __name__ == "__main__":
    main()
