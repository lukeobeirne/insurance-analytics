"""Independent validation of generated premium transactions."""

import csv
import json
import unittest
from collections import defaultdict
from datetime import date
from decimal import Decimal

from src.generation.common import (
    ROOT,
    CONFIG_PATH,
    file_hash,
    load_config,
)

from src.generation.premiums import (
    COLUMNS,
    cancellation_credit,
    cumulative_earned,
    generate,
    interval_earned,
)


def read_csv(path):
    with path.open(
        encoding="utf-8-sig", newline=""
    ) as handle:
        return list(csv.DictReader(handle))


def cents(value):
    """Convert an exact monetary value to integer cents."""

    result = Decimal(value) * 100

    if result != result.to_integral_value():
        raise ValueError("Fractional cent detected.")

    return int(result)


def independent_earned_cents(
    amount, start, end, boundary
):
    """Integer arithmetic implementation of half-up rounding."""

    duration = (end - start).days

    if duration <= 0:
        raise ValueError("Invalid effective period.")

    days = max(
        0,
        min(duration, (boundary - start).days),
    )

    numerator = abs(amount) * days

    rounded = (
        2 * numerator + duration
    ) // (2 * duration)

    return rounded if amount >= 0 else -rounded


def reference_earned(row, boundary):
    return independent_earned_cents(
        cents(row["written_premium_amount"]),
        date.fromisoformat(row["effective_from"]),
        date.fromisoformat(row["effective_to"]),
        boundary,
    )


