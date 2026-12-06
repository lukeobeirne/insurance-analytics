# IA-004: Policy Retention and Portfolio Growth

## Business context

The previous investigations identified significant portfolio growth alongside deteriorating reported underwriting profitability in 2025.

IA-004 examines whether renewal retention, customer nonrenewal, insurer nonrenewal, early cancellation and premium changes create additional portfolio management concerns.

## Management questions

1. How has policy retention changed?
2. Is deterioration attributable to customer or insurer nonrenewal?
3. Which products, provinces and risk populations warrant attention?
4. How does renewal offer acceptance vary across premium change bands?
5. What proportion of portfolio growth reflects new business and retained policies?
6. Are cancellations increasing, and which recorded reasons are most prevalent?
7. Is premium growth translating into sustainable portfolio growth?

## Analytical population

Reporting years: 2023-2025.

Valuation date: December 31, 2025.

The historical 2022 population supports opening balances and year-over-year growth calculations.

Renewal opportunities are attributed to the prior policy term and scheduled renewal due date.

Retention measures relate to policies rather than distinct customers.

## Retention and nonrenewal

Policy retention equals renewed opportunities divided by resolved renewal opportunities.

Customer and insurer nonrenewal rates use the same resolved denominator.

The three rates sum to 100%.

Pending opportunities remain separately disclosed.

The change in retention reconciles to the negative sum of changes in customer and insurer nonrenewal rates.

## Retention materiality

Evaluate both retention percentage-point changes and resolved opportunity volumes.

Calculate the descriptive renewal difference at the prior retention rate:

    Observed current renewed opportunities
    - Current resolved opportunities * Prior retention rate

A negative value indicates fewer observed renewals than would have occurred if the prior retention rate had applied to the current resolved volume.

This is a descriptive benchmark, not a causal estimate of recoverable policies.

## Renewal premium changes

Compare offered or accepted renewal premium with prior initial term premium.

Portfolio-level premium changes use matched premium-weighted numerators and denominators.

Offer acceptance analysis uses individual offered premium changes grouped into five illustrative bands:

- Premium decreases.
- Zero to less than 5%.
- 5% to less than 10%.
- 10% to less than 15%.
- 15% or more.

Acceptance equals renewed opportunities divided by resolved offered opportunities.

Pending offers are disclosed separately.

Premium changes may reflect insured value changes, risk characteristics and pricing assumptions.

Differences in acceptance between premium change bands do not establish price elasticity or causal pricing effects.

## Portfolio growth

The annual movement bridge is:

    Opening in-force
    + New business
    + Renewal terms
    - Cancellations
    - Scheduled expirations
    = Closing in-force

At portfolio level, renewal terms replace expiring terms.

The simplified portfolio bridge is:

    Opening in-force
    + New business
    - Early cancellations
    - Customer nonrenewals
    - Insurer nonrenewals
    - Pending expired opportunities
    = Closing in-force

Pending expired opportunities are not classified as definitive nonrenewals.

The simplified bridge depends on the dataset's policy lifecycle rules and is validated at portfolio level.

Compare in-force growth with written premium, earned premium and earned exposure growth.

In-force snapshots are not additive across time.

## Cancellation analysis

Annual cancellation rates use distinct policy terms active during the year as the denominator.

January 1 cancellations with no active coverage during the year are separately disclosed.

Cancellation reason distributions include all recorded cancellation events.

Term duration before cancellation is measured from the inception of the affected policy term, not original customer acquisition.

## Broker screening

Broker comparisons use historical prior-term attribution.

The screening population requires at least 100 resolved renewal opportunities in both comparison years.

This threshold is illustrative and does not establish statistical credibility.

Unadjusted broker differences may reflect portfolio composition and must not be interpreted as causal broker performance.

## Validation

The investigation uses independently reconciled renewal, growth and cancellation analytical views.

Additional SQL controls reconcile:

- Annual reporting populations.
- Renewal outcome identities.
- Segment and portfolio aggregations.
- Retention change attribution.
- Renewal offer populations and denominators.
- Annual policy movement bridges.
- Renewal outcomes to portfolio growth.
- Cancellation denominators and reason populations.

## Reproduction

Execute through psql from the repository root:

    sql/investigations/04_retention_and_growth.sql

Create private/ia-004 before executing.

Seven analytical evidence files are exported.

Grouped exports contain overlapping aggregation levels marked ALL. These levels must not be summed together.

## Supporting implementation

- [Retention and growth analytical layer](../../docs/retention-and-growth.md)
- [Investigation SQL](../../sql/investigations/04_retention_and_growth.sql)
- [Independent retention reference](../../src/validation/retention_reference.py)
- [IA-001 management report](../IA-001-portfolio-profitability/management-report.md)
- [IA-002 management report](../IA-002-claims-experience/management-report.md)
- [IA-003 management report](../IA-003-underwriting-performance/management-report.md)

## Limitations

All records describe a fictional insurer.

Retention and pricing relationships are influenced by synthetic generation assumptions.

Premium changes are not pure rate changes.

Observed acceptance relationships do not establish price elasticity.

Policy retention differs from customer retention.

Pending outcomes introduce uncertainty near the valuation boundary.

Unadjusted segment and broker comparisons may be affected by differences in portfolio composition.

Retention and premium growth do not independently establish profitability or sustainable growth.

## Status

Retention and portfolio growth investigation completed.

The [management report](management-report.md) documents verified retention, nonrenewal, premium change, cancellation and portfolio growth findings.

All four core analytical investigations are complete.
