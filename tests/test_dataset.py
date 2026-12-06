"""Validate the canonical dataset and allocated expenses."""

import calendar
import csv
import json
import unittest
from collections import defaultdict
from copy import deepcopy
from datetime import date, timedelta
from decimal import Decimal
from fractions import Fraction

from src.generation.common import (
    ROOT,
    CONFIG_PATH,
    file_hash,
    load_config,
)

from src.generation.dataset import (
    COLUMNS,
    GENERATOR_FILES,
)

from src.generation.expenses import generate as generate_expenses

from test_premiums import (
    cents,
    independent_earned_cents,
)


def read_csv(path):
    with path.open(
        encoding="utf-8-sig", newline=""
    ) as handle:
        return list(csv.DictReader(handle))


def rounded_integer(value):
    """Round a rational value to an integer, ties away from zero."""

    magnitude = abs(value)

    rounded = (
        2 * magnitude.numerator + magnitude.denominator
    ) // (2 * magnitude.denominator)

    return rounded if value >= 0 else -rounded


class DatasetTests(unittest.TestCase):

    @classmethod
    def setUpClass(cls):
        cls.config = load_config()
        cls.directory = ROOT / "data" / "raw"

        cls.manifest = json.loads(
            (cls.directory / "manifest.json").read_text(
                encoding="utf-8"
            )
        )

        cls.expenses = read_csv(
            cls.directory / "expenses.csv"
        )

    def test_manifest_and_source_integrity(self):
        self.assertEqual(len(COLUMNS), 12)
        self.assertTrue(self.manifest["synthetic"])

        self.assertEqual(
            self.manifest["configuration_sha256"],
            file_hash(CONFIG_PATH),
        )

        for field in (
            "seed", "currency", "history_start",
            "reporting_start", "valuation_date",
        ):
            self.assertEqual(
                self.manifest[field], self.config[field]
            )

        expected = {
            f"{name}.csv" for name in COLUMNS
        }

        self.assertEqual(
            set(self.manifest["files"]), expected
        )

        self.assertEqual(
            {path.name for path in self.directory.glob("*.csv")},
            expected,
        )

        self.assertEqual(
            set(self.manifest["generator_sha256"]),
            set(GENERATOR_FILES),
        )

        for filename in GENERATOR_FILES:
            self.assertEqual(
                self.manifest["generator_sha256"][filename],
                file_hash(
                    ROOT / "src" / "generation" / filename
                ),
            )

        for filename, metadata in self.manifest["files"].items():
            path = self.directory / filename

            self.assertEqual(
                metadata["sha256"], file_hash(path)
            )

            with path.open(
                encoding="utf-8", newline=""
            ) as handle:
                reader = csv.reader(handle)

                header = tuple(next(reader))
                name = filename.removesuffix(".csv")

                self.assertEqual(header, COLUMNS[name])

                count = 0

                for row in reader:
                    self.assertEqual(len(row), len(header))
                    count += 1

                self.assertEqual(
                    count, metadata["rows"]
                )

    def test_previous_previews_preserved(self):
        preview_names = (
            "lifecycle-preview",
            "premium-preview",
            "claims-preview",
        )

        checked = set()

        for preview in preview_names:
            directory = ROOT / "private" / preview

            manifest = json.loads(
                (directory / "manifest.json").read_text(
                    encoding="utf-8"
                )
            )

            for filename, metadata in manifest["files"].items():
                self.assertEqual(
                    file_hash(directory / filename),
                    metadata["sha256"],
                )

                self.assertEqual(
                    file_hash(self.directory / filename),
                    metadata["sha256"],
                    filename,
                )

                checked.add(filename)

        self.assertEqual(len(checked), 11)

    def test_database_column_alignment(self):
        dictionary = defaultdict(list)

        for row in read_csv(
            ROOT / "docs" / "data-dictionary.csv"
        ):
            if row["table_schema"] == "insurance":
                dictionary[row["table_name"]].append((
                    int(row["ordinal_position"]),
                    row["column_name"],
                ))

        self.assertEqual(set(dictionary), set(COLUMNS))

        for name, columns in COLUMNS.items():
            actual = tuple(
                column
                for _, column in sorted(dictionary[name])
            )

            self.assertEqual(actual, columns, name)

    def test_expense_identifiers_and_grain(self):
        identifiers = []
        keys = set()

        for row in self.expenses:
            identifiers.append(int(row["expense_id"]))

            key = (
                row["month_start"],
                row["product_id"],
                row["region_id"],
                row["expense_category"],
            )

            self.assertNotIn(key, keys)
            keys.add(key)

            self.assertGreaterEqual(
                cents(row["amount"]), 0
            )

        self.assertEqual(
            identifiers,
            list(range(1, len(identifiers) + 1)),
        )

        self.assertEqual(len(keys), len(self.expenses))

    def test_expense_population(self):
        history = date.fromisoformat(
            self.config["history_start"]
        )

        cutoff = date.fromisoformat(
            self.config["valuation_date"]
        )

        months = {
            f"{year:04d}-{month:02d}-01"
            for year in range(history.year, cutoff.year + 1)
            for month in range(1, 13)
            if (
                history.replace(day=1)
                <= date(year, month, 1)
                <= cutoff
            )
        }

        products = {
            row["product_id"]
            for row in read_csv(
                self.directory / "products.csv"
            )
        }

        regions = {
            row["region_id"]
            for row in read_csv(
                self.directory / "regions.csv"
            )
        }

        expected = {
            (month, product, region, category)
            for month in months
            for product in products
            for region in regions
            for category in (
                "commission",
                "underwriting",
                "administration",
            )
        }

        actual = {
            (
                row["month_start"],
                row["product_id"],
                row["region_id"],
                row["expense_category"],
            )
            for row in self.expenses
        }

        self.assertEqual(actual, expected)

    def test_independent_expense_reconciliation(self):
        """Recalculate all expenses using integer and rational arithmetic."""

        products = {
            row["product_id"]: row["product_code"]
            for row in read_csv(
                self.directory / "products.csv"
            )
        }

        policies = {
            row["policy_id"]: row["product_id"]
            for row in read_csv(
                self.directory / "policies.csv"
            )
        }

        transactions = defaultdict(list)

        for row in read_csv(
            self.directory / "premium_transactions.csv"
        ):
            if row["transaction_type"] == "cancellation":
                continue

            transactions[row["policy_term_id"]].append((
                cents(row["written_premium_amount"]),
                date.fromisoformat(row["effective_from"]),
                date.fromisoformat(row["effective_to"]),
            ))

        history = date.fromisoformat(
            self.config["history_start"]
        )

        boundary = (
            date.fromisoformat(self.config["valuation_date"])
            + timedelta(days=1)
        )

        earned = defaultdict(int)
        active_days = defaultdict(int)

        for term in read_csv(
            self.directory / "policy_terms.csv"
        ):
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

            product = policies[term["policy_id"]]
            region = term["region_id"]

            position = start

            while position < end:
                month_days = calendar.monthrange(
                    position.year, position.month
                )[1]

                last_day = date(
                    position.year,
                    position.month,
                    month_days,
                )

                interval_end = min(
                    end, last_day + timedelta(days=1)
                )

                month = position.replace(day=1)

                key = (
                    month.isoformat(),
                    product,
                    region,
                )

                active_days[key] += (
                    interval_end - position
                ).days

                for amount, effective_from, effective_to in (
                    transactions[term["policy_term_id"]]
                ):
                    earned[key] += (
                        independent_earned_cents(
                            amount,
                            effective_from,
                            effective_to,
                            interval_end,
                        )
                        - independent_earned_cents(
                            amount,
                            effective_from,
                            effective_to,
                            position,
                        )
                    )

                position = interval_end

        totals = defaultdict(int)

        for row in self.expenses:
            key = (
                row["month_start"],
                row["product_id"],
                row["region_id"],
            )

            settings = self.config["products"][
                products[row["product_id"]]
            ]

            year = int(row["month_start"][:4])

            days_in_year = (
                366 if calendar.isleap(year) else 365
            )

            exposure = Fraction(
                active_days[key], days_in_year
            )

            category = row["expense_category"]

            if category == "commission":
                expected = rounded_integer(
                    earned[key]
                    * Fraction(str(settings["commission_rate"]))
                )

            elif category == "underwriting":
                expected = rounded_integer(
                    exposure
                    * Fraction(str(
                        settings["annual_underwriting_cost"]
                    ))
                    * 100
                )

            else:
                expected = rounded_integer(
                    exposure
                    * Fraction(str(
                        settings["annual_administration_cost"]
                    ))
                    * 100
                )

            self.assertEqual(
                cents(row["amount"]),
                expected,
                (key, category),
            )

            totals[category] += expected

        self.assertGreater(sum(earned.values()), 0)

        print("\nIndependent expense reconciliation:")

        print(
            f"Earned premium: "
            f"CAD {Decimal(sum(earned.values())) / 100:,.2f}"
        )

        for category, amount in sorted(totals.items()):
            print(
                f"{category:24s} "
                f"CAD {Decimal(amount) / 100:>18,.2f}"
            )

        print(
            f"Total expenses: "
            f"CAD {Decimal(sum(totals.values())) / 100:,.2f}"
        )

    def test_leap_year_cancellation_fixture(self):
        config = deepcopy(self.config)

        config["history_start"] = "2024-02-01"
        config["valuation_date"] = "2024-02-29"

        lifecycle = {
            "products": [
                {"product_id": 1, "product_code": "HOME"}
            ],
            "regions": [
                {"region_id": 1}
            ],
            "policies": [
                {"policy_id": 1, "product_id": 1}
            ],
            "policy_terms": [
                {
                    "policy_term_id": 1,
                    "policy_id": 1,
                    "region_id": 1,
                    "inception_date": date(2024, 2, 1),
                    "scheduled_expiry_date": date(2025, 2, 1),
                    "cancellation_date": date(2024, 2, 15),
                }
            ],
        }

        transactions = [
            {
                "policy_term_id": 1,
                "transaction_type": "issuance",
                "effective_from": date(2024, 2, 1),
                "effective_to": date(2025, 2, 1),
                "written_premium_amount": Decimal("366.00"),
            },
            {
                "policy_term_id": 1,
                "transaction_type": "cancellation",
                "effective_from": date(2024, 2, 15),
                "effective_to": date(2025, 2, 1),
                "written_premium_amount": Decimal("-352.00"),
            },
        ]

        result = generate_expenses(
            config, lifecycle, transactions
        )

        amounts = {
            row["expense_category"]: row["amount"]
            for row in result
        }

        self.assertEqual(
            amounts,
            {
                "commission": Decimal("2.10"),
                "underwriting": Decimal("4.59"),
                "administration": Decimal("5.74"),
            },
        )


if __name__ == "__main__":
    unittest.main()
