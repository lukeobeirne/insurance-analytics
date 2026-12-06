"""Generate exposure-based claims and historical financial movements."""

import argparse
import calendar
import json
import math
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
    scenario_multiplier,
    write_csv,
)

from .lifecycle import generate as generate_lifecycle


ZERO = Decimal("0.00")

COLUMNS = {
    "claims": (
        "claim_id",
        "policy_term_id",
        "accident_date",
        "report_date",
        "closure_date",
        "cause_of_loss",
    ),
    "claim_transactions": (
        "claim_transaction_id",
        "claim_id",
        "transaction_date",
        "transaction_type",
        "amount",
    ),
}


def year_intervals(start, end):
    """Split a half-open coverage interval by calendar year."""

    while start < end:
        boundary = min(
            end, date(start.year + 1, 1, 1)
        )

        yield start, boundary

        start = boundary


def poisson_count(rng, expected_count):
    """Sample a Poisson count for a small occurrence rate."""

    if expected_count < 0:
        raise ValueError("Negative expected claim count.")

    if expected_count == 0:
        return 0

    threshold = math.exp(-expected_count)
    product = 1.0
    count = 0

    while product > threshold:
        count += 1
        product *= rng.random()

    return count - 1


def calculate_indemnity(gross_loss, deductible, insured_value):
    """Apply the simplified deductible and policy limit."""

    return money(
        min(
            max(ZERO, gross_loss - deductible),
            insured_value,
        )
    )


def financial_schedule(
    prefix,
    report,
    settlement,
    initial_reserve,
    ultimate_amount,
    partial_date=None,
    partial_amount=ZERO,
):
    """Create payments and signed outstanding reserve changes."""

    if prefix not in ("indemnity", "lae"):
        raise ValueError("Invalid financial category.")

    if (
        initial_reserve < ZERO
        or ultimate_amount < ZERO
        or settlement < report
    ):
        raise ValueError("Invalid financial schedule.")

    events = []
    reserve = ZERO
    paid = ZERO

    def change_reserve(event_date, target):
        nonlocal reserve

        movement = money(target - reserve)

        if movement != ZERO:
            events.append((
                event_date,
                f"{prefix}_reserve_change",
                movement,
            ))

        reserve = target

    def payment(event_date, amount):
        nonlocal paid

        if amount > ZERO:
            events.append((
                event_date,
                f"{prefix}_payment",
                amount,
            ))

        paid += amount

    change_reserve(report, initial_reserve)

    if partial_date is not None:
        if not report < partial_date < settlement:
            raise ValueError("Invalid partial payment date.")

        if not ZERO <= partial_amount <= ultimate_amount:
            raise ValueError("Invalid partial payment amount.")

        payment(partial_date, partial_amount)

        change_reserve(
            partial_date,
            ultimate_amount - paid,
        )

    payment(settlement, ultimate_amount - paid)
    change_reserve(settlement, ZERO)

    return events


def generate(config, lifecycle):
    rng = random.Random(f'{config["seed"]}:claims')

    cutoff = date.fromisoformat(config["valuation_date"])
    cutoff_end = cutoff + timedelta(days=1)

    settings = config["claims"]

    products = {
        row["product_id"]: row["product_code"]
        for row in lifecycle["products"]
    }

    regions = {
        row["region_id"]: row["province_code"]
        for row in lifecycle["regions"]
    }

    policies = {
        row["policy_id"]: row
        for row in lifecycle["policies"]
    }

    causes = list(settings["cause_weights"])
    cause_weights = list(
        settings["cause_weights"].values()
    )

    sigma = settings["severity_lognormal_sigma"]

    claims = []
    transactions = []

    def generate_claim(term, product, province, accident):
        product_config = config["products"][product]

        risk = config["risk_segments"][
            term["risk_segment"]
        ]

        reporting_delay = int(round(
            rng.triangular(
                0,
                settings["maximum_reporting_delay_days"],
                0,
            )
        ))

        report = accident + timedelta(
            days=reporting_delay
        )

        if report > cutoff:
            return

        cause = rng.choices(
            causes,
            weights=cause_weights,
            k=1,
        )[0]

        mean_severity = (
            product_config["mean_gross_claim_severity"]
            * config["annual_claim_severity_index"][
                str(accident.year)
            ]
            * risk["severity_multiplier"]
            * scenario_multiplier(
                config,
                "claim_severity_multiplier",
                product,
                province,
                accident.year,
                cause,
            )
        )

        # Convert the arithmetic mean to lognormal mu.

        mu = math.log(mean_severity) - sigma**2 / 2

        gross = rng.lognormvariate(mu, sigma)

        if rng.random() < settings["large_loss_probability"]:
            gross *= settings["large_loss_multiplier"]

        indemnity = calculate_indemnity(
            money(gross),
            term["deductible"],
            term["insured_value"],
        )

        if rng.random() < settings["zero_indemnity_probability"]:
            indemnity = ZERO

        # Include handling costs even for zero-indemnity claims.

        lae = money(
            max(
                Decimal("150.00"),
                indemnity * Decimal(
                    str(settings["lae_rate"])
                ),
            )
        )

        duration = max(
            1,
            int(round(rng.triangular(
                1,
                settings["maximum_settlement_duration_days"],
                30,
            ))),
        )

        settlement = report + timedelta(days=duration)

        claim_id = len(claims) + 1

        claims.append({
            "claim_id": claim_id,
            "policy_term_id": term["policy_term_id"],
            "accident_date": accident,
            "report_date": report,
            "closure_date": (
                settlement if settlement <= cutoff else None
            ),
            "cause_of_loss": cause,
        })

        partial_date = None
        partial_fraction = ZERO

        if duration >= 30 and rng.random() < 0.45:
            partial_date = report + timedelta(
                days=rng.randint(1, duration - 1)
            )

            partial_fraction = Decimal(
                str(rng.uniform(0.20, 0.60))
            )

        events = []

        for prefix, ultimate in (
            ("indemnity", indemnity),
            ("lae", lae),
        ):
            variation = settings[
                "initial_reserve_variation"
            ]

            factor = Decimal(str(
                rng.uniform(1 - variation, 1 + variation)
            ))

            initial = money(ultimate * factor)

            if prefix == "indemnity":
                initial = min(
                    initial, term["insured_value"]
                )

            partial_amount = money(
                ultimate * partial_fraction
            )

            events.extend(financial_schedule(
                prefix=prefix,
                report=report,
                settlement=settlement,
                initial_reserve=initial,
                ultimate_amount=ultimate,
                partial_date=partial_date,
                partial_amount=partial_amount,
            ))

        # Stable chronological ordering preserves same-day
        # movement order within each financial category.

        events.sort(key=lambda event: event[0])

        for event_date, transaction_type, amount in events:
            if event_date > cutoff:
                continue

            transactions.append({
                "claim_transaction_id": len(transactions) + 1,
                "claim_id": claim_id,
                "transaction_date": event_date,
                "transaction_type": transaction_type,
                "amount": amount,
            })

    for term in lifecycle["policy_terms"]:
        policy = policies[term["policy_id"]]

        product = products[policy["product_id"]]
        province = regions[term["region_id"]]

        product_config = config["products"][product]

        risk = config["risk_segments"][
            term["risk_segment"]
        ]

        active_start = term["inception_date"]

        active_end = min(
            term["cancellation_date"]
            or term["scheduled_expiry_date"],
            cutoff_end,
        )

        accident_dates = []

        for start, end in year_intervals(
            active_start, active_end
        ):
            active_days = (end - start).days

            year_days = (
                366 if calendar.isleap(start.year) else 365
            )

            exposure = active_days / year_days

            expected_count = (
                exposure
                * product_config["annual_claim_frequency"]
                * config["regions"][province][
                    "frequency_multiplier"
                ]
                * risk["frequency_multiplier"]
                * scenario_multiplier(
                    config,
                    "claim_frequency_multiplier",
                    product,
                    province,
                    start.year,
                )
            )

            count = poisson_count(
                rng, expected_count
            )

            accident_dates.extend(
                start + timedelta(
                    days=rng.randrange(active_days)
                )
                for _ in range(count)
            )

        for accident in sorted(accident_dates):
            generate_claim(
                term, product, province, accident
            )

    return {
        "claims": claims,
        "claim_transactions": transactions,
    }


