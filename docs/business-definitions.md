# Business Definitions

## Purpose

This document is the authoritative specification for business metrics used in SQL, Python, Excel, Power BI and management reports.

Changes to definitions require corresponding updates to implementations and validation.

## Reporting conventions

- Currency: CAD.
- Direct insurance basis before reinsurance.
- Reporting periods: calendar months and calendar years unless specified otherwise.
- Final valuation date: December 31, 2025.
- Policy coverage intervals: inclusive start and exclusive end.
- Valuation dates: inclusive through the end of the stated date.
- Financial values exclude premium taxes.
- Missing information must not be silently converted to zero.
- Ratios with zero denominators return null.
- Aggregate ratios use aggregated numerators and denominators.

## Premium and exposure

### Written premium

Sum of signed written premium transactions booked during the reporting period.

Include issuance, endorsements and cancellation return premium.

Written premium is not equivalent to premium collected.

### Earned premium

Signed premium allocated to the portion of each transaction's effective period occurring within the reporting period.

For each premium transaction:

    Allocated premium = Transaction amount
                        * Eligible days / Effective period days

Use daily pro-rata earning with cumulative rounding to cents using the half-up convention. Interval earnings equal the difference between rounded cumulative earnings at the interval boundaries.

For cancellation credits, reverse the remaining earning schedule of the original transactions. Do not independently prorate the aggregate cancellation credit, as this may introduce residual earning after coverage terminates.

Allocate rounding residuals so full-period earnings reconcile exactly to each transaction amount.

Historical earnings include transactions known at the applicable valuation date.

### Unearned premium

Cumulative written premium through the valuation date less cumulative earned premium through that date.

Opening unearned premium must be retained in period reconciliations.

    Closing unearned premium =
        Opening unearned premium
        + Period written premium
        - Period earned premium

### Earned exposure

One property insured for one complete calendar year represents one property-year.

For partial periods:

    Earned exposure = Active coverage days
                      / Number of days in the calendar year

Calculate separately for each calendar year.

Use 366 days for leap years and 365 otherwise.

Exposure ends when coverage terminates.

Earned exposure is not insured value.

### In-force policies

Distinct policies with an active policy term on a specified snapshot date.

This is a point-in-time measure.

Do not sum monthly in-force counts to obtain annual in-force policies.

## Claims accounting

### Paid indemnity losses

Sum of indemnity payment transactions within the relevant financial population and reporting period.

### Outstanding indemnity case reserves

Cumulative signed indemnity reserve changes through the valuation date.

This is a balance, not a period flow.

### Reported incurred indemnity losses

At a valuation date:

    Cumulative paid indemnity
    + Outstanding indemnity case reserves

This excludes unreported claims and future development.

### Calendar-period incurred indemnity losses

    Indemnity payments during period
    + Closing indemnity case reserves
    - Opening indemnity case reserves

Equivalent to indemnity payments plus reserve movements occurring during the period.

Use accounting transaction dates.

Include movements relating to earlier accident years.

### Accident-period reported incurred indemnity losses

Cumulative paid indemnity plus outstanding indemnity case reserves for claims occurring within the accident period and reported by the valuation date.

Use compatible accident-period exposure when calculating frequency, severity and pure premium.

### Loss adjustment expenses

LAE represents claim handling expenses.

Calendar-period incurred LAE:

    LAE payments during period
    + Closing LAE case reserves
    - Opening LAE case reserves

LAE must not be counted again as underwriting expense.

### Underwriting expenses

Sum of allocated commission, underwriting and administration expenses recognized during the reporting period.

The supported attribution grain is month, product and province.

## Portfolio profitability

All profitability metrics are reported-basis measures because IBNR is excluded.

Use consistent calendar-period financial populations.

### Reported-basis loss ratio

    (Calendar-period incurred indemnity + Incurred LAE)
    / Earned premium

Includes claim adjustment expenses.

### Expense ratio

    Underwriting expenses / Earned premium

The project uses a common earned-premium denominator for analytical consistency.

Other reporting conventions may use written premium as the expense ratio denominator.

Do not compare ratios across conventions without adjustment.

### Reported-basis combined ratio

    Reported-basis loss ratio + Expense ratio

Below 100% indicates a positive reported-basis underwriting result under the defined methodology.

It does not establish ultimate profitability.

### Reported-basis underwriting result

    Earned premium
    - Calendar-period incurred indemnity
    - Incurred LAE
    - Underwriting expenses

Excludes investment income, reinsurance, IBNR and taxation.

### Underwriting margin

    Reported-basis underwriting result / Earned premium

Calculate only for dimensions with supported expense attribution.

## Claims experience

Use accident-period cohorts and explicit valuation dates.

### Reported claim count

Distinct claims occurring during the accident period and reported by the valuation date.

Count each claim once regardless of its transaction count.

Include reported claims with zero indemnity.

### Reported claim frequency

    Reported claim count / Earned exposure

Express as claims per property-year or claims per 100 property-years.

### Reported average claim severity

    Accident-period reported incurred indemnity
    / Reported claim count

LAE is excluded from this definition.

### Reported pure premium

    Accident-period reported incurred indemnity
    / Earned exposure

When denominators are valid:

    Pure premium = Frequency * Severity

