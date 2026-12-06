"""Independently calculate monthly earnings using integer arithmetic."""

import calendar
import csv
import json
from collections import defaultdict
from datetime import date, timedelta
from decimal import Decimal

from src.generation.common import ROOT, CONFIG_PATH, file_hash


RAW = ROOT / "data" / "raw"
OUTPUT = ROOT / "private" / "earnings-validation"
EXPOSURE_SCALE = 10**12


def read_csv(path):
    with path.open(encoding="utf-8", newline="") as handle:
        return list(csv.DictReader(handle))


def cents(value):
    amount = Decimal(value) * 100

    if amount != amount.to_integral_value():
        raise ValueError("Fractional cent detected.")

    return int(amount)


def round_div(numerator, denominator):
    """Integer division rounded to nearest, ties away from zero."""

    if denominator <= 0:
        raise ValueError("Invalid denominator.")

    magnitude = (
        2 * abs(numerator) + denominator
    ) // (2 * denominator)

    return magnitude if numerator >= 0 else -magnitude


def cumulative(amount, start, end, boundary):
    duration = (end - start).days

    elapsed = max(
        0, min(duration, (boundary - start).days)
    )

    return round_div(amount * elapsed, duration)


def next_month(value):
    return (
        value.replace(
            day=calendar.monthrange(
                value.year, value.month
            )[1]
        )
        + timedelta(days=1)
    )


def money_text(value):
    return format(Decimal(value) / 100, ".2f")


def verify_inputs():
    manifest = json.loads(
        (RAW / "manifest.json").read_text(
            encoding="utf-8"
        )
    )

    if (
        manifest["configuration_sha256"]
        != file_hash(CONFIG_PATH)
    ):
        raise ValueError("Configuration hash mismatch.")

    for filename in (
        "policy_terms.csv",
        "premium_transactions.csv",
    ):
        if (
            file_hash(RAW / filename)
            != manifest["files"][filename]["sha256"]
        ):
            raise ValueError(f"Source hash mismatch: {filename}")

    return manifest


def verify_rounding():
    fixtures = [
        (10001, 2, 5001),
        (-10001, 2, -5001),
        (10000, 3, 3333),
        (-10000, 3, -3333),
        (0, 365, 0),
    ]

    for numerator, denominator, expected in fixtures:
        if round_div(numerator, denominator) != expected:
            raise AssertionError("Rounding fixture failed.")

    if (
        date(2024, 3, 1) - date(2024, 2, 1)
    ).days != 29:
        raise AssertionError("Leap-year fixture failed.")

    print("PASS: Independent rounding and calendar fixtures.")


def main():
    verify_rounding()

    manifest = verify_inputs()

    history = date.fromisoformat(
        manifest["history_start"]
    )

    cutoff = date.fromisoformat(
        manifest["valuation_date"]
    )

    boundary = cutoff + timedelta(days=1)

    terms = read_csv(RAW / "policy_terms.csv")

    originals = defaultdict(list)
    written = defaultdict(int)

    for row in read_csv(RAW / "premium_transactions.csv"):
        booking = date.fromisoformat(row["booking_date"])

        if not history <= booking <= cutoff:
            raise ValueError("Invalid premium booking date.")

        amount = cents(row["written_premium_amount"])

        written[booking.replace(day=1)] += amount

        if row["transaction_type"] != "cancellation":
            originals[row["policy_term_id"]].append((
                amount,
                date.fromisoformat(row["effective_from"]),
                date.fromisoformat(row["effective_to"]),
            ))

    OUTPUT.mkdir(parents=True, exist_ok=True)

    earned = defaultdict(int)

    record_count = 0
    exposure_total = 0
    active_days_total = 0

    with (OUTPUT / "monthly_earnings.csv").open(
        "w", encoding="utf-8", newline=""
    ) as handle:
        writer = csv.writer(handle, lineterminator="\n")

        writer.writerow([
            "policy_term_id",
            "month_start",
            "active_days",
            "earned_exposure",
            "earned_premium",
        ])

        for term in terms:
            identifier = term["policy_term_id"]

            start = max(
                history,
                date.fromisoformat(term["inception_date"]),
            )

            end = min(
                boundary,
                date.fromisoformat(
                    term["cancellation_date"]
                    or term["scheduled_expiry_date"]
                ),
            )

            if not originals[identifier]:
                raise ValueError(
                    f"Missing original premium: {identifier}"
                )

            position = start

            while position < end:
                month = position.replace(day=1)

                stop = min(
                    end, next_month(position)
                )

                days = (stop - position).days

                year_days = (
                    366 if calendar.isleap(position.year)
                    else 365
                )

                exposure = round_div(
                    days * EXPOSURE_SCALE,
                    year_days,
                )

                premium = sum(
                    cumulative(amount, first, last, stop)
                    - cumulative(amount, first, last, position)
                    for amount, first, last
                    in originals[identifier]
                )

                writer.writerow([
                    identifier,
                    month.isoformat(),
                    days,
                    format(
                        Decimal(exposure) / EXPOSURE_SCALE,
                        ".12f",
                    ),
                    money_text(premium),
                ])

                earned[month] += premium

                record_count += 1
                active_days_total += days
                exposure_total += exposure

                position = stop

    with (OUTPUT / "monthly_balances.csv").open(
        "w", encoding="utf-8", newline=""
    ) as handle:
        writer = csv.writer(handle, lineterminator="\n")

        writer.writerow([
            "month_start",
            "written_premium",
            "earned_premium",
            "opening_unearned_premium",
            "closing_unearned_premium",
        ])

        month = history.replace(day=1)
        opening = 0

        while month < boundary:
            closing = (
                opening + written[month] - earned[month]
            )

            if closing < 0:
                raise ValueError("Negative unearned premium.")

            writer.writerow([
                month.isoformat(),
                money_text(written[month]),
                money_text(earned[month]),
                money_text(opening),
                money_text(closing),
            ])

            opening = closing
            month = next_month(month)

    print(f"Reference monthly records: {record_count:,}")
    print(f"Active coverage days: {active_days_total:,}")

    print(
        "Earned exposure: "
        f"{Decimal(exposure_total) / EXPOSURE_SCALE:,.6f}"
    )

    print(
        "Written premium: CAD "
        f"{Decimal(sum(written.values())) / 100:,.2f}"
    )

    print(
        "Earned premium: CAD "
        f"{Decimal(sum(earned.values())) / 100:,.2f}"
    )

    print(
        "Closing unearned premium: CAD "
        f"{Decimal(opening) / 100:,.2f}"
    )

    print(f"Reference files exported to {OUTPUT}")


if __name__ == "__main__":
    main()
