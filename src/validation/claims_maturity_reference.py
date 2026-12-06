"""Reconstruct comparable claim development using source CSV records."""

import csv
from collections import defaultdict
from datetime import date, timedelta
from decimal import Decimal
from src.generation.common import ROOT, load_config


RAW = ROOT / "data" / "raw"
OUTPUT = ROOT / "private" / "ia-002" / "age180_reference.csv"

COLUMNS = (
    "claim_id",
    "observation_date",
    "paid_indemnity",
    "indemnity_case_reserve",
    "paid_lae",
    "lae_case_reserve",
    "is_closed",
)

ZERO = Decimal("0.00")


def read_csv(path):
    with path.open(
        encoding="utf-8-sig", newline=""
    ) as handle:
        yield from csv.DictReader(handle)


def main():
    cutoff = date.fromisoformat(
        load_config()["valuation_date"]
    )

    eligible = {}

    for claim in read_csv(RAW / "claims.csv"):
        accident = date.fromisoformat(
            claim["accident_date"]
        )

        if not (
            2023 <= accident.year <= 2025
            and accident.month <= 6
        ):
            continue

        observation = accident + timedelta(days=180)

        if observation > cutoff:
            raise ValueError(
                "Incomplete development observation."
            )

        reported = date.fromisoformat(
            claim["report_date"]
        )

        if reported > observation:
            continue

        closed = (
            bool(claim["closure_date"])
            and date.fromisoformat(
                claim["closure_date"]
            ) <= observation
        )

        eligible[claim["claim_id"]] = (
            observation, closed
        )

    ledger = defaultdict(
        lambda: defaultdict(lambda: ZERO)
    )

    for row in read_csv(
        RAW / "claim_transactions.csv"
    ):
        identifier = row["claim_id"]

        if identifier not in eligible:
            continue

        event = date.fromisoformat(
            row["transaction_date"]
        )

        if event <= eligible[identifier][0]:
            ledger[identifier][
                row["transaction_type"]
            ] += Decimal(row["amount"])

    OUTPUT.parent.mkdir(
        parents=True, exist_ok=True
    )

    with OUTPUT.open(
        "w", encoding="utf-8", newline=""
    ) as handle:

        writer = csv.writer(
            handle, lineterminator="\n"
        )

        writer.writerow(COLUMNS)

        for identifier, (observation, closed) in (
            eligible.items()
        ):
            balances = ledger[identifier]

            writer.writerow((
                identifier,
                observation.isoformat(),
                balances["indemnity_payment"],
                balances["indemnity_reserve_change"],
                balances["lae_payment"],
                balances["lae_reserve_change"],
                closed,
            ))

    print(
        f"Comparable claim positions: "
        f"{len(eligible):,}"
    )

    print(f"Independent reference: {OUTPUT}")


if __name__ == "__main__":
    main()
