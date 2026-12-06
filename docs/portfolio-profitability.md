# Portfolio Profitability Analytical Layer

## Purpose

Provide a consistent financial reporting foundation for IA-001 and the integrated Power BI report.

## View

analytics.v_monthly_profitability

## Grain

One record per accounting month, product and province.

The view includes the historical year 2022 and reporting years 2023-2025.

The formal management investigation covers 2023-2025 unless otherwise stated.

## Financial basis

All financial amounts are in CAD and represent direct insurance before reinsurance.

Claim financial movements are attributed using transaction accounting dates, not accident dates.

Calendar-period incurred amounts include development on claims from earlier accident periods.

The loss ratio includes indemnity and loss adjustment expenses.

Profitability measures are reported-basis measures because IBNR is excluded.

## Analytical construction

Written premium, monthly earnings, claims financial movements and underwriting expenses are aggregated independently before joining.

A union of observed reporting keys prevents financial records from disappearing when another financial fact has no corresponding records.

Absent movements within a complete reporting population contribute zero.

Missing source data must not be treated as a legitimate absence of financial activity.

## Additive measures

- Written premium.
- Earned premium.
- Active coverage days.
- Earned exposure.
- Paid indemnity.
- Indemnity reserve movements.
- Paid LAE.
- LAE reserve movements.
- Incurred indemnity.
- Incurred LAE.
- Total incurred losses and LAE.
- Commission expenses.
- Underwriting expenses.
- Administration expenses.
- Total underwriting expenses.
- Reported-basis underwriting result.

Reserve movements are period flows, not outstanding reserve balances.

## Non-additive measures

- Reported-basis loss ratio.
- Expense ratio.
- Reported-basis combined ratio.
- Underwriting margin.

Ratios must be recalculated from aggregated financial components when changing reporting grain.

Do not sum or directly average monthly or segment ratios.

Undefined ratios remain null.

## Attribution limitations

Full underwriting profitability is supported by month, product and province.

Expenses are not allocated to individual brokers, risk segments or policies.

Broker and risk-segment analysis must not reuse the full expense totals at unsupported grains.

Accident-period claim frequency and severity are provided through a separate analytical layer.

## Validation

The independent Python reference aggregates the original CSV financial movements and previously reconciled monthly earnings.

SQL validation compares every additive measure in both directions at the reporting grain.

Additional checks verify reporting population, uniqueness, source financial totals, zero-denominator behaviour and financial ratio identities.

The view is committed only after all checks pass.

## Implementation

- sql/views/02_portfolio_profitability.sql
- sql/validation/04_profitability_checks.sql
- src/validation/portfolio_reference.py
