\set ON_ERROR_STOP on

BEGIN;

CREATE VIEW analytics.v_monthly_profitability AS

WITH written AS (
    SELECT
        DATE_TRUNC('month', tx.booking_date)::date AS month_start,
        p.product_id,
        t.region_id,
        SUM(tx.written_premium_amount) AS written_premium
    FROM insurance.premium_transactions tx
    JOIN insurance.policy_terms t
      ON t.policy_term_id = tx.policy_term_id
    JOIN insurance.policies p
      ON p.policy_id = t.policy_id
    GROUP BY 1, 2, 3
),

earnings AS (
    SELECT
        e.month_start,
        p.product_id,
        t.region_id,
        SUM(e.earned_premium) AS earned_premium,
        SUM(e.active_days) AS active_days,
        SUM(e.earned_exposure) AS earned_exposure
    FROM analytics.monthly_earnings e
    JOIN insurance.policy_terms t
      ON t.policy_term_id = e.policy_term_id
    JOIN insurance.policies p
      ON p.policy_id = t.policy_id
    GROUP BY 1, 2, 3
),

claim_financials AS (
    SELECT
        DATE_TRUNC('month', tx.transaction_date)::date AS month_start,
        p.product_id,
        t.region_id,

        SUM(tx.amount) FILTER (
            WHERE tx.transaction_type = 'indemnity_payment'
        ) AS paid_indemnity,

        SUM(tx.amount) FILTER (
            WHERE tx.transaction_type = 'indemnity_reserve_change'
        ) AS indemnity_reserve_movement,

        SUM(tx.amount) FILTER (
            WHERE tx.transaction_type = 'lae_payment'
        ) AS paid_lae,

        SUM(tx.amount) FILTER (
            WHERE tx.transaction_type = 'lae_reserve_change'
        ) AS lae_reserve_movement

    FROM insurance.claim_transactions tx
    JOIN insurance.claims c
      ON c.claim_id = tx.claim_id
    JOIN insurance.policy_terms t
      ON t.policy_term_id = c.policy_term_id
    JOIN insurance.policies p
      ON p.policy_id = t.policy_id
    GROUP BY 1, 2, 3
),

expenses AS (
    SELECT
        month_start,
        product_id,
        region_id,

        SUM(amount) FILTER (
            WHERE expense_category = 'commission'
        ) AS commission_expense,

        SUM(amount) FILTER (
            WHERE expense_category = 'underwriting'
        ) AS underwriting_expense,

        SUM(amount) FILTER (
            WHERE expense_category = 'administration'
        ) AS administration_expense

    FROM insurance.expenses
    GROUP BY 1, 2, 3
),

segment_keys AS (
    SELECT month_start, product_id, region_id FROM written
    UNION
    SELECT month_start, product_id, region_id FROM earnings
    UNION
    SELECT month_start, product_id, region_id FROM claim_financials
    UNION
    SELECT month_start, product_id, region_id FROM expenses
),

financials AS (
    SELECT
        k.month_start,
        k.product_id,
        k.region_id,

        COALESCE(w.written_premium, 0) AS written_premium,
        COALESCE(e.earned_premium, 0) AS earned_premium,
        COALESCE(e.active_days, 0) AS active_days,
        COALESCE(e.earned_exposure, 0) AS earned_exposure,

        COALESCE(c.paid_indemnity, 0) AS paid_indemnity,
        COALESCE(c.indemnity_reserve_movement, 0)
            AS indemnity_reserve_movement,

        COALESCE(c.paid_lae, 0) AS paid_lae,
        COALESCE(c.lae_reserve_movement, 0)
            AS lae_reserve_movement,

        COALESCE(x.commission_expense, 0)
            AS commission_expense,

        COALESCE(x.underwriting_expense, 0)
            AS underwriting_expense,

        COALESCE(x.administration_expense, 0)
            AS administration_expense

    FROM segment_keys k
    LEFT JOIN written w
        USING (month_start, product_id, region_id)
    LEFT JOIN earnings e
        USING (month_start, product_id, region_id)
    LEFT JOIN claim_financials c
        USING (month_start, product_id, region_id)
    LEFT JOIN expenses x
        USING (month_start, product_id, region_id)
),

incurred AS (
    SELECT
        *,
        paid_indemnity + indemnity_reserve_movement
            AS incurred_indemnity,
        paid_lae + lae_reserve_movement
            AS incurred_lae,

        commission_expense
            + underwriting_expense
            + administration_expense
            AS total_underwriting_expenses

    FROM financials
),

results AS (
    SELECT
        *,
        incurred_indemnity + incurred_lae
            AS total_incurred,

        earned_premium
            - incurred_indemnity
            - incurred_lae
            - total_underwriting_expenses
            AS underwriting_result

    FROM incurred
)

SELECT
    *,
    total_incurred / NULLIF(earned_premium, 0)
        AS reported_loss_ratio,

    total_underwriting_expenses / NULLIF(earned_premium, 0)
        AS expense_ratio,

    (total_incurred + total_underwriting_expenses)
        / NULLIF(earned_premium, 0)
        AS reported_combined_ratio,

    underwriting_result / NULLIF(earned_premium, 0)
        AS underwriting_margin

FROM results;

COMMENT ON VIEW analytics.v_monthly_profitability IS
    'Direct reported-basis financial performance by accounting month, product and province. Ratios must be recalculated from aggregated components.';

\ir ../validation/04_profitability_checks.sql

COMMIT;

\echo Portfolio profitability view created and reconciled.
