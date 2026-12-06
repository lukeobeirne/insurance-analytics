"""Build independent monthly portfolio financial control totals."""

import csv
from collections import defaultdict
from decimal import Decimal

from src.generation.common import ROOT


RAW = ROOT / "data" / "raw"

EARNINGS = (
    ROOT
    / "private"
    / "earnings-validation"
    / "monthly_earnings.csv"
)

OUTPUT = (
    ROOT
    / "private"
    / "profitability-validation"
    / "monthly_portfolio.csv"
)

KEYS = (
    "month_start",
    "product_id",
    "region_id",
)

MEASURES = (
    "written_premium",
    "earned_premium",
    "active_days",
    "earned_exposure",
    "paid_indemnity",
    "indemnity_reserve_movement",
    "paid_lae",
    "lae_reserve_movement",
    "commission_expense",
    "underwriting_expense",
    "administration_expense",
)

DERIVED = (
    "incurred_indemnity",
    "incurred_lae",
    "total_incurred",
    "total_underwriting_expenses",
    "underwriting_result",
)

ZERO = Decimal("0")


def read_csv(path):
    with path.open(
        encoding="utf-8-sig", newline=""
    ) as handle:
        yield from csv.DictReader(handle)


def month_start(value):
    return value[:7] + "-01"


def main():
    policies = {
        row["policy_id"]: row["product_id"]
        for row in read_csv(RAW / "policies.csv")
    }

    terms = {
        row["policy_term_id"]: (
            policies[row["policy_id"]],
            row["region_id"],
        )
        for row in read_csv(RAW / "policy_terms.csv")
    }

    claims = {
        row["claim_id"]: row["policy_term_id"]
        for row in read_csv(RAW / "claims.csv")
    }

    values = defaultdict(
        lambda: dict.fromkeys(MEASURES, ZERO)
    )

    def term_key(value, term_id):
        return (month_start(value), *terms[term_id])

    for row in read_csv(RAW / "premium_transactions.csv"):
        key = term_key(
            row["booking_date"], row["policy_term_id"]
        )

        values[key]["written_premium"] += Decimal(
            row["written_premium_amount"]
        )

    for row in read_csv(EARNINGS):
        key = term_key(
            row["month_start"], row["policy_term_id"]
        )

        for field in (
            "earned_premium",
            "active_days",
            "earned_exposure",
        ):
            values[key][field] += Decimal(row[field])

    claim_mapping = {
        "indemnity_payment": "paid_indemnity",
        "indemnity_reserve_change": "indemnity_reserve_movement",
        "lae_payment": "paid_lae",
        "lae_reserve_change": "lae_reserve_movement",
    }

    for row in read_csv(RAW / "claim_transactions.csv"):
        key = term_key(
            row["transaction_date"],
            claims[row["claim_id"]],
        )

        field = claim_mapping[row["transaction_type"]]

        values[key][field] += Decimal(row["amount"])

    expense_mapping = {
        "commission": "commission_expense",
        "underwriting": "underwriting_expense",
        "administration": "administration_expense",
    }

    for row in read_csv(RAW / "expenses.csv"):
        key = tuple(row[field] for field in KEYS)

        field = expense_mapping[row["expense_category"]]

        values[key][field] += Decimal(row["amount"])

    OUTPUT.parent.mkdir(
        parents=True, exist_ok=True
    )

    annual = defaultdict(
        lambda: defaultdict(lambda: ZERO)
    )

    with OUTPUT.open(
        "w", encoding="utf-8", newline=""
    ) as handle:
        writer = csv.DictWriter(
            handle,
            fieldnames=KEYS + MEASURES + DERIVED,
            lineterminator="\n",
        )

        writer.writeheader()

        for key, metrics in sorted(values.items()):
            indemnity = (
                metrics["paid_indemnity"]
                + metrics["indemnity_reserve_movement"]
            )

            lae = (
                metrics["paid_lae"]
                + metrics["lae_reserve_movement"]
            )

            incurred = indemnity + lae

            expenses = sum(
                metrics[field]
                for field in (
                    "commission_expense",
                    "underwriting_expense",
                    "administration_expense",
                )
            )

            derived = {
                "incurred_indemnity": indemnity,
                "incurred_lae": lae,
                "total_incurred": incurred,
                "total_underwriting_expenses": expenses,
                "underwriting_result": (
                    metrics["earned_premium"]
                    - incurred
                    - expenses
                ),
            }

            record = {**metrics, **derived}

            writer.writerow({
                **dict(zip(KEYS, key)),
                **{
                    field: format(value, "f")
                    for field, value in record.items()
                },
            })

            for field, value in record.items():
                annual[key[0][:4]][field] += value

    print(f"Reference monthly segments: {len(values):,}")

    for year, metrics in sorted(annual.items()):
        earned = metrics["earned_premium"]

        combined = (
            metrics["total_incurred"]
            + metrics["total_underwriting_expenses"]
        ) / earned if earned else None

        print(f"\n{year}")
        print(f"Written premium: {metrics['written_premium']:,.2f}")
        print(f"Earned premium: {earned:,.2f}")
        print(f"Incurred losses and LAE: {metrics['total_incurred']:,.2f}")
        print(f"Expenses: {metrics['total_underwriting_expenses']:,.2f}")
        print(f"Underwriting result: {metrics['underwriting_result']:,.2f}")

        if combined is not None:
            print(f"Combined ratio: {combined:.2%}")

    print(f"\nReference exported to {OUTPUT}")


if __name__ == "__main__":
    main()
