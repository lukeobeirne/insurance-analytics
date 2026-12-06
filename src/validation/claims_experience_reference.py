"""Independently reconstruct claim positions and accident-period experience."""

import csv
from collections import defaultdict
from datetime import date
from decimal import Decimal

from src.generation.common import ROOT, load_config


RAW = ROOT / "data" / "raw"

OUTPUT = ROOT / "private" / "claims-experience-validation"

EARNINGS = (
    ROOT / "private" / "earnings-validation"
    / "monthly_earnings.csv"
)

LARGE_LOSS_THRESHOLD = Decimal("100000.00")

ZERO = Decimal("0")

CLAIM_COLUMNS = (
    "claim_id",
    "policy_term_id",
    "product_id",
    "region_id",
    "broker_id",
    "risk_segment",
    "accident_date",
    "report_date",
    "closure_date",
    "cause_of_loss",
    "valuation_date",
    "paid_indemnity",
    "indemnity_case_reserve",
    "paid_lae",
    "lae_case_reserve",
    "incurred_indemnity",
    "incurred_lae",
    "reporting_delay_days",
    "settlement_days",
    "is_large_loss",
)

KEYS = (
    "month_start",
    "product_id",
    "region_id",
    "risk_segment",
)

MEASURES = (
    "active_days",
    "earned_exposure",
    "earned_premium",
    "claim_count",
    "closed_claim_count",
    "open_claim_count",
    "zero_indemnity_claim_count",
    "large_loss_count",
    "large_loss_indemnity",
    "paid_indemnity",
    "indemnity_case_reserve",
    "paid_lae",
    "lae_case_reserve",
    "incurred_indemnity",
    "incurred_lae",
    "reporting_delay_days_total",
    "settlement_days_total",
)


def read_csv(path):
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

        for record in records:
            writer.writerow({
                key: format(value, "f")
                if isinstance(value, Decimal)
                else value
                for key, value in record.items()
            })


def main():
    config = load_config()
    cutoff = config["valuation_date"]

    policies = {
        row["policy_id"]: row["product_id"]
        for row in read_csv(RAW / "policies.csv")
    }

    terms = {
        row["policy_term_id"]: row
        for row in read_csv(RAW / "policy_terms.csv")
    }

    def segment(term):
        return (
            policies[term["policy_id"]],
            term["region_id"],
            term["risk_segment"],
        )

    def monthly_key(value, term):
        return (value[:7] + "-01", *segment(term))

    financials = defaultdict(
        lambda: defaultdict(lambda: ZERO)
    )

    for row in read_csv(
        RAW / "claim_transactions.csv"
    ):
        if row["transaction_date"] <= cutoff:
            financials[row["claim_id"]][
                row["transaction_type"]
            ] += Decimal(row["amount"])

    monthly = defaultdict(
        lambda: dict.fromkeys(MEASURES, ZERO)
    )

    for row in read_csv(EARNINGS):
        term = terms[row["policy_term_id"]]

        key = monthly_key(
            row["month_start"], term
        )

        for field in (
            "active_days",
            "earned_exposure",
            "earned_premium",
        ):
            monthly[key][field] += Decimal(row[field])

    claims = []

    for row in read_csv(RAW / "claims.csv"):
        if row["report_date"] > cutoff:
            continue

        identifier = row["claim_id"]

        term = terms[row["policy_term_id"]]
        ledger = financials[identifier]

        paid = ledger["indemnity_payment"]
        reserve = ledger["indemnity_reserve_change"]

        lae_paid = ledger["lae_payment"]
        lae_reserve = ledger["lae_reserve_change"]

        indemnity = paid + reserve
        lae = lae_paid + lae_reserve

        accident = date.fromisoformat(
            row["accident_date"]
        )

        reported = date.fromisoformat(
            row["report_date"]
        )

        closed = (
            bool(row["closure_date"])
            and row["closure_date"] <= cutoff
        )

        closure_date = (
            row["closure_date"] if closed else None
        )

        reporting_delay = (
            reported - accident
        ).days

        settlement_days = (
            (
                date.fromisoformat(closure_date)
                - reported
            ).days
            if closed else None
        )

        large = indemnity >= LARGE_LOSS_THRESHOLD

        claim = {
            "claim_id": identifier,
            "policy_term_id": row["policy_term_id"],
            "product_id": policies[term["policy_id"]],
            "region_id": term["region_id"],
            "broker_id": term["broker_id"],
            "risk_segment": term["risk_segment"],
            "accident_date": row["accident_date"],
            "report_date": row["report_date"],
            "closure_date": closure_date,
            "cause_of_loss": row["cause_of_loss"],
            "valuation_date": cutoff,
            "paid_indemnity": paid,
            "indemnity_case_reserve": reserve,
            "paid_lae": lae_paid,
            "lae_case_reserve": lae_reserve,
            "incurred_indemnity": indemnity,
            "incurred_lae": lae,
            "reporting_delay_days": reporting_delay,
            "settlement_days": settlement_days,
            "is_large_loss": large,
        }

        claims.append(claim)

        key = monthly_key(
            row["accident_date"], term
        )

        metrics = monthly[key]

        metrics["claim_count"] += 1
        metrics["closed_claim_count"] += int(closed)
        metrics["open_claim_count"] += int(not closed)

        metrics["zero_indemnity_claim_count"] += int(
            indemnity == ZERO
        )

        metrics["large_loss_count"] += int(large)

        if large:
            metrics["large_loss_indemnity"] += indemnity

        for field in (
            "paid_indemnity",
            "indemnity_case_reserve",
            "paid_lae",
            "lae_case_reserve",
            "incurred_indemnity",
            "incurred_lae",
        ):
            metrics[field] += claim[field]

        metrics["reporting_delay_days_total"] += (
            reporting_delay
        )

        if closed:
            metrics["settlement_days_total"] += (
                settlement_days
            )

    OUTPUT.mkdir(parents=True, exist_ok=True)

    export(
        OUTPUT / "claims_at_valuation.csv",
        CLAIM_COLUMNS,
        claims,
    )

    export(
        OUTPUT / "monthly_claims_experience.csv",
        KEYS + MEASURES,
        (
            {
                **dict(zip(KEYS, key)),
                **metrics,
            }
            for key, metrics in sorted(monthly.items())
        ),
    )

    print(f"Claim positions: {len(claims):,}")
    print(f"Monthly experience segments: {len(monthly):,}")

    for field in MEASURES:
        total = sum(
            metrics[field]
            for metrics in monthly.values()
        )

        print(f"{field:32s} {total:>22,.6f}")

    print(f"\nReference files exported to {OUTPUT}")


if __name__ == "__main__":
    main()
