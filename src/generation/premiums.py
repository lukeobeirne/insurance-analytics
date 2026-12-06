"""Generate premium movements with exact financial allocation."""

import argparse
import json
import platform
import random
from collections import Counter
from datetime import date, timedelta
from decimal import Decimal
from pathlib import Path

from .common import (
    ROOT,
    CONFIG_PATH,
    file_hash,
    load_config,
    money,
    write_csv,
)

from .lifecycle import generate as generate_lifecycle


COLUMNS = (
    "premium_transaction_id",
    "policy_term_id",
    "transaction_type",
    "booking_date",
    "effective_from",
    "effective_to",
    "written_premium_amount",
)

ZERO = Decimal("0.00")


def cumulative_earned(transaction, boundary):
    """Calculate cumulative earnings before an exclusive boundary."""

    if transaction["transaction_type"] == "cancellation":
        raise ValueError(
            "Cancellation credits must reverse original schedules."
        )

    start = transaction["effective_from"]
    end = transaction["effective_to"]
    amount = transaction["written_premium_amount"]

    duration = (end - start).days

    if duration <= 0:
        raise ValueError("Invalid premium effective period.")

    elapsed = max(
        0,
        min(duration, (boundary - start).days),
    )

    return money(
        amount * Decimal(elapsed) / Decimal(duration)
    )


def interval_earned(transaction, start, end):
    """Allocate earnings to a half-open interval."""

    if end < start:
        raise ValueError("Invalid earning interval.")

    return (
        cumulative_earned(transaction, end)
        - cumulative_earned(transaction, start)
    )


def remaining_premium(transaction, boundary):
    return (
        transaction["written_premium_amount"]
        - cumulative_earned(transaction, boundary)
    )


def cancellation_credit(transactions, cancellation_date):
    """Return all remaining unearned premium."""

    return -sum(
        (
            remaining_premium(row, cancellation_date)
            for row in transactions
        ),
        ZERO,
    )


def generate(config, policy_terms):
    rng = random.Random(f'{config["seed"]}:premiums')

    cutoff = date.fromisoformat(config["valuation_date"])

    endorsement_probability = config["policy_lifecycle"][
        "endorsement_probability"
    ]

    transactions = []

    def create_transaction(
        term_id, transaction_type, start, end, amount
    ):
        row = {
            "premium_transaction_id": len(transactions) + 1,
            "policy_term_id": term_id,
            "transaction_type": transaction_type,
            "booking_date": start,
            "effective_from": start,
            "effective_to": end,
            "written_premium_amount": money(amount),
        }

        transactions.append(row)

        return row

    for term in policy_terms:
        term_id = term["policy_term_id"]
        inception = term["inception_date"]
        expiry = term["scheduled_expiry_date"]
        cancellation = term["cancellation_date"]

        active_end = cancellation or expiry

        issuance = create_transaction(
            term_id,
            "issuance",
            inception,
            expiry,
            term["initial_term_premium"],
        )

        originals = [issuance]

        # Propose an endorsement within the scheduled term.
        # Retain it only if coverage remains active and observed.

        if rng.random() < endorsement_probability:
            endorsement_date = inception + timedelta(
                days=rng.randint(
                    1, (expiry - inception).days - 1
                )
            )

            if (
                endorsement_date < active_end
                and endorsement_date <= cutoff
            ):
                remaining = remaining_premium(
                    issuance, endorsement_date
                )

                adjustment_rate = Decimal(
                    str(rng.uniform(0.03, 0.15))
                )

                adjustment = money(
                    remaining * adjustment_rate
                )

                if rng.random() < 0.35:
                    adjustment = -adjustment

                if adjustment != ZERO:
                    endorsement = create_transaction(
                        term_id,
                        "endorsement",
                        endorsement_date,
                        expiry,
                        adjustment,
                    )

                    originals.append(endorsement)

        if cancellation is not None:
            credit = cancellation_credit(
                originals, cancellation
            )

            if credit > ZERO:
                raise ValueError(
                    f"Invalid cancellation credit: {term_id}"
                )

            create_transaction(
                term_id,
                "cancellation",
                cancellation,
                expiry,
                credit,
            )

    return transactions


def export_preview(config, transactions, output):
    output.mkdir(parents=True, exist_ok=True)

    path = output / "premium_transactions.csv"

    write_csv(path, COLUMNS, transactions)

    manifest = {
        "stage": "premium_transactions_preview",
        "seed": config["seed"],
        "python_version": platform.python_version(),
        "configuration_sha256": file_hash(CONFIG_PATH),
        "valuation_date": config["valuation_date"],
        "generator_sha256": {
            name: file_hash(Path(__file__).with_name(name))
            for name in (
                "common.py",
                "lifecycle.py",
                "premiums.py",
            )
        },
        "files": {
            path.name: {
                "rows": len(transactions),
                "sha256": file_hash(path),
            }
        },
    }

    (output / "manifest.json").write_text(
        json.dumps(manifest, indent=2) + "\n",
        encoding="utf-8",
    )

    counts = Counter()
    amounts = {
        category: ZERO
        for category in (
            "issuance",
            "endorsement",
            "cancellation",
        )
    }

    for row in transactions:
        category = row["transaction_type"]

        counts[category] += 1
        amounts[category] += row["written_premium_amount"]

    print("\nPremium transactions:")

    for category in amounts:
        print(
            f"{category:16s}"
            f"{counts[category]:>10,}"
            f"  CAD {amounts[category]:>18,.2f}"
        )

    print(f"\nTotal records: {len(transactions):,}")
    print(
        f"Total written premium: "
        f"CAD {sum(amounts.values(), ZERO):,.2f}"
    )

    print(f"\nPreview exported to {output}")


def main():
    parser = argparse.ArgumentParser()

    parser.add_argument(
        "--output",
        type=Path,
        default=ROOT / "private" / "premium-preview",
    )

    args = parser.parse_args()

    config = load_config()
    lifecycle = generate_lifecycle(config)

    transactions = generate(
        config, lifecycle["policy_terms"]
    )

    export_preview(
        config, transactions, args.output
    )


if __name__ == "__main__":
    main()
