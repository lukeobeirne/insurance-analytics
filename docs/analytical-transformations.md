# Analytical Transformations

## Purpose

Convert validated relational insurance records into consistent analytical populations for SQL investigations and Power BI reporting.

## Calendar dimension

The calendar begins at the historical source boundary and extends through the latest scheduled policy expiry or valuation date, whichever is later.

Future calendar dates support scheduled policy boundaries but must not be interpreted as observed future experience.

## Monthly earnings

Grain: one policy term per month with observed active coverage.

Coverage begins at inception and ends at the earliest applicable cancellation, scheduled expiry or exclusive valuation boundary.

The SQL transformation:

1. Determines active coverage intervals.
2. Expands policy terms into active calendar months.
3. Calculates active coverage days.
4. Converts active days to property-year exposure.
5. Allocates original premium transactions using cumulative cent rounding.
6. Aggregates premium allocations to the policy-term/month grain.

Cancellation return premium reverses the unearned remainder of original transactions.

Premium must not continue earning after cancellation.

Exposure is stored to 12 decimal places.

## Premium balances

The monthly premium balance view contains portfolio-level written and earned premium, opening unearned premium and closing unearned premium.

Written premium uses transaction booking dates.

Earned premium uses observed coverage and transaction effective periods.

Closing unearned premium equals opening unearned premium plus written premium less earned premium.

Unearned premium is a balance and must not be summed across reporting months.

The complete source expense population establishes the observed monthly reporting spine.

The first historical month starts with zero opening unearned premium because the simulated insurer begins writing business in 2022.

## Independent validation

The Python reference implementation reads the canonical CSV files directly.

It does not use the premium generation allocation functions or PostgreSQL analytical transformations.

Premium allocations use integer-cent arithmetic.

Exposure calculations use scaled integer arithmetic.

The SQL validation compares every policy-term/month record and every monthly portfolio balance against independently calculated reference records.

Additional checks cover calendar completeness, leap years, coverage boundaries, non-negative unearned premium and completed-term premium reconciliation.

## Implementation

- src/validation/monthly_earnings_reference.py
- sql/transformations/01_monthly_earnings.sql
- sql/views/01_premium_balances.sql
- sql/validation/03_earnings_checks.sql

Generate independent reference files:

    python -m src.validation.monthly_earnings_reference

Execute the SQL transformation using psql from the repository root, supplying history_start and valuation_date from the generation manifest.

The transformation and reconciliation run within a single transaction.

Existing derived data is not overwritten.
