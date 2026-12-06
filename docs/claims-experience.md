# Claims Experience Analytical Layer

## Purpose

Support IA-002, subsequent underwriting investigations and the integrated Power BI report through consistent claims financial and exposure measures.

## Claim-level view

analytics.v_claims_at_valuation

Grain: one reported claim.

Financial balances include cumulative indemnity payments, outstanding indemnity case reserves, cumulative LAE payments and outstanding LAE case reserves.

The claim is attributed to the historical policy term covering the accident date.

Product, province, broker and risk segment reflect the historical insured exposure.

Closure status reflects the fixed valuation date.

## Monthly experience view

analytics.v_monthly_claims_experience

Grain: accident month, product, province and risk segment.

Exposure and claim positions are aggregated independently before joining.

This prevents exposure duplication when a policy term has multiple claims.

Exposure-only populations remain available, including populations with no reported claims.

## Measures

Claim count includes all reported claims, including zero-indemnity claims.

Reported frequency equals claim count divided by earned property-year exposure.

Reported severity equals incurred indemnity divided by reported claim count.

Reported pure premium equals incurred indemnity divided by earned property-year exposure.

The accident-period reported loss ratio includes indemnity and LAE divided by earned premium.

Ratios must be recalculated from additive measures after aggregation.

Undefined denominators return null.

## Large losses

A large loss is defined as a claim with reported incurred indemnity of at least CAD 100,000 at the selected valuation.

The threshold is a project-specific analytical convention rather than an industry standard.

Large-loss classification may change as individual claims develop.

Large-loss share equals reported large-loss indemnity divided by total reported incurred indemnity.

## Processing durations

Reporting delay is the number of days between accident and reporting.

Settlement duration is the number of days between reporting and closure.

Average settlement duration includes closed claims only.

Open claims are excluded from this average, creating potential selection bias when comparing immature accident cohorts.

## Reporting basis and maturity

The monthly profitability view measures claim financial movements by accounting month.

The monthly claims experience view instead assigns cumulative reported claim positions to accident month.

These measures answer different business questions and must not be interchanged.

Recent accident cohorts have had less time to report and develop.

Comparisons at the common final valuation must disclose unequal maturity.

IA-002 will supplement these comparisons with consistent development-age analysis.

Reported positions exclude unreported claims and IBNR. They are not estimates of ultimate loss.

## Validation

The independent Python reference reads original claim and transaction CSV files, historical policy attributes and the previously reconciled monthly earnings reference.

It reconstructs claim positions and aggregates monthly experience using Decimal arithmetic.

PostgreSQL compares every claim-level record and monthly additive measure against the Python reference in both directions.

Additional controls verify population completeness, analytical grain, financial balances, exposure totals and ratio identities.

## Implementation

- sql/views/03_claims_experience.sql
- sql/validation/05_claims_experience_checks.sql
- src/validation/claims_experience_reference.py

Generate the independent reference before executing the SQL view script.

Supply valuation_date through the psql variable interface using the generation configuration.

All analytical reference exports remain under private and are excluded from Git.
