"""Shared deterministic synthetic data generation utilities."""

import csv
import hashlib
import json
from datetime import date
from decimal import Decimal, ROUND_HALF_UP
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
CONFIG_PATH = ROOT / "config" / "generation.json"
CENT = Decimal("0.01")


def load_config():
    return json.loads(CONFIG_PATH.read_text(encoding="utf-8"))


def money(value):
    return Decimal(str(value)).quantize(
        CENT, rounding=ROUND_HALF_UP
    )


def anniversary(value):
    try:
        return value.replace(year=value.year + 1)
    except ValueError:
        return value.replace(year=value.year + 1, day=28)


def probability(value):
    return max(0.0, min(1.0, float(value)))


def weighted_choice(rng, group):
    return rng.choices(
        list(group),
        weights=[item["weight"] for item in group.values()],
        k=1,
    )[0]


def scenario_multiplier(
    config, effect, product, province, year, cause=None
):
    result = 1.0

    for scenario in config["scenario_effects"]:
        if (
            scenario["product"] == product
            and scenario["province"] == province
            and scenario["start_year"] <= year <= scenario["end_year"]
            and (
                "cause_of_loss" not in scenario
                or scenario["cause_of_loss"] == cause
            )
        ):
            result *= scenario.get(effect, 1.0)

    return result


def file_hash(path):
    digest = hashlib.sha256()

    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1048576), b""):
            digest.update(block)

    return digest.hexdigest()


def csv_value(value):
    if value is None:
        return ""
    if isinstance(value, Decimal):
        return format(value, ".2f")
    if isinstance(value, date):
        return value.isoformat()
    return value


def write_csv(path, columns, rows):
    with path.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(
            handle,
            fieldnames=columns,
            lineterminator="\n",
        )

        writer.writeheader()

        for row in rows:
            if set(row) != set(columns):
                raise ValueError(
                    f"Unexpected columns in {path.name}"
                )

            writer.writerow({
                column: csv_value(row[column])
                for column in columns
            })
