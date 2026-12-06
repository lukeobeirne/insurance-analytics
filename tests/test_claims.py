"""Independent claims lifecycle and financial ledger validation."""

import csv
import json
import random
import unittest
from collections import defaultdict
from copy import deepcopy
from datetime import date, timedelta
from decimal import Decimal

from src.generation.common import (
    ROOT,
    CONFIG_PATH,
    file_hash,
    load_config,
)

from src.generation.claims import (
    COLUMNS,
    calculate_indemnity,
    financial_schedule,
    generate,
    poisson_count,
    year_intervals,
)

from src.generation.lifecycle import (
    generate as generate_lifecycle,
)


def read_csv(path):
    with path.open(
        encoding="utf-8-sig", newline=""
    ) as handle:
        return list(csv.DictReader(handle))


def cents(value):
    result = Decimal(value) * 100

    if result != result.to_integral_value():
        raise ValueError("Fractional cent detected.")

    return int(result)


class ClaimsTests(unittest.TestCase):

    @classmethod
    def setUpClass(cls):
        cls.config = load_config()

        cls.cutoff = date.fromisoformat(
            cls.config["valuation_date"]
        )

        cls.directory = ROOT / "private" / "claims-preview"

        cls.data = {
            name: read_csv(
                cls.directory / f"{name}.csv"
            )
            for name in COLUMNS
        }

        cls.claims = {
            row["claim_id"]: row
            for row in cls.data["claims"]
        }

        cls.terms = {
            row["policy_term_id"]: row
            for row in read_csv(
                ROOT
                / "private"
                / "lifecycle-preview"
                / "policy_terms.csv"
            )
        }

        cls.groups = defaultdict(list)

        for row in cls.data["claim_transactions"]:
            cls.groups[row["claim_id"]].append(row)

    def test_database_column_alignment(self):
        dictionary = read_csv(
            ROOT / "docs" / "data-dictionary.csv"
        )

        for name, columns in COLUMNS.items():
            expected = tuple(
                row["column_name"]
                for row in sorted(
                    (
                        row for row in dictionary
                        if row["table_schema"] == "insurance"
                        and row["table_name"] == name
                    ),
                    key=lambda row: int(
                        row["ordinal_position"]
                    ),
                )
            )

            self.assertEqual(columns, expected, name)

            with (
                self.directory / f"{name}.csv"
            ).open(
                encoding="utf-8", newline=""
            ) as handle:
                self.assertEqual(
                    tuple(csv.DictReader(handle).fieldnames),
                    expected,
                )

    def test_unique_identifiers(self):
        for name, rows in self.data.items():
            key = COLUMNS[name][0]

            values = [int(row[key]) for row in rows]

            self.assertTrue(values)

            self.assertEqual(
                values,
                list(range(1, len(values) + 1)),
            )

    def test_referential_integrity(self):
        for claim in self.claims.values():
            self.assertIn(
                claim["policy_term_id"], self.terms
            )

        self.assertEqual(
            set(self.groups),
            set(self.claims),
        )

    def test_accident_dates_within_coverage(self):
        for claim in self.claims.values():
            term = self.terms[claim["policy_term_id"]]

            accident = date.fromisoformat(
                claim["accident_date"]
            )

            inception = date.fromisoformat(
                term["inception_date"]
            )

            termination = date.fromisoformat(
                term["cancellation_date"]
                or term["scheduled_expiry_date"]
            )

            self.assertLessEqual(inception, accident)
            self.assertLess(accident, termination)
            self.assertLessEqual(accident, self.cutoff)

    def test_claim_chronology(self):
        settings = self.config["claims"]

        for claim in self.claims.values():
            accident = date.fromisoformat(
                claim["accident_date"]
            )

            report = date.fromisoformat(
                claim["report_date"]
            )

            self.assertLessEqual(accident, report)
            self.assertLessEqual(report, self.cutoff)

            self.assertLessEqual(
                (report - accident).days,
                settings["maximum_reporting_delay_days"],
            )

            if claim["closure_date"]:
                closure = date.fromisoformat(
                    claim["closure_date"]
                )

                self.assertLessEqual(report, closure)
                self.assertLessEqual(closure, self.cutoff)

                self.assertLessEqual(
                    (closure - report).days,
                    settings["maximum_settlement_duration_days"],
                )

            self.assertIn(
                claim["cause_of_loss"],
                settings["cause_weights"],
            )

    def test_transaction_dates_and_categories(self):
        categories = {
            "indemnity_payment",
            "indemnity_reserve_change",
            "lae_payment",
            "lae_reserve_change",
        }

        for row in self.data["claim_transactions"]:
            claim = self.claims[row["claim_id"]]

            event = date.fromisoformat(
                row["transaction_date"]
            )

            report = date.fromisoformat(
                claim["report_date"]
            )

            self.assertLessEqual(report, event)
            self.assertLessEqual(event, self.cutoff)

            if claim["closure_date"]:
                self.assertLessEqual(
                    event,
                    date.fromisoformat(claim["closure_date"]),
                )

            category = row["transaction_type"]
            amount = cents(row["amount"])

            self.assertIn(category, categories)

            self.assertNotEqual(amount, 0)

            if category.endswith("_payment"):
                self.assertGreater(amount, 0)

    def test_independent_reserve_ledger(self):
        """Reconstruct all historical balances in integer cents."""

        totals = defaultdict(int)

        for identifier, claim in self.claims.items():
            rows = sorted(
                self.groups[identifier],
                key=lambda row: (
                    row["transaction_date"],
                    int(row["claim_transaction_id"]),
                ),
            )

            balances = {
                "indemnity": 0,
                "lae": 0,
            }

            paid = {
                "indemnity": 0,
                "lae": 0,
            }

            for row in rows:
                category = row["transaction_type"]
                amount = cents(row["amount"])

                prefix = category.split("_")[0]

                if category.endswith("_reserve_change"):
                    balances[prefix] += amount

                    self.assertGreaterEqual(
                        balances[prefix], 0, identifier
                    )

                else:
                    paid[prefix] += amount

                totals[category] += amount

            if claim["closure_date"]:
                self.assertEqual(
                    balances["indemnity"], 0, identifier
                )

                self.assertEqual(
                    balances["lae"], 0, identifier
                )

            term = self.terms[claim["policy_term_id"]]

            limit = cents(term["insured_value"])

            self.assertLessEqual(
                paid["indemnity"] + balances["indemnity"],
                limit,
            )

            self.assertGreater(
                paid["lae"] + balances["lae"], 0
            )

        paid = totals["indemnity_payment"]
        reserve = totals["indemnity_reserve_change"]

        lae_paid = totals["lae_payment"]
        lae_reserve = totals["lae_reserve_change"]

        self.assertGreaterEqual(reserve, 0)
        self.assertGreaterEqual(lae_reserve, 0)

        print("\nIndependent integer-cent reconciliation:")

        print(
            f"Reported incurred indemnity: "
            f"CAD {Decimal(paid + reserve) / 100:,.2f}"
        )

        print(
            f"Reported incurred LAE: "
            f"CAD {Decimal(lae_paid + lae_reserve) / 100:,.2f}"
        )

        print(
            f"Total reported incurred: "
            f"CAD {Decimal(sum(totals.values())) / 100:,.2f}"
        )

    def test_annual_reserve_reconciliation(self):
        """Reconcile annual incurred movements to reserve balances."""

        for prefix in ("indemnity", "lae"):
            reserve_type = f"{prefix}_reserve_change"
            payment_type = f"{prefix}_payment"

            rows = self.data["claim_transactions"]

            for year in (2023, 2024, 2025):
                start = f"{year}-01-01"
                end = f"{year + 1}-01-01"

                opening = sum(
                    cents(row["amount"])
                    for row in rows
                    if row["transaction_type"] == reserve_type
                    and row["transaction_date"] < start
                )

                closing = sum(
                    cents(row["amount"])
                    for row in rows
                    if row["transaction_type"] == reserve_type
                    and row["transaction_date"] < end
                )

                payments = sum(
                    cents(row["amount"])
                    for row in rows
                    if row["transaction_type"] == payment_type
                    and start <= row["transaction_date"] < end
                )

                incurred = sum(
                    cents(row["amount"])
                    for row in rows
                    if row["transaction_type"] in (
                        reserve_type, payment_type
                    )
                    and start <= row["transaction_date"] < end
                )

                self.assertGreaterEqual(opening, 0)
                self.assertGreaterEqual(closing, 0)

                self.assertEqual(
                    incurred,
                    payments + closing - opening,
                )

    def test_portfolio_variation(self):
        claims = list(self.claims.values())

        self.assertTrue(any(
            row["closure_date"] for row in claims
        ))

        self.assertTrue(any(
            not row["closure_date"] for row in claims
        ))

        self.assertEqual(
            {row["cause_of_loss"] for row in claims},
            set(self.config["claims"]["cause_weights"]),
        )

        self.assertTrue(any(
            row["transaction_type"].endswith("_reserve_change")
            and cents(row["amount"]) < 0
            for row in self.data["claim_transactions"]
        ))

        self.assertTrue(any(
            sum(
                cents(row["amount"])
                for row in rows
                if row["transaction_type"].startswith("indemnity_")
            ) == 0
            for rows in self.groups.values()
        ))

    def test_deductible_and_limit_fixtures(self):
        self.assertEqual(
            calculate_indemnity(
                Decimal("500"),
                Decimal("1000"),
                Decimal("100000"),
            ),
            Decimal("0.00"),
        )

        self.assertEqual(
            calculate_indemnity(
                Decimal("15000"),
                Decimal("1000"),
                Decimal("100000"),
            ),
            Decimal("14000.00"),
        )

        self.assertEqual(
            calculate_indemnity(
                Decimal("200000"),
                Decimal("1000"),
                Decimal("100000"),
            ),
            Decimal("100000.00"),
        )

    def test_financial_development_fixture(self):
        report = date(2023, 12, 15)
        partial = date(2024, 2, 1)
        settlement = date(2024, 6, 1)

        events = financial_schedule(
            prefix="indemnity",
            report=report,
            settlement=settlement,
            initial_reserve=Decimal("10000.00"),
            ultimate_amount=Decimal("12000.00"),
            partial_date=partial,
            partial_amount=Decimal("4000.00"),
        )

        expected = [
            (
                report,
                "indemnity_reserve_change",
                Decimal("10000.00"),
            ),
            (
                partial,
                "indemnity_payment",
                Decimal("4000.00"),
            ),
            (
                partial,
                "indemnity_reserve_change",
                Decimal("-2000.00"),
            ),
            (
                settlement,
                "indemnity_payment",
                Decimal("8000.00"),
            ),
            (
                settlement,
                "indemnity_reserve_change",
                Decimal("-8000.00"),
            ),
        ]

        self.assertEqual(events, expected)

        incurred_2023 = sum(
            amount for event_date, _, amount in events
            if event_date.year == 2023
        )

        incurred_2024 = sum(
            amount for event_date, _, amount in events
            if event_date.year == 2024
        )

        self.assertEqual(
            incurred_2023, Decimal("10000.00")
        )

        self.assertEqual(
            incurred_2024, Decimal("2000.00")
        )

        self.assertEqual(
            incurred_2023 + incurred_2024,
            Decimal("12000.00"),
        )

    def test_zero_indemnity_schedule(self):
        events = financial_schedule(
            "indemnity",
            date(2024, 1, 1),
            date(2024, 2, 1),
            Decimal("0.00"),
            Decimal("0.00"),
        )

        self.assertEqual(events, [])

    def test_calendar_year_intervals(self):
        intervals = list(year_intervals(
            date(2023, 12, 31),
            date(2024, 3, 1),
        ))

        self.assertEqual(
            intervals,
            [
                (
                    date(2023, 12, 31),
                    date(2024, 1, 1),
                ),
                (
                    date(2024, 1, 1),
                    date(2024, 3, 1),
                ),
            ],
        )

        self.assertEqual(
            [(end - start).days for start, end in intervals],
            [1, 60],
        )

    def test_poisson_sampling(self):
        rng = random.Random(12345)

        self.assertEqual(poisson_count(rng, 0), 0)

        with self.assertRaises(ValueError):
            poisson_count(rng, -0.1)

        observations = [
            poisson_count(rng, 0.20)
            for _ in range(20000)
        ]

        sample_mean = sum(observations) / len(observations)

        self.assertLess(abs(sample_mean - 0.20), 0.02)
        self.assertIn(0, observations)
        self.assertTrue(any(x >= 2 for x in observations))

    def test_deterministic_generation(self):
        config = deepcopy(self.config)

        config["submission_counts"] = {
            year: 500
            for year in config["submission_counts"]
        }

        lifecycle = generate_lifecycle(config)

        first = generate(config, lifecycle)
        second = generate(config, lifecycle)

        self.assertTrue(first["claims"])
        self.assertEqual(first, second)

    def test_manifest(self):
        manifest = json.loads(
            (self.directory / "manifest.json").read_text(
                encoding="utf-8"
            )
        )

        self.assertEqual(
            manifest["configuration_sha256"],
            file_hash(CONFIG_PATH),
        )

        self.assertEqual(
            manifest["valuation_date"],
            self.config["valuation_date"],
        )

        self.assertEqual(
            set(manifest["files"]),
            {f"{name}.csv" for name in COLUMNS},
        )

        for filename, metadata in manifest["files"].items():
            name = filename.removesuffix(".csv")

            self.assertEqual(
                metadata["rows"], len(self.data[name])
            )

            self.assertEqual(
                metadata["sha256"],
                file_hash(self.directory / filename),
            )


if __name__ == "__main__":
    unittest.main()
