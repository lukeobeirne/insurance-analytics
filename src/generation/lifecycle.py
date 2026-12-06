"""Generate reference, acquisition and policy lifecycle records."""

import argparse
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
    anniversary,
    file_hash,
    load_config,
    money,
    probability,
    scenario_multiplier,
    weighted_choice,
    write_csv,
)


COLUMNS = {
    "products": (
        "product_id", "product_code",
        "product_name", "insurance_line",
    ),
    "regions": (
        "region_id", "province_code", "province_name",
    ),
    "brokers": (
        "broker_id", "broker_code", "broker_name",
    ),
    "customers": (
        "customer_id", "customer_type",
    ),
    "policies": (
        "policy_id", "customer_id", "product_id",
    ),
    "policy_terms": (
        "policy_term_id", "policy_id", "term_number",
        "broker_id", "region_id", "inception_date",
        "scheduled_expiry_date", "cancellation_date",
        "cancellation_reason", "business_type",
        "risk_segment", "insured_value", "deductible",
        "initial_term_premium",
    ),
    "submissions": (
        "submission_id", "product_id", "region_id",
        "broker_id", "submission_date", "quote_date",
        "quoted_premium", "bind_date", "decision_date",
        "final_outcome", "risk_segment",
        "bound_policy_term_id",
    ),
    "renewal_outcomes": (
        "renewal_id", "prior_policy_term_id",
        "renewal_due_date", "renewal_outcome",
        "decision_date", "renewal_offer_premium",
        "renewed_policy_term_id",
    ),
}


PRODUCT_NAMES = {
    "HOME": "Homeowners",
    "CONDO": "Condominium",
    "COMM_PROP": "Commercial Property",
}

PROVINCE_NAMES = {
    "BC": "British Columbia",
    "AB": "Alberta",
    "SK": "Saskatchewan",
    "MB": "Manitoba",
    "ON": "Ontario",
}


def annual_premium(
    config, product, province, risk, insured_value,
    year, price_factor
):
    product_config = config["products"][product]

    value_factor = math.sqrt(
        float(insured_value)
        / product_config["base_insured_value"]
    )

    return money(
        product_config["base_annual_premium"]
        * config["regions"][province]["premium_multiplier"]
        * config["risk_segments"][risk]["premium_multiplier"]
        * config["annual_premium_index"][str(year)]
        * value_factor
        * price_factor
    )


def different_value(rng, values, current):
    alternatives = [
        value for value in values
        if value != current
    ]

    return rng.choice(alternatives) if alternatives else current


