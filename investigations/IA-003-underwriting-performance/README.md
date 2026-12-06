# IA-003: Underwriting and Distribution Performance

## Business context

IA-001 identified deteriorating commercial property profitability in Alberta and Ontario.

IA-002 identified severity deterioration, large-loss concentration and differences in historical financial development.

IA-003 evaluates acquisition performance, risk selection, distribution and subsequent reported claims experience.

## Management questions

1. Has submission conversion deteriorated after controlling for observation age?
2. How does commercial property acquisition differ across priority provinces?
3. Has the composition of bound risks changed?
4. How does premium per exposure compare with observed indemnity costs?
5. How much variation exists across brokers?
6. Do comparable new business cohorts exhibit deteriorating reported experience?

## Acquisition populations

### Final valuation

All submissions from 2023-2025, with outcomes observed at December 31, 2025.

Recent submissions may remain unresolved.

### Comparable acquisition cohorts

January-September submissions observed 90 days after submission.

Only quotes, decisions and binds occurring by the observation date contribute to the respective funnel measures.

Pending submissions are disclosed separately and excluded from resolved conversion denominators.

The source records are subject to the synthetic generator's treatment of pending submissions and future inceptions.

Bound initial premium is an acquisition-cohort measure rather than accounting-period written premium.

## Comparable subsequent experience

Select new business terms with January-March inceptions in each reporting year.

Observe the first 180 days after inception, shortened by early cancellation where applicable.

Include earned premium and property-year exposure during the observed coverage only.

Include claims occurring during that coverage and reported within 90 days of accident.

Reconstruct financial positions using transactions recorded within 90 days of each accident.

The first-quarter restriction provides a complete observation window for every included accident.

The cohort is linked directly through policy_term_id, rather than by joining unrelated acquisition and experience aggregates.

## Full accident-year experience

Use the validated underwriting exposure view for full-year comparisons.

These records include new business and renewal terms.

Reported claim positions reflect the final valuation and therefore have unequal development maturity.

Full-year and comparable-cohort findings must be presented separately.

## Analytical measures

- Quote rate: quoted submissions divided by submissions.
- Resolved quote conversion: bound divided by resolved quoted submissions.
- Resolved submission conversion: bound divided by resolved submissions.
- Bound risk mix: bound submissions by risk segment divided by total bound submissions within the relevant population.
- Premium per exposure: earned premium divided by earned property-years.
- Reported frequency: reported claim count divided by earned property-years.
- Reported severity: incurred indemnity divided by reported claim count.
- Reported pure premium: incurred indemnity divided by earned property-years.
- Reported loss ratio: incurred indemnity plus LAE divided by earned premium.

All ratios are calculated from aggregated numerators and denominators.

## Broker comparisons

Use a minimum of 100 resolved submissions for illustrative broker conversion rankings.

This is an analytical screening threshold, not a statistical credibility standard.

Broker comparisons are unadjusted for portfolio composition.

The analysis must not infer broker quality from conversion or reported loss ratios alone.

Underwriting expenses are unavailable at broker grain; broker combined ratios are therefore excluded.

## Validation

Independently reconstruct acquisition cohorts and comparable coverage experience from source CSV records.

Reconcile SQL and Python outputs at annual acquisition and individual policy-term grains.

Validate coverage and development boundaries, financial balances, population completeness and funnel identities.

Reconcile full accident-year experience to the previously validated claims analytical layer.

## Reproduction

From the repository root:

    python -m src.validation.underwriting_cohort_reference

Execute using psql:

    sql/investigations/03_underwriting_performance.sql

Six evidence and validation files are generated under private/ia-003.

Grouped exports contain overlapping analytical aggregation levels marked ALL. Do not sum across different levels.

## Supporting implementation

- [Underwriting analytical layer](../../docs/underwriting-performance.md)
- [Investigation SQL](../../sql/investigations/03_underwriting_performance.sql)
- [Independent cohort reference](../../src/validation/underwriting_cohort_reference.py)
- [IA-001 management report](../IA-001-portfolio-profitability/management-report.md)
- [IA-002 management report](../IA-002-claims-experience/management-report.md)

## Limitations

Observed premiums and losses are synthetic and not actuarially calibrated.

Reported loss costs exclude unreported claims and future development.

The comparable coverage population is restricted to first-quarter new business inceptions.

Small broker and risk populations may produce volatile financial outcomes.

Insured values, deductibles and risk characteristics are descriptive indicators.

Historical reported experience cannot establish prospective pricing adequacy or causal underwriting effects.

## Status

Underwriting and distribution investigation completed.

The [management report](management-report.md) documents verified acquisition, risk selection, distribution and subsequent claims experience findings.

Related retention and portfolio growth questions will be investigated through IA-004.
