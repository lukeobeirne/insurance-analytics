"""Independently reconstruct comparable acquisition and new business cohorts."""

import calendar
import csv
from collections import defaultdict
from datetime import date, timedelta
from decimal import Decimal, ROUND_HALF_UP

from src.generation.common import ROOT, load_config


RAW = ROOT / "data" / "raw"
OUTPUT = ROOT / "private" / "ia-003"

YEARS = (2023, 2024, 2025)


def read(name):
    with (RAW / f"{name}.csv").open(
        encoding="utf-8-sig", newline=""
    ) as handle:
        yield from csv.DictReader(handle)


def export(name, columns, records):
    with (OUTPUT / name).open(
        "w", encoding="utf-8", newline=""
    ) as handle:
        writer = csv.writer(handle, lineterminator="\n")
        writer.writerow(columns)
        writer.writerows(records)


def parse(value):
    return date.fromisoformat(value)


def cents(value):
    return int(Decimal(value) * 100)


def currency(value):
    return format(Decimal(value) / 100, ".2f")


def prorated_cents(amount, start, end, boundary):
    duration = (end - start).days
    elapsed = max(0, min(duration, (boundary - start).days))

    rounded = (
        2 * abs(amount) * elapsed + duration
    ) // (2 * duration)

    return rounded if amount >= 0 else -rounded


def acquisition_reference(cutoff):
    totals = defaultdict(lambda: [0] * 6)

    for row in read("submissions"):
        submitted = parse(row["submission_date"])

        if submitted.year not in YEARS or submitted.month > 9:
            continue

        observation = submitted + timedelta(days=90)

        if observation > cutoff:
            raise ValueError("Incomplete submission observation.")

        quoted = bool(
            row["quote_date"]
            and parse(row["quote_date"]) <= observation
        )

        resolved = bool(
            row["decision_date"]
            and parse(row["decision_date"]) <= observation
        )

        bound = bool(
            resolved
            and row["bind_date"]
            and parse(row["bind_date"]) <= observation
        )

        values = (
            1,
            int(quoted),
            int(resolved),
            int(not resolved),
            int(quoted and resolved),
            int(bound),
        )

        for index, value in enumerate(values):
            totals[submitted.year][index] += value

    export(
        "acquisition_reference.csv",
        (
            "year", "submissions", "quoted",
            "resolved", "pending", "resolved_quoted", "bound",
        ),
        (
            (year, *totals[year])
            for year in sorted(totals)
        ),
    )

    print("PASS: Independent acquisition cohorts generated.")


def coverage_reference(cutoff):
    terms = {}

    for row in read("policy_terms"):
        inception = parse(row["inception_date"])

        if (
            row["business_type"] != "new"
            or inception.year not in YEARS
            or inception.month > 3
        ):
            continue

        scheduled_end = inception + timedelta(days=180)

        if scheduled_end + timedelta(days=89) > cutoff:
            raise ValueError("Incomplete claims observation.")

        end = min(
            scheduled_end,
            parse(row["scheduled_expiry_date"]),
            parse(row["cancellation_date"])
            if row["cancellation_date"]
            else scheduled_end,
        )

        days = (end - inception).days

        exposure = (
            Decimal(days)
            / Decimal(
                366 if calendar.isleap(inception.year) else 365
            )
        ).quantize(
            Decimal("0.000000000001"),
            rounding=ROUND_HALF_UP,
        )

        terms[row["policy_term_id"]] = {
            "start": inception,
            "end": end,
            "active_days": days,
            "earned_exposure": exposure,
            "earned_cents": 0,
            "claim_count": 0,
            "indemnity_cents": 0,
            "lae_cents": 0,
        }

    for row in read("premium_transactions"):
        term = terms.get(row["policy_term_id"])

        if term is None:
            continue

        if row["transaction_type"] == "cancellation":
            continue

        amount = cents(row["written_premium_amount"])

        start = parse(row["effective_from"])
        end = parse(row["effective_to"])

        term["earned_cents"] += (
            prorated_cents(amount, start, end, term["end"])
            - prorated_cents(amount, start, end, term["start"])
        )

    claims = {}

    for row in read("claims"):
        term = terms.get(row["policy_term_id"])

        if term is None:
            continue

        accident = parse(row["accident_date"])

        if not term["start"] <= accident < term["end"]:
            continue

        observation = accident + timedelta(days=90)

        if observation > cutoff:
            raise ValueError("Incomplete claim development.")

        if parse(row["report_date"]) > observation:
            continue

        claims[row["claim_id"]] = (
            row["policy_term_id"], observation
        )

        term["claim_count"] += 1

    for row in read("claim_transactions"):
        claim = claims.get(row["claim_id"])

        if claim is None:
            continue

        identifier, observation = claim

        if parse(row["transaction_date"]) > observation:
            continue

        category = (
            "indemnity_cents"
            if row["transaction_type"].startswith("indemnity_")
            else "lae_cents"
        )

        terms[identifier][category] += cents(row["amount"])

    columns = (
        "policy_term_id",
        "active_days",
        "earned_exposure",
        "earned_premium",
        "claim_count",
        "incurred_indemnity",
        "incurred_lae",
    )

    export(
        "coverage_reference.csv",
        columns,
        (
            (
                identifier,
                term["active_days"],
                term["earned_exposure"],
                currency(term["earned_cents"]),
                term["claim_count"],
                currency(term["indemnity_cents"]),
                currency(term["lae_cents"]),
            )
            for identifier, term in terms.items()
        ),
    )

    print(f"Comparable new business terms: {len(terms):,}")
    print(f"Comparable reported claims: {len(claims):,}")

    print(
        "Comparable earned premium: CAD "
        f"{sum(t['earned_cents'] for t in terms.values()) / 100:,.2f}"
    )

    print("PASS: Independent coverage and claims reference generated.")


def main():
    OUTPUT.mkdir(parents=True, exist_ok=True)

    cutoff = parse(load_config()["valuation_date"])

    acquisition_reference(cutoff)
    coverage_reference(cutoff)


if __name__ == "__main__":
    main()
