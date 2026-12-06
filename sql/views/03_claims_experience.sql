\set ON_ERROR_STOP on

BEGIN;

-- Fixed valuation snapshot. Financial balances are
-- reconstructed from observed historical movements.

CREATE VIEW analytics.v_claims_at_valuation AS

WITH ledger AS (
    SELECT
        claim_id,

        COALESCE(SUM(amount) FILTER (
            WHERE transaction_type = 'indemnity_payment'
        ), 0) AS paid_indemnity,

        COALESCE(SUM(amount) FILTER (
            WHERE transaction_type = 'indemnity_reserve_change'
        ), 0) AS indemnity_case_reserve,

        COALESCE(SUM(amount) FILTER (
            WHERE transaction_type = 'lae_payment'
        ), 0) AS paid_lae,

        COALESCE(SUM(amount) FILTER (
            WHERE transaction_type = 'lae_reserve_change'
        ), 0) AS lae_case_reserve

    FROM insurance.claim_transactions

    WHERE transaction_date <= :'valuation_date'::date

    GROUP BY claim_id
),

positions AS (
    SELECT
        c.claim_id,
        c.policy_term_id,
        p.product_id,
        t.region_id,
        t.broker_id,
        t.risk_segment,
        c.accident_date,
        c.report_date,

        CASE
            WHEN c.closure_date <= :'valuation_date'::date
            THEN c.closure_date
        END AS closure_date,

        c.cause_of_loss,

        :'valuation_date'::date AS valuation_date,

        COALESCE(l.paid_indemnity, 0)
            AS paid_indemnity,

        COALESCE(l.indemnity_case_reserve, 0)
            AS indemnity_case_reserve,

        COALESCE(l.paid_lae, 0)
            AS paid_lae,

        COALESCE(l.lae_case_reserve, 0)
            AS lae_case_reserve

    FROM insurance.claims c

    JOIN insurance.policy_terms t
      ON t.policy_term_id = c.policy_term_id

    JOIN insurance.policies p
      ON p.policy_id = t.policy_id

    LEFT JOIN ledger l
      ON l.claim_id = c.claim_id

    WHERE c.report_date <= :'valuation_date'::date
)

SELECT
    *,

    paid_indemnity + indemnity_case_reserve
        AS incurred_indemnity,

    paid_lae + lae_case_reserve
        AS incurred_lae,

    report_date - accident_date
        AS reporting_delay_days,

    closure_date - report_date
        AS settlement_days,

    paid_indemnity + indemnity_case_reserve >= 100000.00
        AS is_large_loss

FROM positions;


COMMENT ON VIEW analytics.v_claims_at_valuation IS
    'One row per reported claim at fixed valuation. Financial balances are cumulative paid and outstanding case reserves. Excludes IBNR.';


-- Aggregate claims and exposure separately.
-- Do not join individual claims directly to monthly earnings.

CREATE VIEW analytics.v_monthly_claims_experience AS

WITH exposure AS (
    SELECT
        e.month_start,
        p.product_id,
        t.region_id,
        t.risk_segment,

        SUM(e.active_days) AS active_days,
        SUM(e.earned_exposure) AS earned_exposure,
        SUM(e.earned_premium) AS earned_premium

    FROM analytics.monthly_earnings e

    JOIN insurance.policy_terms t
      ON t.policy_term_id = e.policy_term_id

    JOIN insurance.policies p
      ON p.policy_id = t.policy_id

    GROUP BY 1, 2, 3, 4
),

claims AS (
    SELECT
        DATE_TRUNC('month', accident_date)::date
            AS month_start,

        product_id,
        region_id,
        risk_segment,

        COUNT(*) AS claim_count,

        COUNT(*) FILTER (
            WHERE closure_date IS NOT NULL
        ) AS closed_claim_count,

        COUNT(*) FILTER (
            WHERE closure_date IS NULL
        ) AS open_claim_count,

        COUNT(*) FILTER (
            WHERE incurred_indemnity = 0
        ) AS zero_indemnity_claim_count,

        COUNT(*) FILTER (
            WHERE is_large_loss
        ) AS large_loss_count,

        SUM(incurred_indemnity) FILTER (
            WHERE is_large_loss
        ) AS large_loss_indemnity,

        SUM(paid_indemnity) AS paid_indemnity,
        SUM(indemnity_case_reserve) AS indemnity_case_reserve,

        SUM(paid_lae) AS paid_lae,
        SUM(lae_case_reserve) AS lae_case_reserve,

        SUM(incurred_indemnity) AS incurred_indemnity,
        SUM(incurred_lae) AS incurred_lae,

        SUM(reporting_delay_days)
            AS reporting_delay_days_total,

        SUM(settlement_days)
            AS settlement_days_total

    FROM analytics.v_claims_at_valuation

    GROUP BY 1, 2, 3, 4
),

combined AS (
    SELECT
        month_start,
        product_id,
        region_id,
        risk_segment,

        COALESCE(e.active_days, 0)
            AS active_days,

        COALESCE(e.earned_exposure, 0)
            AS earned_exposure,

        COALESCE(e.earned_premium, 0)
            AS earned_premium,

        COALESCE(c.claim_count, 0)
            AS claim_count,

        COALESCE(c.closed_claim_count, 0)
            AS closed_claim_count,

        COALESCE(c.open_claim_count, 0)
            AS open_claim_count,

        COALESCE(c.zero_indemnity_claim_count, 0)
            AS zero_indemnity_claim_count,

        COALESCE(c.large_loss_count, 0)
            AS large_loss_count,

        COALESCE(c.large_loss_indemnity, 0)
            AS large_loss_indemnity,

        COALESCE(c.paid_indemnity, 0)
            AS paid_indemnity,

        COALESCE(c.indemnity_case_reserve, 0)
            AS indemnity_case_reserve,

        COALESCE(c.paid_lae, 0)
            AS paid_lae,

        COALESCE(c.lae_case_reserve, 0)
            AS lae_case_reserve,

        COALESCE(c.incurred_indemnity, 0)
            AS incurred_indemnity,

        COALESCE(c.incurred_lae, 0)
            AS incurred_lae,

        COALESCE(c.reporting_delay_days_total, 0)
            AS reporting_delay_days_total,

        COALESCE(c.settlement_days_total, 0)
            AS settlement_days_total

    FROM exposure e

    FULL JOIN claims c
        USING (
            month_start,
            product_id,
            region_id,
            risk_segment
        )
)

SELECT
    *,

    claim_count / NULLIF(earned_exposure, 0)
        AS reported_claim_frequency,

    incurred_indemnity / NULLIF(claim_count, 0)
        AS reported_claim_severity,

    incurred_indemnity / NULLIF(earned_exposure, 0)
        AS reported_pure_premium,

    (incurred_indemnity + incurred_lae)
        / NULLIF(earned_premium, 0)
        AS accident_period_reported_loss_ratio,

    large_loss_indemnity / NULLIF(incurred_indemnity, 0)
        AS large_loss_share,

    reporting_delay_days_total::numeric
        / NULLIF(claim_count, 0)
        AS average_reporting_delay_days,

    settlement_days_total::numeric
        / NULLIF(closed_claim_count, 0)
        AS average_closed_claim_settlement_days

FROM combined;


COMMENT ON VIEW analytics.v_monthly_claims_experience IS
    'Accident-month reported claims experience by product, province and risk segment at fixed valuation. Ratios require recalculation after aggregation.';


\ir ../validation/05_claims_experience_checks.sql

COMMIT;

\echo Claims experience views created and reconciled.
