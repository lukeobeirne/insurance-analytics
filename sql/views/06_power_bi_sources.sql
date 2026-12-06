\set ON_ERROR_STOP on

BEGIN;

-- Reporting interface for the Power BI semantic model.
-- Historical 2022 data supports prior-period comparisons.


-- DIMENSIONS

CREATE VIEW analytics.pbi_dim_year AS

SELECT DISTINCT
    calendar_year AS year

FROM analytics.calendar

WHERE calendar_year BETWEEN 2022 AND 2025;


CREATE VIEW analytics.pbi_dim_month AS

SELECT DISTINCT
    month_start,
    month_end,
    calendar_year AS year,
    calendar_quarter AS quarter,
    calendar_month AS month_number,

    TO_CHAR(month_start, 'Mon') AS month_name,

    TO_CHAR(month_start, 'YYYY-MM')
        AS year_month,

    calendar_year * 100 + calendar_month
        AS year_month_sort

FROM analytics.calendar

WHERE calendar_year BETWEEN 2022 AND 2025;


CREATE VIEW analytics.pbi_dim_product AS

SELECT
    product_id,
    product_code,
    product_name,
    insurance_line

FROM insurance.products;


CREATE VIEW analytics.pbi_dim_region AS

SELECT
    region_id,
    province_code,
    province_name,
    'Canada'::text AS country

FROM insurance.regions;


CREATE VIEW analytics.pbi_dim_broker AS

SELECT
    broker_id,
    broker_code,
    broker_name

FROM insurance.brokers;


CREATE VIEW analytics.pbi_dim_risk AS

SELECT *
FROM (
    VALUES
        ('low', 'Low', 1),
        ('standard', 'Standard', 2),
        ('high', 'High', 3)
) AS risk (
    risk_segment,
    risk_label,
    risk_sort
);


-- FACT TABLES

-- Accounting-period financial profitability.
-- Import additive financial amounts, not precomputed ratios.

CREATE VIEW analytics.pbi_fact_profitability AS

SELECT
    month_start,
    product_id,
    region_id,
    written_premium,
    earned_premium,
    active_days,
    earned_exposure,
    paid_indemnity,
    indemnity_reserve_movement,
    paid_lae,
    lae_reserve_movement,
    incurred_indemnity,
    incurred_lae,
    total_incurred,
    commission_expense,
    underwriting_expense,
    administration_expense,
    total_underwriting_expenses,
    underwriting_result

FROM analytics.v_monthly_profitability;


-- Individual claim positions at fixed final valuation.
-- Use this fact for cause-of-loss and claim detail analysis.

CREATE VIEW analytics.pbi_fact_claims AS

SELECT
    c.*,

    DATE_TRUNC('month', accident_date)::date
        AS accident_month

FROM analytics.v_claims_at_valuation c;


-- Accident-period exposure and reported losses.
-- This fact supplies matched denominators for frequency,
-- severity, pure premium and reported loss ratios.

CREATE VIEW analytics.pbi_fact_underwriting_exposure AS

SELECT *
FROM analytics.v_monthly_underwriting_exposure;


-- Acquisition funnel, attributed to submission month.

CREATE VIEW analytics.pbi_fact_submissions AS

SELECT *
FROM analytics.v_submission_performance;


-- Renewal performance, attributed to prior-term dimensions.
-- Provide matched premium denominators and offer bands.

CREATE VIEW analytics.pbi_fact_renewals AS

WITH source AS (
    SELECT
        r.*,

        CASE
            WHEN offered_count = 1
            THEN prior_initial_premium
        END AS prior_offered_premium,

        CASE
            WHEN renewed_count = 1
            THEN prior_initial_premium
        END AS prior_accepted_premium,

        100 * offer_premium_change
            / NULLIF(prior_initial_premium, 0)
            AS individual_offer_change_pct

    FROM analytics.v_renewal_performance r
)

SELECT
    *,

    CASE
        WHEN individual_offer_change_pct IS NULL
            THEN 'No offer'
        WHEN individual_offer_change_pct < 0
            THEN 'Decrease'
        WHEN individual_offer_change_pct < 5
            THEN '0% to under 5%'
        WHEN individual_offer_change_pct < 10
            THEN '5% to under 10%'
        WHEN individual_offer_change_pct < 15
            THEN '10% to under 15%'
        ELSE '15% or more'
    END AS offer_change_band,

    CASE
        WHEN individual_offer_change_pct IS NULL THEN 6
        WHEN individual_offer_change_pct < 0 THEN 1
        WHEN individual_offer_change_pct < 5 THEN 2
        WHEN individual_offer_change_pct < 10 THEN 3
        WHEN individual_offer_change_pct < 15 THEN 4
        ELSE 5
    END AS offer_change_band_sort

FROM source;


-- Semi-additive policy balances and additive movements.

CREATE VIEW analytics.pbi_fact_policy_movements AS

SELECT *
FROM analytics.v_monthly_policy_movements;


-- Annual active-term denominators.
-- Connect directly to the year dimension, not month.

CREATE VIEW analytics.pbi_fact_annual_activity AS

SELECT *
FROM analytics.v_annual_policy_activity;


COMMENT ON VIEW analytics.pbi_fact_profitability IS
    'Accounting-period financial amounts at month, product and province grain.';

COMMENT ON VIEW analytics.pbi_fact_claims IS
    'Individual reported claims at fixed valuation, attributed to accident month.';

COMMENT ON VIEW analytics.pbi_fact_underwriting_exposure IS
    'Accident-period claims and matched earned exposure, attributed to historical policy-term characteristics.';

COMMENT ON VIEW analytics.pbi_fact_submissions IS
    'Submission-cohort acquisition outcomes at final valuation.';

COMMENT ON VIEW analytics.pbi_fact_renewals IS
    'Renewal opportunities, matched premium change denominators and descriptive offer change bands.';

COMMENT ON VIEW analytics.pbi_fact_policy_movements IS
    'Monthly policy movements and non-additive-over-time in-force snapshots.';

COMMENT ON VIEW analytics.pbi_fact_annual_activity IS
    'Annual active policy-term population and matched cancellation numerator.';


\ir ../validation/08_power_bi_checks.sql

COMMIT;

\echo Power BI reporting views created and validated.
