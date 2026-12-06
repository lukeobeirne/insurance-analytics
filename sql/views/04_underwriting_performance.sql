\set ON_ERROR_STOP on

BEGIN;

-- One row per submission, attributed by submission date.

CREATE VIEW analytics.v_submission_performance AS

SELECT
    s.submission_id,
    s.submission_date,

    DATE_TRUNC('month', s.submission_date)::date
        AS submission_month,

    s.product_id,
    s.region_id,
    s.broker_id,
    s.risk_segment,
    s.quote_date,
    s.bind_date,
    s.decision_date,
    s.final_outcome,
    s.quoted_premium,
    s.bound_policy_term_id,

    t.inception_date AS bound_inception_date,

    t.initial_term_premium AS bound_initial_premium,

    t.insured_value AS bound_insured_value,

    t.deductible AS bound_deductible,

    1 AS submission_count,

    (s.quote_date IS NOT NULL)::integer
        AS quoted_count,

    (s.final_outcome <> 'pending')::integer
        AS resolved_count,

    (s.final_outcome = 'pending')::integer
        AS pending_count,

    (
        s.final_outcome <> 'pending'
        AND s.quote_date IS NOT NULL
    )::integer AS resolved_quoted_count,

    (s.final_outcome = 'bound')::integer
        AS bound_count,

    (s.final_outcome = 'declined')::integer
        AS declined_count,

    (s.final_outcome = 'withdrawn')::integer
        AS withdrawn_count,

    (s.final_outcome = 'expired')::integer
        AS expired_count,

    s.quote_date - s.submission_date
        AS quote_delay_days,

    s.decision_date - s.submission_date
        AS decision_delay_days,

    t.inception_date - s.bind_date
        AS bind_to_inception_days

FROM insurance.submissions s

LEFT JOIN insurance.policy_terms t
  ON t.policy_term_id = s.bound_policy_term_id;


COMMENT ON VIEW analytics.v_submission_performance IS
    'Submission cohort outcomes and additive funnel indicators. Bound initial premium is attributed to the submission cohort, not its accounting booking period.';


-- Exposure and claims are independently aggregated to the
-- same historical policy-term attribution grain.

CREATE VIEW analytics.v_monthly_underwriting_exposure AS

WITH exposure AS (
    SELECT
        e.month_start,
        p.product_id,
        t.region_id,
        t.broker_id,
        t.risk_segment,
        t.business_type,

        SUM(e.active_days) AS active_days,
        SUM(e.earned_exposure) AS earned_exposure,
        SUM(e.earned_premium) AS earned_premium

    FROM analytics.monthly_earnings e

    JOIN insurance.policy_terms t
      ON t.policy_term_id = e.policy_term_id

    JOIN insurance.policies p
      ON p.policy_id = t.policy_id

    GROUP BY 1, 2, 3, 4, 5, 6
),

claims AS (
    SELECT
        DATE_TRUNC('month', c.accident_date)::date
            AS month_start,

        c.product_id,
        c.region_id,
        c.broker_id,
        c.risk_segment,
        t.business_type,

        COUNT(*) AS claim_count,

        SUM(c.incurred_indemnity)
            AS incurred_indemnity,

        SUM(c.incurred_lae)
            AS incurred_lae,

        COUNT(*) FILTER (
            WHERE c.is_large_loss
        ) AS large_loss_count,

        SUM(c.incurred_indemnity) FILTER (
            WHERE c.is_large_loss
        ) AS large_loss_indemnity

    FROM analytics.v_claims_at_valuation c

    JOIN insurance.policy_terms t
      ON t.policy_term_id = c.policy_term_id

    GROUP BY 1, 2, 3, 4, 5, 6
)

SELECT
    month_start,
    product_id,
    region_id,
    broker_id,
    risk_segment,
    business_type,

    COALESCE(e.active_days, 0)
        AS active_days,

    COALESCE(e.earned_exposure, 0)
        AS earned_exposure,

    COALESCE(e.earned_premium, 0)
        AS earned_premium,

    COALESCE(c.claim_count, 0)
        AS claim_count,

    COALESCE(c.incurred_indemnity, 0)
        AS incurred_indemnity,

    COALESCE(c.incurred_lae, 0)
        AS incurred_lae,

    COALESCE(c.large_loss_count, 0)
        AS large_loss_count,

    COALESCE(c.large_loss_indemnity, 0)
        AS large_loss_indemnity

FROM exposure e

FULL JOIN claims c
    USING (
        month_start,
        product_id,
        region_id,
        broker_id,
        risk_segment,
        business_type
    );


COMMENT ON VIEW analytics.v_monthly_underwriting_exposure IS
    'Monthly earned exposure and accident-period reported claims at historical broker, product, province, risk and business-type grain. No underwriting expenses are allocated.';


\ir ../validation/06_underwriting_checks.sql

COMMIT;

\echo Underwriting analytical views created and reconciled.
