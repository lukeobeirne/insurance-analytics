# Underwriting and Distribution Analytical Layer

## Purpose

Support IA-003 and the integrated Power BI report through consistent acquisition, distribution and subsequent claims experience measures.

## Submission performance

View: analytics.v_submission_performance

Grain: one submission.

Submission cohorts are assigned to the original submission date.

The view preserves quote, decision, binding and inception dates separately.

Final outcomes reflect the dataset valuation boundary.

### Funnel definitions

- Submissions: all submission records.
- Quoted: submissions with an observed quote.
- Resolved: submissions with a non-pending outcome.
- Pending: submissions without a final observed outcome.
- Resolved quoted: resolved submissions that received a quote.
- Bound: submissions resulting in an issued new business term.

Quote rate equals quoted submissions divided by all submissions.

Resolved quote-to-bind conversion equals bound submissions divided by resolved quoted submissions.

Resolved submission-to-bind conversion equals bound submissions divided by resolved submissions.

Pending submissions must be disclosed separately when comparing conversion.

Pending outcomes are excluded from resolved conversion denominators.

Quote rate can also be affected by unresolved recent submissions.

Ratios must be recalculated from aggregated additive counts.

### Processing durations

Quote delay: submission date to quote date.

Decision delay: submission date to final decision date.

Bind-to-inception duration: binding date to policy inception.

Average durations include only records with an observed relevant endpoint.

A null duration is not zero.

### Initial premium

Bound initial premium represents the initial annual term premium associated with the issued new business term.

It is not earned premium, net written premium or accounting-period new business production.

When grouped by submission date, it represents bound premium associated with an acquisition cohort.

Production analysis by inception or booking date must use the appropriate source date.

## Underwriting exposure

View: analytics.v_monthly_underwriting_exposure

Grain: month, product, province, broker, risk segment and business type.

Business type distinguishes new business terms from renewal terms.

Exposure and premium are attributed to the historical policy term, including the broker and risk classification applicable to that term.

Claim positions are assigned to the original accident month.

The claims financial position reflects the fixed final valuation.

Exposure and claims are aggregated separately before joining to avoid duplication.

### Additive measures

- Active coverage days.
- Earned property-year exposure.
- Earned premium.
- Reported claim count.
- Reported incurred indemnity.
- Reported incurred LAE.
- Large-loss count.
- Large-loss indemnity.

### Derived analytical measures

Premium per exposure equals earned premium divided by earned property-year exposure.

Reported frequency equals claim count divided by earned exposure.

Reported severity equals incurred indemnity divided by reported claim count.

Reported pure premium equals incurred indemnity divided by earned exposure.

Reported accident-period loss ratio equals incurred indemnity plus LAE divided by earned premium.

These measures must be recalculated at the selected reporting grain.

## Broker performance limitations

Broker comparisons must account for product, province, risk composition, business type, portfolio size and claims development maturity.

Broker attribution identifies the historical distribution relationship. It does not establish responsibility for individual claims.

The observed portfolio loss ratio is not a prospective indication of pricing adequacy.

Underwriting expenses are unavailable at broker and risk-segment grain.

Do not calculate broker combined ratios or full underwriting profit using duplicated or arbitrarily allocated expenses.

Submission cohorts and accident-period exposure are different analytical populations.

Their aggregate records must not be joined directly to infer subsequent acquisition-cohort performance.

Specific acquisition-cohort comparisons require explicit policy-term linkage and consistent observation windows.

## Validation

The Python reference reconstructs submission records from original source files.

Monthly underwriting experience is independently aggregated from previously reconciled earnings and claim position reference exports.

PostgreSQL compares every output record against the Python reference in both directions.

Additional checks verify funnel identities, new business totals, analytical grains, financial balances and reconciliation to the claims analytical layer.

## Reproduction

From the repository root:

    python -m src.validation.underwriting_reference

Execute with psql:

    sql/views/04_underwriting_performance.sql

The underlying source, earnings and claims validation outputs must already exist.

Generated validation exports remain excluded from Git.