def export_preview(config, data, output):
    output.mkdir(parents=True, exist_ok=True)

    manifest = {
        "stage": "claims_preview",
        "seed": config["seed"],
        "python_version": platform.python_version(),
        "configuration_sha256": file_hash(CONFIG_PATH),
        "valuation_date": config["valuation_date"],
        "generator_sha256": {
            name: file_hash(Path(__file__).with_name(name))
            for name in (
                "common.py",
                "lifecycle.py",
                "claims.py",
            )
        },
        "files": {},
    }

    for name, columns in COLUMNS.items():
        path = output / f"{name}.csv"

        write_csv(path, columns, data[name])

        manifest["files"][path.name] = {
            "rows": len(data[name]),
            "sha256": file_hash(path),
        }

        print(f"{name:24s} {len(data[name]):>10,}")

    (output / "manifest.json").write_text(
        json.dumps(manifest, indent=2) + "\n",
        encoding="utf-8",
    )

    statuses = Counter(
        "closed" if row["closure_date"] else "open"
        for row in data["claims"]
    )

    print("\nClaim status:")

    for status, count in sorted(statuses.items()):
        print(f"{status:24s} {count:>10,}")

    print("\nReported claims by accident year:")

    years = Counter(
        row["accident_date"].year
        for row in data["claims"]
    )

    for year, count in sorted(years.items()):
        print(f"{year:24d} {count:>10,}")

    totals = {
        category: ZERO
        for category in (
            "indemnity_payment",
            "indemnity_reserve_change",
            "lae_payment",
            "lae_reserve_change",
        )
    }

    for row in data["claim_transactions"]:
        totals[row["transaction_type"]] += row["amount"]

    paid = totals["indemnity_payment"]
    reserves = totals["indemnity_reserve_change"]

    lae_paid = totals["lae_payment"]
    lae_reserves = totals["lae_reserve_change"]

    print("\nFinancial balances at valuation:")

    print(f"Paid indemnity:       CAD {paid:>18,.2f}")
    print(f"Indemnity reserves:   CAD {reserves:>18,.2f}")
    print(f"Incurred indemnity:   CAD {paid + reserves:>18,.2f}")
    print(f"Paid LAE:             CAD {lae_paid:>18,.2f}")
    print(f"LAE reserves:         CAD {lae_reserves:>18,.2f}")
    print(f"Incurred LAE:         CAD {lae_paid + lae_reserves:>18,.2f}")

    print(
        f"Total reported incurred: "
        f"CAD {sum(totals.values(), ZERO):,.2f}"
    )

    print(f"\nPreview exported to {output}")


def main():
    parser = argparse.ArgumentParser()

    parser.add_argument(
        "--output",
        type=Path,
        default=ROOT / "private" / "claims-preview",
    )

    args = parser.parse_args()

    config = load_config()
    lifecycle = generate_lifecycle(config)

    data = generate(config, lifecycle)

    export_preview(config, data, args.output)


if __name__ == "__main__":
    main()
