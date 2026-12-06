# IA-001: Portfolio Performance and Profitability

## Business context

Management requires an explanation of deteriorating underwriting performance despite substantial portfolio growth.

The combined ratio improved between 2023 and 2024 but exceeded 100% in 2025.

The investigation evaluates whether this deterioration reflects portfolio composition, declining segment performance, changing expense efficiency or other observable financial movements.

## Management questions

1. How did premium, incurred losses, expenses and underwriting results change?
2. Did premium growth translate into improved underwriting profitability?
3. Which products and provinces contributed most to deterioration?
4. How much of the combined ratio change reflects premium mix versus within-segment performance?
5. Which areas warrant further claims and underwriting investigation?
6. What actions should management prioritize?

## Analytical population

- Reporting years: 2023-2025.
- Comparison period: 2024-2025.
- Valuation date: December 31, 2025.
- Currency: CAD.
- Basis: direct insurance before reinsurance.
- Financial reporting basis: calendar-period reported incurred.

The 2022 historical period supports opening balances but is excluded from the principal investigation.

## Initial verified evidence

| Metric | 2023 | 2024 | 2025 |
|---|---:|---:|---:|
| Earned premium | 19,956,771.47 | 35,825,698.26 | 52,628,577.87 |
| Incurred losses and LAE | 12,918,728.03 | 21,883,234.25 | 38,752,052.40 |
| Underwriting expenses | 5,900,859.23 | 10,330,012.73 | 14,810,151.43 |
| Underwriting result | 1,137,184.21 | 3,612,451.28 | -933,625.96 |
| Reported loss ratio | 64.73% | 61.08% | 73.63% |
| Expense ratio | 29.57% | 28.83% | 28.14% |
| Reported combined ratio | 94.30% | 89.92% | 101.77% |

Reported underwriting results deteriorated by CAD 4,546,077.24 between 2024 and 2025.

The preliminary evidence indicates that worsening loss experience outweighed the improvement in expense efficiency.

Segment attribution and management recommendations remain subject to further investigation.

## Methodology

### Financial result bridge

The change in underwriting result equals:

    Change in earned premium
    - Change in incurred losses and LAE
    - Change in underwriting expenses

Apply the same identity to individual product-province segments.

### Combined ratio decomposition

For segment i:

    w = Segment earned premium / Portfolio earned premium
    r = Segment combined ratio

The portfolio combined ratio is the sum of weighted segment ratios.

The symmetric decomposition between periods 0 and 1 is:

    Mix effect =
        (w1 - w0) * (r1 + r0) / 2

    Within-segment effect =
        (w1 + w0) / 2 * (r1 - r0)

Multiply by 100 to express effects in percentage points.

The two effects reconcile exactly, subject to numerical precision, to the change in the segment's contribution to the portfolio combined ratio.

This decomposition distributes interaction effects symmetrically.

It is descriptive rather than causal.

### Segment prioritization

Assess both:

- Absolute deterioration in underwriting result.
- Contribution to the portfolio combined ratio change.

A segment with a high combined ratio may be less material than a larger segment with a smaller deterioration.

Assess financial materiality, earned premium volume and consistency across periods before recommending action.

## Evidence generation

Run:

    sql/investigations/01_portfolio_profitability.sql

Execute through psql from the repository root after creating private/ia-001.

The investigation exports six analytical evidence files.

## Validation

The SQL investigation checks reporting population completeness, positive segment denominators, monthly and segment aggregation, financial result bridges, premium weights and combined ratio decomposition.

Its inputs have previously been reconciled against independent Python reference calculations.

## Limitations

The dataset is synthetic and is not representative of a real insurer.

Reported incurred losses exclude IBNR and future development.

Calendar-period loss movements may relate to earlier accident years.

The combined ratio does not establish ultimate underwriting profitability.

Expense attribution is restricted to product and province.

Observed financial relationships do not establish causation.

## Status

Financial investigation completed.

The [management report](management-report.md) documents verified findings, financial attribution, prioritized recommendations and analytical limitations.

Underlying claims and underwriting hypotheses will be evaluated through IA-002 and IA-003.