def generate(config):
    rng = random.Random(config["seed"])
    cutoff = date.fromisoformat(config["valuation_date"])
    history_start = date.fromisoformat(config["history_start"])

    uw = config["underwriting"]
    lifecycle = config["policy_lifecycle"]

    data = {name: [] for name in COLUMNS}

    product_ids = {
        code: index
        for index, code in enumerate(config["products"], 1)
    }

    region_ids = {
        code: index
        for index, code in enumerate(config["regions"], 1)
    }

    broker_ids = list(range(1, config["broker_count"] + 1))

    for code, identifier in product_ids.items():
        data["products"].append({
            "product_id": identifier,
            "product_code": code,
            "product_name": PRODUCT_NAMES[code],
            "insurance_line": config["products"][code][
                "insurance_line"
            ],
        })

    for code, identifier in region_ids.items():
        data["regions"].append({
            "region_id": identifier,
            "province_code": code,
            "province_name": PROVINCE_NAMES[code],
        })

    variation = uw["broker_conversion_variation"]

    broker_factors = {
        identifier: rng.uniform(
            1 - variation, 1 + variation
        )
        for identifier in broker_ids
    }

    broker_weights = [
        rng.lognormvariate(0, 0.55)
        for _ in broker_ids
    ]

    for identifier in broker_ids:
        data["brokers"].append({
            "broker_id": identifier,
            "broker_code": f"BR{identifier:03d}",
            "broker_name": f"WorkLab Broker {identifier:03d}",
        })

    customer_pools = {
        "individual": [],
        "organization": [],
    }

    initial_terms = []

    def create_term(
        policy_id, term_number, broker, province,
        inception, risk, insured_value, deductible, premium
    ):
        expiry = anniversary(inception)

        cancellation = None
        cancellation_reason = None

        if rng.random() < lifecycle[
            "annual_cancellation_probability"
        ]:
            proposed_date = inception + timedelta(
                days=rng.randint(
                    1, (expiry - inception).days - 1
                )
            )

            if proposed_date <= cutoff:
                cancellation = proposed_date

                cancellation_reason = rng.choice([
                    "customer_request",
                    "property_sold",
                    "nonpayment",
                    "replacement_coverage",
                ])

        term = {
            "policy_term_id": len(data["policy_terms"]) + 1,
            "policy_id": policy_id,
            "term_number": term_number,
            "broker_id": broker,
            "region_id": region_ids[province],
            "inception_date": inception,
            "scheduled_expiry_date": expiry,
            "cancellation_date": cancellation,
            "cancellation_reason": cancellation_reason,
            "business_type": (
                "new" if term_number == 1 else "renewal"
            ),
            "risk_segment": risk,
            "insured_value": insured_value,
            "deductible": deductible,
            "initial_term_premium": premium,
        }

        data["policy_terms"].append(term)

        return term

    # Generate submission dates in chronological order.

    submission_dates = []

    for year_text, count in config["submission_counts"].items():
        year = int(year_text)

        start = max(date(year, 1, 1), history_start)
        end = min(date(year, 12, 31), cutoff)

        if end < start:
            raise ValueError(f"Invalid submission year: {year}")

        days = (end - start).days + 1

        submission_dates.extend(
            start + timedelta(days=rng.randrange(days))
            for _ in range(count)
        )

    submission_dates.sort()

    for identifier, submitted in enumerate(submission_dates, 1):
        product = weighted_choice(rng, config["products"])
        province = weighted_choice(rng, config["regions"])
        risk = weighted_choice(rng, config["risk_segments"])

        broker = rng.choices(
            broker_ids,
            weights=broker_weights,
            k=1,
        )[0]

        product_config = config["products"][product]

        insured_value = money(
            product_config["base_insured_value"]
            * rng.lognormvariate(-0.5 * 0.30**2, 0.30)
        )

        deductible = money(product_config["base_deductible"])
        price_factor = rng.uniform(0.90, 1.10)

        quote_probability = (
            uw["base_quote_probability"]
            * broker_factors[broker]
        )

        if risk == "high":
            quote_probability *= uw[
                "high_risk_quote_multiplier"
            ]

        row = {
            "submission_id": identifier,
            "product_id": product_ids[product],
            "region_id": region_ids[province],
            "broker_id": broker,
            "submission_date": submitted,
            "quote_date": None,
            "quoted_premium": None,
            "bind_date": None,
            "decision_date": None,
            "final_outcome": "pending",
            "risk_segment": risk,
            "bound_policy_term_id": None,
        }

        will_quote = (
            rng.random() < probability(quote_probability)
        )

        quote_date = submitted + timedelta(
            days=rng.randint(
                0, uw["maximum_quote_delay_days"]
            )
        )

        if will_quote and quote_date <= cutoff:
            quoted_premium = annual_premium(
                config, product, province, risk,
                insured_value, quote_date.year, price_factor,
            )

            row["quote_date"] = quote_date
            row["quoted_premium"] = quoted_premium

            decision_date = quote_date + timedelta(
                days=rng.randint(
                    0, uw["maximum_decision_delay_days"]
                )
            )

            bind_probability = (
                uw["base_bind_given_quote_probability"]
                * broker_factors[broker]
            )

            if risk == "high":
                bind_probability *= uw[
                    "high_risk_bind_multiplier"
                ]

            if decision_date <= cutoff:
                if rng.random() < probability(bind_probability):
                    inception = decision_date + timedelta(
                        days=rng.randint(
                            0,
                            uw["maximum_bind_to_inception_days"],
                        )
                    )

                    if inception <= cutoff:
                        customer_type = (
                            "organization"
                            if product == "COMM_PROP"
                            else "individual"
                        )

                        pool = customer_pools[customer_type]

                        if (
                            pool
                            and rng.random()
                            < uw["existing_customer_probability"]
                        ):
                            customer_id = rng.choice(pool)
                        else:
                            customer_id = len(data["customers"]) + 1

                            data["customers"].append({
                                "customer_id": customer_id,
                                "customer_type": customer_type,
                            })

                            pool.append(customer_id)

                        policy_id = len(data["policies"]) + 1

                        data["policies"].append({
                            "policy_id": policy_id,
                            "customer_id": customer_id,
                            "product_id": product_ids[product],
                        })

                        term = create_term(
                            policy_id,
                            1,
                            broker,
                            province,
                            inception,
                            risk,
                            insured_value,
                            deductible,
                            quoted_premium,
                        )

                        initial_terms.append((
                            term, product, province, price_factor
                        ))

                        row.update({
                            "bind_date": decision_date,
                            "decision_date": decision_date,
                            "final_outcome": "bound",
                            "bound_policy_term_id": term[
                                "policy_term_id"
                            ],
                        })

                else:
                    row["decision_date"] = decision_date

                    row["final_outcome"] = rng.choices(
                        ["declined", "withdrawn", "expired"],
                        weights=[0.15, 0.50, 0.35],
                        k=1,
                    )[0]

        elif not will_quote:
            decision_date = submitted + timedelta(
                days=rng.randint(
                    0, uw["maximum_decision_delay_days"]
                )
            )

            if decision_date <= cutoff:
                row["decision_date"] = decision_date

                row["final_outcome"] = rng.choices(
                    ["declined", "withdrawn", "expired"],
                    weights=[0.65, 0.25, 0.10],
                    k=1,
                )[0]

        data["submissions"].append(row)

    # Generate subsequent terms and renewal outcomes.

    for initial, product, province, price_factor in initial_terms:
        current = initial

        while (
            current["cancellation_date"] is None
            and current["scheduled_expiry_date"] <= cutoff
        ):
            due = current["scheduled_expiry_date"]

            next_risk = current["risk_segment"]

            if rng.random() < lifecycle[
                "risk_segment_change_probability"
            ]:
                next_risk = different_value(
                    rng, config["risk_segments"], next_risk
                )

            next_broker = current["broker_id"]

            if rng.random() < lifecycle[
                "broker_change_probability"
            ]:
                next_broker = different_value(
                    rng, broker_ids, next_broker
                )

            next_value = money(
                current["insured_value"]
                * (Decimal("1") + Decimal(str(lifecycle["annual_insured_value_growth"])))
                * Decimal(str(rng.uniform(0.98, 1.02)))
            )

            offer = annual_premium(
                config,
                product,
                province,
                next_risk,
                next_value,
                due.year,
                price_factor,
            )

            premium_change = float(
                offer / current["initial_term_premium"] - 1
            )

            customer_nonrenewal = lifecycle[
                "base_customer_nonrenewal_probability"
            ]

            insurer_nonrenewal = lifecycle[
                "base_insurer_nonrenewal_probability"
            ]

            if next_risk == "high":
                multiplier = lifecycle[
                    "high_risk_nonrenewal_multiplier"
                ]

                customer_nonrenewal *= multiplier
                insurer_nonrenewal *= multiplier

            customer_nonrenewal += (
                max(0.0, premium_change)
                * lifecycle[
                    "premium_change_retention_sensitivity"
                ]
            )

            customer_nonrenewal *= scenario_multiplier(
                config,
                "customer_nonrenewal_multiplier",
                product,
                province,
                due.year,
            )

            insurer_nonrenewal = probability(
                insurer_nonrenewal
            )

            customer_nonrenewal = min(
                probability(customer_nonrenewal),
                1 - insurer_nonrenewal,
            )

            renewal = {
                "renewal_id": len(data["renewal_outcomes"]) + 1,
                "prior_policy_term_id": current["policy_term_id"],
                "renewal_due_date": due,
                "renewal_outcome": "pending",
                "decision_date": None,
                "renewal_offer_premium": offer,
                "renewed_policy_term_id": None,
            }

            # Allow a small unresolved cohort near valuation.

            if (
                (cutoff - due).days < 7
                and rng.random() < 0.15
            ):
                data["renewal_outcomes"].append(renewal)
                break

            draw = rng.random()

            renewal["decision_date"] = due

            if draw < insurer_nonrenewal:
                renewal["renewal_outcome"] = "insurer_nonrenewal"
                renewal["renewal_offer_premium"] = None

            elif draw < insurer_nonrenewal + customer_nonrenewal:
                renewal["renewal_outcome"] = "customer_nonrenewal"

            else:
                next_term = create_term(
                    current["policy_id"],
                    current["term_number"] + 1,
                    next_broker,
                    province,
                    due,
                    next_risk,
                    next_value,
                    current["deductible"],
                    offer,
                )

                renewal["renewal_outcome"] = "renewed"
                renewal["renewed_policy_term_id"] = next_term[
                    "policy_term_id"
                ]

            data["renewal_outcomes"].append(renewal)

            if renewal["renewal_outcome"] != "renewed":
                break

            current = next_term

    return data