All three calculations must use identical populations and valuation dates.

### Large-loss contribution

    Reported incurred indemnity from large claims
    / Total reported incurred indemnity

The large-loss threshold must be specified for each analysis.

Threshold comparisons use cumulative incurred indemnity at the relevant valuation date.

### Reporting delay

    Report date - Accident date

Measured in calendar days.

### Settlement duration

    Closure date - Report date

Measured in calendar days for closed claims only.

Open claims must not be assigned zero settlement duration.

Closed-claim analysis may be affected by selection bias.

### Observed claims development

Track cumulative paid and reported incurred amounts by accident cohort and development period.

Compare equivalent development ages where appropriate.

Do not treat observed development as an estimate of ultimate losses.

## Underwriting acquisition

Use submission-date cohorts with outcomes known at the specified valuation date.

### Submission count

Distinct new business underwriting submissions.

### Quoted submission count

Distinct submissions with a quote date on or before valuation.

### Bound submission count

Distinct submissions with a bind date on or before valuation.

### Submission-to-quote conversion

    Quoted submissions / All submissions

### Quote-to-bind conversion

The standard unrestricted denominator is all quoted submissions.

    Bound submissions / Quoted submissions

The resolved conversion measure used in IA-003 and
the Power BI report is:

    Bound submissions / Resolved quoted submissions

### Submission-to-bind conversion

The standard unrestricted denominator is all submissions.

    Bound submissions / All submissions

The resolved conversion measure used in IA-003 and
the Power BI report is:

    Bound submissions / Resolved submissions

A resolved submission has a non-pending outcome at
the applicable observation date.

Pending submissions are excluded from resolved conversion
denominators, but remain in submission counts and quote-rate
denominators.

Report pending volumes and cohort maturity alongside
conversion rates. Identify the denominator convention
when comparing results.

### New business policy count

Distinct policies with an initial policy term beginning during the reporting period.

A bound submission and an incepted policy may belong to different reporting periods.

### New business written premium

Written premium movements during the reporting period associated with new business terms.

Distinguish this from initial premium on policies incepting during the period.

## Retention and growth

### Renewal opportunity

A policy term reaching scheduled expiry without prior cancellation.

The opportunity belongs to the reporting period containing its renewal due date.

### Gross resolved renewal retention

    Renewed opportunities
    / (Renewed + Customer nonrenewal + Insurer nonrenewal)

Include only opportunities due during the reporting period and resolved by valuation.

Pending opportunities are excluded from the denominator and disclosed separately.

### Offered renewal acceptance

    Renewed opportunities / Resolved offered renewals

Insurer nonrenewals without offers are excluded.

This measure is distinct from gross resolved retention.

### Cancellation count

Distinct policy terms terminating before scheduled expiry during the reporting period.

Scheduled expiries and nonrenewals are not cancellations.

### Period cancellation rate

    Distinct terms cancelled during period
    / Distinct terms active at any time during period

This is a period-specific cancellation incidence measure.

Use compatible populations when comparing periods.

### Renewal premium change

    (Initial renewed term premium - Initial prior term premium)
    / Initial prior term premium

Compare like-for-like annual term premiums.

Changes may reflect coverage, insured value, deductible or risk changes.

Do not interpret premium change as a pure rate change.

### Policy growth

    (Closing in-force policies - Opening in-force policies)
    / Opening in-force policies

### Premium growth

    (Current-period premium - Prior-period premium)
    / Prior-period premium

State whether the calculation uses written or earned premium.

### Exposure growth

    (Current-period earned exposure - Prior-period earned exposure)
    / Prior-period earned exposure

Compare equivalent reporting durations.

## Aggregation and interpretation

### Weighted ratios

    Portfolio loss ratio =
        Sum of eligible losses / Sum of eligible earned premium

Do not average segment loss ratios without appropriate weighting.

The same principle applies to other ratio metrics.

### Percentage-point change

The arithmetic difference between two percentage measures.

A loss ratio increasing from 60% to 65% increases by five percentage points.

### Frequency-severity decomposition

For exposure E, frequency F and severity S:

    Reported losses = E * F * S

A sequential decomposition from period 0 to period 1:

    Exposure effect = (E1 - E0) * F0 * S0
    Frequency effect = E1 * (F1 - F0) * S0
    Severity effect = E1 * F1 * (S1 - S0)

The effects reconcile to the change in reported losses.

The chosen ordering affects attribution of interaction effects.

The decomposition is descriptive, not causal.

## Presentation and precision

- Preserve calculation precision until presentation.
- Reconcile financial amounts to cents.
- Display percentages using consistent formatting.
- Distinguish percentages from percentage points.
- Do not display undefined ratios as zero.
- Identify low-volume segments.
- Do not use unqualified ultimate profitability terminology.
- Do not infer causation from descriptive relationships.

## Validation requirements

Validate important metrics using:

- Independent SQL and Python calculations.
- Manually calculable test fixtures.
- Opening-to-closing balance reconciliations.
- Segment-to-portfolio reconciliations where additive.
- Zero-denominator cases.
- Historical valuation cutoffs.
- Cancellation and leap-year boundary cases.
- Join cardinality checks.
- Weighted ratio verification.
- Representative Power BI filter contexts.