class PremiumTests(unittest.TestCase):

    @classmethod
    def setUpClass(cls):
        cls.config = load_config()

        cls.cutoff = date.fromisoformat(
            cls.config["valuation_date"]
        )

        cls.directory = ROOT / "private" / "premium-preview"

        cls.path = cls.directory / "premium_transactions.csv"

        cls.rows = read_csv(cls.path)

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

        for row in cls.rows:
            cls.groups[row["policy_term_id"]].append(row)

    def test_database_column_alignment(self):
        dictionary = read_csv(
            ROOT / "docs" / "data-dictionary.csv"
        )

        expected = tuple(
            row["column_name"]
            for row in sorted(
                (
                    row for row in dictionary
                    if row["table_schema"] == "insurance"
                    and row["table_name"] == "premium_transactions"
                ),
                key=lambda row: int(row["ordinal_position"]),
            )
        )

        self.assertEqual(COLUMNS, expected)

        with self.path.open(
            encoding="utf-8", newline=""
        ) as handle:
            self.assertEqual(
                tuple(csv.DictReader(handle).fieldnames),
                expected,
            )

    def test_identifiers(self):
        ids = [
            int(row["premium_transaction_id"])
            for row in self.rows
        ]

        self.assertEqual(
            ids, list(range(1, len(ids) + 1))
        )

    def test_referential_integrity(self):
        self.assertEqual(
            set(self.groups), set(self.terms)
        )

    def test_transaction_dates(self):
        for row in self.rows:
            term = self.terms[row["policy_term_id"]]

            start = date.fromisoformat(
                row["effective_from"]
            )

            end = date.fromisoformat(
                row["effective_to"]
            )

            booked = date.fromisoformat(
                row["booking_date"]
            )

            inception = date.fromisoformat(
                term["inception_date"]
            )

            expiry = date.fromisoformat(
                term["scheduled_expiry_date"]
            )

            self.assertEqual(booked, start)
            self.assertLessEqual(booked, self.cutoff)
            self.assertLessEqual(inception, start)
            self.assertLess(start, end)
            self.assertEqual(end, expiry)

    def test_transaction_categories_and_amounts(self):
        for row in self.rows:
            category = row["transaction_type"]
            amount = cents(row["written_premium_amount"])

            self.assertIn(category, (
                "issuance",
                "endorsement",
                "cancellation",
            ))

            if category == "issuance":
                self.assertGreater(amount, 0)

            elif category == "endorsement":
                self.assertNotEqual(amount, 0)

            else:
                self.assertLessEqual(amount, 0)

    def test_issuance_reconciliation(self):
        for identifier, rows in self.groups.items():
            term = self.terms[identifier]

            issuances = [
                row for row in rows
                if row["transaction_type"] == "issuance"
            ]

            self.assertEqual(len(issuances), 1)

            issuance = issuances[0]

            self.assertEqual(
                issuance["effective_from"],
                term["inception_date"],
            )

            self.assertEqual(
                cents(issuance["written_premium_amount"]),
                cents(term["initial_term_premium"]),
            )

    def test_endorsement_consistency(self):
        for identifier, rows in self.groups.items():
            term = self.terms[identifier]

            endorsements = [
                row for row in rows
                if row["transaction_type"] == "endorsement"
            ]

            self.assertLessEqual(len(endorsements), 1)

            for row in endorsements:
                active_end = (
                    term["cancellation_date"]
                    or term["scheduled_expiry_date"]
                )

                self.assertLess(
                    term["inception_date"],
                    row["effective_from"],
                )

                self.assertLess(
                    row["effective_from"], active_end
                )

    def test_cancellation_reconciliation(self):
        for identifier, rows in self.groups.items():
            term = self.terms[identifier]

            cancellations = [
                row for row in rows
                if row["transaction_type"] == "cancellation"
            ]

            originals = [
                row for row in rows
                if row["transaction_type"] != "cancellation"
            ]

            if not term["cancellation_date"]:
                self.assertFalse(cancellations)
                continue

            self.assertEqual(len(cancellations), 1)

            cancellation = cancellations[0]

            self.assertEqual(
                cancellation["effective_from"],
                term["cancellation_date"],
            )

            boundary = date.fromisoformat(
                term["cancellation_date"]
            )

            original_written = sum(
                cents(row["written_premium_amount"])
                for row in originals
            )

            independently_earned = sum(
                reference_earned(row, boundary)
                for row in originals
            )

            expected_credit = (
                independently_earned - original_written
            )

            self.assertEqual(
                cents(cancellation["written_premium_amount"]),
                expected_credit,
                identifier,
            )

            net_written = sum(
                cents(row["written_premium_amount"])
                for row in rows
            )

            self.assertEqual(
                net_written,
                independently_earned,
                identifier,
            )

    def test_unearned_premium_at_valuation(self):
        boundary = date.fromordinal(
            self.cutoff.toordinal() + 1
        )

        total_written = 0
        total_earned = 0

        for identifier, rows in self.groups.items():
            term = self.terms[identifier]

            termination = date.fromisoformat(
                term["cancellation_date"]
                or term["scheduled_expiry_date"]
            )

            earning_boundary = min(
                boundary, termination
            )

            written = sum(
                cents(row["written_premium_amount"])
                for row in rows
            )

            earned = sum(
                reference_earned(row, earning_boundary)
                for row in rows
                if row["transaction_type"] != "cancellation"
            )

            unearned = written - earned

            self.assertGreaterEqual(
                unearned, 0, identifier
            )

            if termination <= boundary:
                self.assertEqual(
                    unearned, 0, identifier
                )

            total_written += written
            total_earned += earned

        print(
            f"\nWritten premium: "
            f"CAD {Decimal(total_written) / 100:,.2f}"
        )

        print(
            f"Earned premium: "
            f"CAD {Decimal(total_earned) / 100:,.2f}"
        )

        print(
            f"Unearned premium: "
            f"CAD {Decimal(total_written - total_earned) / 100:,.2f}"
        )

    def test_portfolio_variation(self):
        endorsements = [
            cents(row["written_premium_amount"])
            for row in self.rows
            if row["transaction_type"] == "endorsement"
        ]

        self.assertTrue(any(x > 0 for x in endorsements))
        self.assertTrue(any(x < 0 for x in endorsements))

        self.assertTrue(any(
            row["transaction_type"] == "cancellation"
            for row in self.rows
        ))

    def test_rounding_fixture(self):
        transaction = {
            "transaction_type": "issuance",
            "effective_from": date(2024, 2, 27),
            "effective_to": date(2024, 3, 2),
            "written_premium_amount": Decimal("100.01"),
        }

        boundary = date(2024, 2, 29)

        self.assertEqual(
            cumulative_earned(transaction, boundary),
            Decimal("50.01"),
        )

        first = interval_earned(
            transaction,
            date(2024, 2, 27),
            boundary,
        )

        second = interval_earned(
            transaction,
            boundary,
            date(2024, 3, 2),
        )

        self.assertEqual(first, Decimal("50.01"))
        self.assertEqual(second, Decimal("50.00"))

        self.assertEqual(
            first + second, Decimal("100.01")
        )

    def test_negative_rounding_fixture(self):
        transaction = {
            "transaction_type": "endorsement",
            "effective_from": date(2024, 1, 1),
            "effective_to": date(2024, 1, 3),
            "written_premium_amount": Decimal("-1.01"),
        }

        self.assertEqual(
            cumulative_earned(
                transaction, date(2024, 1, 2)
            ),
            Decimal("-0.51"),
        )

    def test_cancellation_fixture(self):
        originals = [
            {
                "transaction_type": "issuance",
                "effective_from": date(2024, 2, 27),
                "effective_to": date(2024, 3, 2),
                "written_premium_amount": Decimal("100.01"),
            },
            {
                "transaction_type": "endorsement",
                "effective_from": date(2024, 2, 28),
                "effective_to": date(2024, 3, 2),
                "written_premium_amount": Decimal("-10.01"),
            },
        ]

        cancellation = date(2024, 2, 29)

        credit = cancellation_credit(
            originals, cancellation
        )

        self.assertEqual(
            credit, Decimal("-43.33")
        )

        net_written = sum(
            row["written_premium_amount"]
            for row in originals
        ) + credit

        self.assertEqual(
            net_written, Decimal("46.67")
        )

    def test_deterministic_generation(self):
        terms = []

        for row in list(self.terms.values())[:500]:
            terms.append({
                "policy_term_id": int(row["policy_term_id"]),
                "inception_date": date.fromisoformat(
                    row["inception_date"]
                ),
                "scheduled_expiry_date": date.fromisoformat(
                    row["scheduled_expiry_date"]
                ),
                "cancellation_date": (
                    date.fromisoformat(row["cancellation_date"])
                    if row["cancellation_date"]
                    else None
                ),
                "initial_term_premium": Decimal(
                    row["initial_term_premium"]
                ),
            })

        self.assertEqual(
            generate(self.config, terms),
            generate(self.config, terms),
        )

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

        metadata = manifest["files"][self.path.name]

        self.assertEqual(
            metadata["rows"], len(self.rows)
        )

        self.assertEqual(
            metadata["sha256"], file_hash(self.path)
        )

    def test_cancellation_credit_not_independently_earned(self):
        with self.assertRaises(ValueError):
            cumulative_earned(
                {"transaction_type": "cancellation"},
                date(2025, 1, 1),
            )


if __name__ == "__main__":
    unittest.main()
