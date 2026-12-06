"""Reproduce the complete canonical insurance source dataset."""

import argparse
import json
import platform
from collections import defaultdict
from decimal import Decimal
from pathlib import Path
from tempfile import TemporaryDirectory

from . import claims, expenses, lifecycle, premiums

from .common import (
    ROOT,
    CONFIG_PATH,
    file_hash,
    load_config,
    write_csv,
)


COLUMNS = {
    **lifecycle.COLUMNS,
    "premium_transactions": premiums.COLUMNS,
    **claims.COLUMNS,
    "expenses": expenses.COLUMNS,
}

GENERATOR_FILES = (
    "common.py",
    "lifecycle.py",
    "premiums.py",
    "claims.py",
    "expenses.py",
    "dataset.py",
)


def generate(config):
    print("Generating policy lifecycle...")

    data = lifecycle.generate(config)

    print("Generating premium transactions...")

    data["premium_transactions"] = premiums.generate(
        config, data["policy_terms"]
    )

    print("Generating claims and financial movements...")

    data.update(claims.generate(config, data))

    print("Generating underwriting expenses...")

    data["expenses"] = expenses.generate(
        config,
        data,
        data["premium_transactions"],
    )

    if set(data) != set(COLUMNS):
        raise ValueError("Unexpected source entities.")

    return data


def export_dataset(config, data, output, replace=False):
    output.mkdir(parents=True, exist_ok=True)

    expected_files = {
        f"{name}.csv" for name in COLUMNS
    } | {"manifest.json"}

    existing = {
        path.name for path in output.iterdir()
        if path.name != ".gitkeep"
    }

    unexpected = existing - expected_files

    if unexpected:
        raise RuntimeError(
            f"Unexpected files in output directory: {unexpected}"
        )

    if existing and not replace:
        raise FileExistsError(
            "Dataset already exists. "
            "Use --replace to regenerate it explicitly."
        )

    manifest = {
        "dataset": "insurance_analytics",
        "synthetic": True,
        "seed": config["seed"],
        "currency": config["currency"],
        "python_version": platform.python_version(),
        "configuration_sha256": file_hash(CONFIG_PATH),
        "history_start": config["history_start"],
        "reporting_start": config["reporting_start"],
        "valuation_date": config["valuation_date"],
        "generator_sha256": {
            name: file_hash(Path(__file__).with_name(name))
            for name in GENERATOR_FILES
        },
        "files": {},
    }

    with TemporaryDirectory(
        prefix=".generation-",
        dir=output.parent,
    ) as temporary:
        staging = Path(temporary)

        for name, columns in COLUMNS.items():
            path = staging / f"{name}.csv"

            write_csv(path, columns, data[name])

            manifest["files"][path.name] = {
                "rows": len(data[name]),
                "sha256": file_hash(path),
            }

            print(f"{name:24s} {len(data[name]):>10,}")

        manifest_path = staging / "manifest.json"

        manifest_path.write_text(
            json.dumps(manifest, indent=2) + "\n",
            encoding="utf-8",
        )

        for filename in manifest["files"]:
            (staging / filename).replace(output / filename)

        manifest_path.replace(output / "manifest.json")

    total_rows = sum(
        item["rows"]
        for item in manifest["files"].values()
    )

    print(f"\nTotal source tables: {len(COLUMNS)}")
    print(f"Total source records: {total_rows:,}")

    expense_totals = defaultdict(lambda: Decimal("0.00"))

    for row in data["expenses"]:
        expense_totals[row["expense_category"]] += row["amount"]

    print("\nCumulative underwriting expenses:")

    for category, amount in sorted(expense_totals.items()):
        print(f"{category:24s} CAD {amount:>18,.2f}")

    print(
        f"Total underwriting expenses: "
        f"CAD {sum(expense_totals.values()):,.2f}"
    )

    print(f"\nCanonical dataset exported to {output}")


def main():
    parser = argparse.ArgumentParser()

    parser.add_argument(
        "--output",
        type=Path,
        default=ROOT / "data" / "raw",
    )

    parser.add_argument(
        "--replace",
        action="store_true",
        help="Explicitly replace generated source files.",
    )

    args = parser.parse_args()

    config = load_config()

    data = generate(config)

    export_dataset(
        config,
        data,
        args.output,
        replace=args.replace,
    )


if __name__ == "__main__":
    main()
