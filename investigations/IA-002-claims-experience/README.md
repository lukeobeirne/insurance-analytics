# IA-002: Claims Experience and Loss Drivers

## Business context

IA-001 identified Alberta and Ontario commercial property as the principal contributors to deteriorating underwriting profitability in 2025.

This investigation examines whether observed claims experience helps explain that deterioration.

British Columbia commercial property provides an internal comparison.

## Management questions

1. Did claim frequency or severity deteriorate?
2. How much of the indemnity increase reflects growing exposure?
3. Are adverse results concentrated in individual large losses?
4. Which causes of loss contribute most to reported indemnity?
5. How does unequal claim maturity affect annual comparisons?
6. How much accounting-period incurred loss relates to earlier accident years?
7. What further actions should claims, pricing and underwriting teams prioritize?

## Analytical populations

### Full accident-year comparison

Accident years 2023-2025, evaluated at December 31, 2025.

This population provides a complete observed annual exposure denominator, but claims have unequal reporting and financial development maturity.

### Comparable 180-day development

January-June accident cohorts for 2023-2025.

Each claim is evaluated exactly 180 calendar days after its accident date.

Only claims reported by that observation date and financial movements recorded by that date are included.

Exposure and earned premium relate exclusively to January-June of each year.

The first-half restriction ensures that all eligible accident dates have reached the selected development age by the final valuation.

This comparison reduces maturity bias but does not estimate ultimate losses.

It is not a substitute for full-year experience, and it cannot establish whether second-half experience follows the same pattern.

## Frequency and severity

Frequency equals reported claim count divided by earned property-year exposure.

Severity equals reported incurred indemnity divided by reported claim count.

Pure premium equals reported incurred indemnity divided by earned property-year exposure.

Claim counts include zero-indemnity claims.

LAE is retained separately and included in the accident-period reported loss ratio.

## Indemnity change decomposition

Let E denote exposure, F frequency and S severity.

Reported incurred indemnity equals E * F * S.

The sequential decomposition from period 0 to period 1 is:

    Exposure effect = (E1 - E0) * F0 * S0
    Frequency effect = E1 * (F1 - F0) * S0
    Severity effect = E1 * F1 * (S1 - S0)

The three effects reconcile to the change in reported incurred indemnity.

The calculation is performed independently for each analytical population and segment.

Interaction effects depend on the chosen decomposition order.

Where either period has no reported claims, the frequency-severity decomposition is undefined and its effects remain null.

The portfolio decomposition is calculated from portfolio-level inputs. Individual segment effects need not sum to the portfolio-level effects.

## Large losses

Large losses have reported incurred indemnity of at least CAD 100,000 at the applicable observation date.

The threshold is an illustrative project-specific convention.

Analyse large-loss count, reported indemnity, share of indemnity and severity excluding large losses.

Changes in large-loss and other-loss indemnity reconcile to total indemnity changes.

Large-loss classification may change as claims develop.

## Cause-of-loss analysis

Compare claim counts, severity and financial contributions by cause.

Do not repeat the total portfolio exposure denominator across causes when aggregating.

Cause-level contributions are descriptive and do not establish causal underwriting or pricing relationships.

## Historical financial development

Group recorded payments and reserve movements by accounting year and original accident year.

Separate current-accident-year incurred amounts from prior-accident-year development.

Calendar-period incurred amounts reconcile to IA-001.

This analysis describes observed reported development rather than estimating ultimate liabilities.

## Validation

- Independently reconstruct comparable claim positions from original CSV files using Python.
- Compare Python and PostgreSQL positions in both directions.
- Validate observation boundaries and reserve balances.
- Reconcile annual claims totals to the validated claims analytical layer.
- Validate matching exposure denominators.
- Reconcile indemnity changes and loss concentration.
- Reconcile cause-of-loss and calendar-period financial contributions.

## Reproduction

From the repository root:

    python -m src.validation.claims_maturity_reference

Execute the investigation using psql:

    sql/investigations/02_claims_experience.sql

Create private/ia-002 before execution.

The investigation produces six analytical evidence exports and one independent reference export. These remain excluded from Git.

## Supporting implementation

- [Claims analytical layer](../../docs/claims-experience.md)
- [Investigation SQL](../../sql/investigations/02_claims_experience.sql)
- [Independent maturity reference](../../src/validation/claims_maturity_reference.py)
- [IA-001 management report](../IA-001-portfolio-profitability/management-report.md)

## Limitations

The insurer and its records are fictional.

Reported claims exclude IBNR and future development.

Equal development age improves comparability but does not eliminate sampling uncertainty, changes in risk composition or differences in settlement practices.

Individual large losses may dominate small populations.

Average settlement duration is conditional on observed closure and is subject to selection bias.

Financial decomposition is descriptive rather than causal.

## Status

Claims investigation completed.

The [management report](management-report.md) documents verified claims drivers, comparable development-age findings, financial development and prioritized management recommendations.

Related underwriting hypotheses will be investigated through IA-003.
