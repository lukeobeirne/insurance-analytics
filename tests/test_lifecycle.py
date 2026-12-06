"""Validate generated insurance policy lifecycle records."""

import csv
import json
import unittest
from collections import Counter, defaultdict
from copy import deepcopy
from datetime import date
from decimal import Decimal

from src.generation.common import (
    ROOT,
    anniversary,
    file_hash,
    load_config,
    money,
)

from src.generation.lifecycle import COLUMNS, generate


class LifecycleTests(unittest.TestCase):

    @classmethod
    def setUpClass(cls):
        cls.config = load_config()
        cls.cutoff = date.fromisoformat(
            cls.config["valuation_date"]
        )

        cls.directory = ROOT / "private" / "lifecycle-preview"

        cls.data = {}

        for name in COLUMNS:
            with (cls.directory / f"{name}.csv").open(
                encoding="utf-8", newline=""
            ) as handle:
                cls.data[name] = list(csv.DictReader(handle))

        cls.customers = {
            row["customer_id"]: row
            for row in cls.data["customers"]
        }

        cls.products = {
            row["product_id"]: row
            for row in cls.data["products"]
        }

        cls.policies = {
            row["policy_id"]: row
            for row in cls.data["policies"]
        }

        cls.terms = {
            row["policy_term_id"]: row
            for row in cls.data["policy_terms"]
        }

        cls.regions = {
            row["region_id"]
            for row in cls.data["regions"]
        }

        cls.brokers = {
            row["broker_id"]
            for row in cls.data["brokers"]
        }

    def test_reference_counts(self):
        self.assertEqual(len(self.products), 3)
        self.assertEqual(len(self.regions), 5)

        self.assertEqual(
            len(self.brokers),
            self.config["broker_count"],
        )

    def test_submission_counts_by_year(self):
        actual = Counter(
            row["submission_date"][:4]
            for row in self.data["submissions"]
        )

        self.assertEqual(
            actual, self.config["submission_counts"]
        )

    def test_unique_identifiers(self):
        for name, rows in self.data.items():
            key = COLUMNS[name][0]

            with self.subTest(entity=name):
                values = [row[key] for row in rows]

                self.assertTrue(values)
                self.assertEqual(len(values), len(set(values)))

                self.assertEqual(
                    sorted(map(int, values)),
                    list(range(1, len(values) + 1)),
                )

    def test_database_column_alignment(self):
        dictionary = defaultdict(list)

        with (ROOT / "docs" / "data-dictionary.csv").open(
            encoding="utf-8-sig", newline=""
        ) as handle:
            for row in csv.DictReader(handle):
                if row["table_schema"] == "insurance":
                    dictionary[row["table_name"]].append((
                        int(row["ordinal_position"]),
                        row["column_name"],
                    ))

        for name, expected in COLUMNS.items():
            actual = tuple(
                column
                for _, column in sorted(dictionary[name])
            )

            self.assertEqual(actual, expected, name)

            with (self.directory / f"{name}.csv").open(
                encoding="utf-8", newline=""
            ) as handle:
                self.assertEqual(
                    tuple(csv.DictReader(handle).fieldnames),
                    expected,
                    name,
                )

    def test_policy_referential_integrity(self):
        for row in self.policies.values():
            self.assertIn(
                row["customer_id"], self.customers
            )

            self.assertIn(
                row["product_id"], self.products
            )

            product = self.products[row["product_id"]]
            customer = self.customers[row["customer_id"]]

            expected = (
                "organization"
                if product["insurance_line"] == "commercial"
                else "individual"
            )

            self.assertEqual(
                customer["customer_type"], expected
            )

    def test_term_referential_integrity(self):
        for row in self.terms.values():
            self.assertIn(row["policy_id"], self.policies)
            self.assertIn(row["broker_id"], self.brokers)
            self.assertIn(row["region_id"], self.regions)

            self.assertIn(
                row["risk_segment"],
                self.config["risk_segments"],
            )

    def test_term_dates_and_financial_values(self):
        for row in self.terms.values():
            start = date.fromisoformat(row["inception_date"])

            expiry = date.fromisoformat(
                row["scheduled_expiry_date"]
            )

            self.assertLessEqual(start, self.cutoff)
            self.assertEqual(expiry, anniversary(start))

            if row["cancellation_date"]:
                cancel = date.fromisoformat(
                    row["cancellation_date"]
                )

                self.assertLess(start, cancel)
                self.assertLess(cancel, expiry)
                self.assertLessEqual(cancel, self.cutoff)
                self.assertTrue(row["cancellation_reason"])

            else:
                self.assertFalse(row["cancellation_reason"])

            insured = Decimal(row["insured_value"])
            deductible = Decimal(row["deductible"])
            premium = Decimal(row["initial_term_premium"])

            self.assertGreater(insured, 0)
            self.assertGreater(premium, 0)
            self.assertGreaterEqual(deductible, 0)
            self.assertLessEqual(deductible, insured)

    def test_policy_term_continuity(self):
        groups = defaultdict(list)

        for row in self.terms.values():
            groups[row["policy_id"]].append(row)

        self.assertEqual(set(groups), set(self.policies))

        for terms in groups.values():
            terms.sort(key=lambda row: int(row["term_number"]))

            self.assertEqual(
                [int(row["term_number"]) for row in terms],
                list(range(1, len(terms) + 1)),
            )

            self.assertEqual(terms[0]["business_type"], "new")

            for prior, current in zip(terms, terms[1:]):
                self.assertFalse(prior["cancellation_date"])

                self.assertEqual(
                    prior["scheduled_expiry_date"],
                    current["inception_date"],
                )

                self.assertEqual(
                    prior["region_id"], current["region_id"]
                )

                self.assertEqual(
                    current["business_type"], "renewal"
                )

    def test_submission_lifecycle(self):
        linked = []

        for row in self.data["submissions"]:
            submitted = date.fromisoformat(
                row["submission_date"]
            )

            self.assertIn(row["product_id"], self.products)
            self.assertIn(row["broker_id"], self.brokers)
            self.assertIn(row["region_id"], self.regions)

            self.assertIn(
                row["risk_segment"],
                self.config["risk_segments"],
            )

            self.assertLessEqual(submitted, self.cutoff)

            for field in (
                "quote_date", "decision_date", "bind_date"
            ):
                if row[field]:
                    observed = date.fromisoformat(row[field])

                    self.assertLessEqual(submitted, observed)
                    self.assertLessEqual(observed, self.cutoff)

            self.assertEqual(
                bool(row["quote_date"]),
                bool(row["quoted_premium"]),
            )

            if row["quoted_premium"]:
                self.assertGreater(
                    Decimal(row["quoted_premium"]), 0
                )

            if row["quote_date"] and row["decision_date"]:
                self.assertLessEqual(
                    row["quote_date"], row["decision_date"]
                )

            outcome = row["final_outcome"]

            self.assertIn(outcome, (
                "bound", "pending", "declined",
                "withdrawn", "expired",
            ))

            if outcome == "bound":
                term = self.terms[row["bound_policy_term_id"]]
                policy = self.policies[term["policy_id"]]

                linked.append(term["policy_term_id"])

                self.assertTrue(row["quote_date"])
                self.assertTrue(row["bind_date"])

                self.assertLessEqual(
                    row["quote_date"], row["bind_date"]
                )

                self.assertEqual(
                    row["bind_date"], row["decision_date"]
                )

                self.assertLessEqual(
                    row["bind_date"], term["inception_date"]
                )

                self.assertEqual(term["term_number"], "1")

                self.assertEqual(
                    row["product_id"], policy["product_id"]
                )

                for field in (
                    "region_id", "broker_id", "risk_segment"
                ):
                    self.assertEqual(row[field], term[field])

                self.assertEqual(
                    Decimal(row["quoted_premium"]),
                    Decimal(term["initial_term_premium"]),
                )

            else:
                self.assertFalse(row["bind_date"])
                self.assertFalse(row["bound_policy_term_id"])

                self.assertEqual(
                    bool(row["decision_date"]),
                    outcome != "pending",
                )

        expected = {
            row["policy_term_id"]
            for row in self.terms.values()
            if row["business_type"] == "new"
        }

        self.assertEqual(len(linked), len(set(linked)))
        self.assertEqual(set(linked), expected)

    def test_renewal_lifecycle(self):
        prior_ids = []
        renewed_ids = []

        for row in self.data["renewal_outcomes"]:
            prior = self.terms[row["prior_policy_term_id"]]

            prior_ids.append(prior["policy_term_id"])

            self.assertFalse(prior["cancellation_date"])

            self.assertEqual(
                row["renewal_due_date"],
                prior["scheduled_expiry_date"],
            )

            due = date.fromisoformat(row["renewal_due_date"])
            self.assertLessEqual(due, self.cutoff)

            outcome = row["renewal_outcome"]

            self.assertIn(outcome, (
                "renewed", "customer_nonrenewal",
                "insurer_nonrenewal", "pending",
            ))

            if outcome == "pending":
                self.assertFalse(row["decision_date"])
            else:
                self.assertEqual(
                    row["decision_date"],
                    row["renewal_due_date"],
                )

            if outcome == "insurer_nonrenewal":
                self.assertFalse(row["renewal_offer_premium"])
            else:
                self.assertGreater(
                    Decimal(row["renewal_offer_premium"]), 0
                )

            if outcome == "renewed":
                current = self.terms[
                    row["renewed_policy_term_id"]
                ]

                renewed_ids.append(current["policy_term_id"])

                self.assertEqual(
                    prior["policy_id"], current["policy_id"]
                )

                self.assertEqual(
                    int(current["term_number"]),
                    int(prior["term_number"]) + 1,
                )

                self.assertEqual(
                    row["renewal_due_date"],
                    current["inception_date"],
                )

                self.assertEqual(
                    Decimal(row["renewal_offer_premium"]),
                    Decimal(current["initial_term_premium"]),
                )

            else:
                self.assertFalse(row["renewed_policy_term_id"])

        eligible = {
            row["policy_term_id"]
            for row in self.terms.values()
            if not row["cancellation_date"]
            and date.fromisoformat(
                row["scheduled_expiry_date"]
            ) <= self.cutoff
        }

        expected_renewed = {
            row["policy_term_id"]
            for row in self.terms.values()
            if row["business_type"] == "renewal"
        }

        self.assertEqual(len(prior_ids), len(set(prior_ids)))

        self.assertEqual(
            len(renewed_ids), len(set(renewed_ids))
        )

        self.assertEqual(set(prior_ids), eligible)
        self.assertEqual(set(renewed_ids), expected_renewed)

    def test_manifest(self):
        manifest = json.loads(
            (self.directory / "manifest.json").read_text(
                encoding="utf-8"
            )
        )

        self.assertEqual(
            manifest["seed"], self.config["seed"]
        )

        self.assertEqual(
            set(manifest["files"]),
            {f"{name}.csv" for name in COLUMNS},
        )

        self.assertEqual(
            manifest["configuration_sha256"],
            file_hash(ROOT / "config" / "generation.json"),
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

    def test_deterministic_generation(self):
        config = deepcopy(self.config)

        config["submission_counts"] = {
            year: 250
            for year in config["submission_counts"]
        }

        self.assertEqual(generate(config), generate(config))

    def test_leap_year_anniversary(self):
        self.assertEqual(
            anniversary(date(2024, 2, 29)),
            date(2025, 2, 28),
        )

    def test_financial_rounding(self):
        self.assertEqual(money("1.005"), Decimal("1.01"))

        self.assertEqual(
            money("-1.005"), Decimal("-1.01")
        )


if __name__ == "__main__":
    unittest.main()