def export_preview(config, data, output):
    output.mkdir(parents=True, exist_ok=True)

    manifest = {
        "stage": "policy_lifecycle_preview",
        "seed": config["seed"],
        "python_version": platform.python_version(),
        "configuration_sha256": file_hash(CONFIG_PATH),
        "generator_sha256": {
            name: file_hash(Path(__file__).with_name(name))
            for name in ("common.py", "lifecycle.py")
        },
        "history_start": config["history_start"],
        "reporting_start": config["reporting_start"],
        "valuation_date": config["valuation_date"],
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

    print("\nSubmission outcomes:")

    for outcome, count in sorted(Counter(
        row["final_outcome"] for row in data["submissions"]
    ).items()):
        print(f"{outcome:24s} {count:>10,}")

    print("\nRenewal outcomes:")

    for outcome, count in sorted(Counter(
        row["renewal_outcome"]
        for row in data["renewal_outcomes"]
    ).items()):
        print(f"{outcome:24s} {count:>10,}")

    print(f"\nPreview exported to {output}")


def main():
    parser = argparse.ArgumentParser()

    parser.add_argument(
        "--output",
        type=Path,
        default=ROOT / "private" / "lifecycle-preview",
    )

    args = parser.parse_args()

    config = load_config()
    data = generate(config)

    export_preview(config, data, args.output)


if __name__ == "__main__":
    main()
