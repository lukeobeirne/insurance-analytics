\set ON_ERROR_STOP on

BEGIN;

-- Shared comparable-cohort analytical logic.

CREATE VIEW analytics.v_cohort_claim_age180 AS

SELECT
    c.claim_id,

    c.accident_date + 180 AS observation_date,

    COALESCE(SUM(tx.amount) FILTER (
        WHERE tx.transaction_type = 'indemnity_payment'
    ), 0) AS paid_indemnity,

    COALESCE(SUM(tx.amount) FILTER (
        WHERE tx.transaction_type = 'indemnity_reserve_change'
    ), 0) AS indemnity_case_reserve,

    COALESCE(SUM(tx.amount) FILTER (
        WHERE tx.transaction_type = 'lae_payment'
    ), 0) AS paid_lae,

    COALESCE(SUM(tx.amount) FILTER (
        WHERE tx.transaction_type = 'lae_reserve_change'
    ), 0) AS lae_case_reserve,

    COALESCE(
        c.closure_date <= c.accident_date + 180,
        FALSE
    ) AS is_closed

FROM insurance.claims c

LEFT JOIN insurance.claim_transactions tx
  ON tx.claim_id = c.claim_id
 AND tx.transaction_date <= c.accident_date + 180

WHERE c.accident_date >= DATE '2023-01-01'
  AND c.accident_date < DATE '2026-01-01'
  AND EXTRACT(MONTH FROM c.accident_date) <= 6
  AND c.accident_date + 180 <= DATE '2025-12-31'
  AND c.report_date <= c.accident_date + 180

GROUP BY
    c.claim_id,
    c.accident_date,
    c.closure_date;


CREATE VIEW analytics.v_cohort_submission_observed AS

WITH populations AS (
    SELECT
        s.*,
        'final_valuation'::text AS basis,
        DATE '2025-12-31' AS observation_date

    FROM analytics.v_submission_performance s

    WHERE submission_date >= DATE '2023-01-01'
      AND submission_date < DATE '2026-01-01'

    UNION ALL

    SELECT
        s.*,
        'age90_jan_sep'::text AS basis,
        submission_date + 90 AS observation_date

    FROM analytics.v_submission_performance s

    WHERE submission_date >= DATE '2023-01-01'
      AND submission_date < DATE '2026-01-01'
      AND EXTRACT(MONTH FROM submission_date) <= 9
),

observed AS (
    SELECT
        basis,
        s.submission_id,
        s.submission_date,
        s.observation_date,
        s.product_id,
        s.region_id,
        s.broker_id,

        EXTRACT(YEAR FROM submission_date)::integer AS year,

        p.product_code,
        r.province_code,
        b.broker_code,
        s.risk_segment,

        COALESCE(
            quote_date <= observation_date, FALSE
        )::integer AS quoted,

        COALESCE(
            decision_date <= observation_date, FALSE
        )::integer AS resolved,

        COALESCE(
            decision_date <= observation_date
            AND quote_date <= observation_date,
            FALSE
        )::integer AS resolved_quoted,

        COALESCE(
            final_outcome = 'bound'
            AND decision_date <= observation_date
            AND bind_date <= observation_date,
            FALSE
        )::integer AS bound,

        CASE
            WHEN decision_date <= observation_date
             AND bind_date <= observation_date
            THEN bound_initial_premium
        END AS initial_premium,

        CASE
            WHEN decision_date <= observation_date
             AND bind_date <= observation_date
            THEN bound_insured_value
        END AS insured_value,

        CASE
            WHEN decision_date <= observation_date
             AND bind_date <= observation_date
            THEN bound_deductible
        END AS deductible,

        CASE
            WHEN quote_date <= observation_date
            THEN quote_date - submission_date
        END AS quote_delay,

        CASE
            WHEN decision_date <= observation_date
            THEN decision_date - submission_date
        END AS decision_delay

    FROM populations s

    JOIN insurance.products p USING (product_id)
    JOIN insurance.regions r USING (region_id)
    JOIN insurance.brokers b USING (broker_id)
)

SELECT * FROM observed;


CREATE VIEW analytics.v_cohort_new_terms AS

SELECT
    t.policy_term_id,
    t.policy_id,
    p.product_id,
    t.region_id,
    t.broker_id,
    t.risk_segment,

    EXTRACT(YEAR FROM t.inception_date)::integer AS year,

    t.inception_date AS coverage_start,

    LEAST(
        t.inception_date + 180,
        t.scheduled_expiry_date,
        COALESCE(
            t.cancellation_date,
            t.inception_date + 180
        )
    ) AS coverage_end,

    t.initial_term_premium,
    t.insured_value,
    t.deductible

FROM insurance.policy_terms t

JOIN insurance.policies p USING (policy_id)

WHERE t.business_type = 'new'
  AND t.inception_date >= DATE '2023-01-01'
  AND t.inception_date < DATE '2026-01-01'
  AND EXTRACT(MONTH FROM t.inception_date) <= 3;


CREATE VIEW analytics.v_cohort_new_earnings AS

SELECT
    t.policy_term_id,

    t.coverage_end - t.coverage_start AS active_days,

    ROUND(
        (t.coverage_end - t.coverage_start)::numeric
        / (
            MAKE_DATE(t.year + 1, 1, 1)
            - MAKE_DATE(t.year, 1, 1)
        ),
        12
    ) AS earned_exposure,

    COALESCE(
        SUM(
            ROUND(
                tx.written_premium_amount
                * GREATEST(
                    0,
                    LEAST(
                        tx.effective_to - tx.effective_from,
                        t.coverage_end - tx.effective_from
                    )
                )::numeric
                / (tx.effective_to - tx.effective_from),
                2
            )
            -
            ROUND(
                tx.written_premium_amount
                * GREATEST(
                    0,
                    LEAST(
                        tx.effective_to - tx.effective_from,
                        t.coverage_start - tx.effective_from
                    )
                )::numeric
                / (tx.effective_to - tx.effective_from),
                2
            )
        ),
        0
    ) AS earned_premium

FROM analytics.v_cohort_new_terms t

LEFT JOIN insurance.premium_transactions tx
  ON tx.policy_term_id = t.policy_term_id
 AND tx.transaction_type <> 'cancellation'

GROUP BY
    t.policy_term_id,
    t.coverage_start,
    t.coverage_end,
    t.year;


CREATE VIEW analytics.v_cohort_new_claims AS

SELECT
    c.claim_id,
    c.policy_term_id,
    c.accident_date,
    c.accident_date + 90 AS observation_date,

    COALESCE(SUM(tx.amount) FILTER (
        WHERE tx.transaction_type IN (
            'indemnity_payment',
            'indemnity_reserve_change'
        )
    ), 0) AS incurred_indemnity,

    COALESCE(SUM(tx.amount) FILTER (
        WHERE tx.transaction_type IN (
            'lae_payment',
            'lae_reserve_change'
        )
    ), 0) AS incurred_lae

FROM analytics.v_cohort_new_terms t

JOIN insurance.claims c
  ON c.policy_term_id = t.policy_term_id
 AND c.accident_date >= t.coverage_start
 AND c.accident_date < t.coverage_end

LEFT JOIN insurance.claim_transactions tx
  ON tx.claim_id = c.claim_id
 AND tx.transaction_date <= c.accident_date + 90

WHERE c.report_date <= c.accident_date + 90

GROUP BY
    c.claim_id,
    c.policy_term_id,
    c.accident_date;


CREATE VIEW analytics.v_cohort_new_experience AS

WITH claims AS (
    SELECT
        policy_term_id,
        COUNT(*) AS claim_count,
        SUM(incurred_indemnity) AS incurred_indemnity,
        SUM(incurred_lae) AS incurred_lae

    FROM analytics.v_cohort_new_claims

    GROUP BY policy_term_id
)

SELECT
    e.policy_term_id,
    e.active_days,
    e.earned_exposure,
    e.earned_premium,

    COALESCE(c.claim_count, 0) AS claim_count,

    COALESCE(c.incurred_indemnity, 0)
        AS incurred_indemnity,

    COALESCE(c.incurred_lae, 0)
        AS incurred_lae

FROM analytics.v_cohort_new_earnings e

LEFT JOIN claims c USING (policy_term_id);

-- H1 exposure and accident-age-180 claims.
-- Aggregate the numerator and denominator independently.

CREATE VIEW analytics.pbi_fact_comparable_claims AS

WITH exposure AS (
    SELECT
        EXTRACT(YEAR FROM month_start)::integer AS year,
        product_id,
        region_id,
        SUM(earned_exposure) AS earned_exposure,
        SUM(earned_premium) AS earned_premium
    FROM analytics.v_monthly_claims_experience
    WHERE month_start >= DATE '2023-01-01'
      AND month_start < DATE '2026-01-01'
      AND EXTRACT(MONTH FROM month_start) <= 6
    GROUP BY 1, 2, 3
),
positions AS (
    SELECT
        EXTRACT(YEAR FROM c.accident_date)::integer AS year,
        c.product_id,
        c.region_id,
        a.is_closed,
        a.paid_indemnity + a.indemnity_case_reserve
            AS incurred_indemnity,
        a.paid_lae + a.lae_case_reserve
            AS incurred_lae
    FROM analytics.v_cohort_claim_age180 a
    JOIN analytics.v_claims_at_valuation c USING (claim_id)
),
claims AS (
    SELECT
        year,
        product_id,
        region_id,
        COUNT(*) AS claim_count,
        COUNT(*) FILTER (WHERE is_closed) AS closed_claim_count,
        SUM(incurred_indemnity) AS incurred_indemnity,
        SUM(incurred_lae) AS incurred_lae,
        COUNT(*) FILTER (
            WHERE incurred_indemnity >= 100000
        ) AS large_loss_count,
        SUM(incurred_indemnity) FILTER (
            WHERE incurred_indemnity >= 100000
        ) AS large_loss_indemnity
    FROM positions
    GROUP BY 1, 2, 3
)
SELECT
    year,
    product_id,
    region_id,
    COALESCE(e.earned_exposure, 0) AS earned_exposure,
    COALESCE(e.earned_premium, 0) AS earned_premium,
    COALESCE(c.claim_count, 0) AS claim_count,
    COALESCE(c.closed_claim_count, 0) AS closed_claim_count,
    COALESCE(c.incurred_indemnity, 0) AS incurred_indemnity,
    COALESCE(c.incurred_lae, 0) AS incurred_lae,
    COALESCE(c.large_loss_count, 0) AS large_loss_count,
    COALESCE(c.large_loss_indemnity, 0) AS large_loss_indemnity
FROM exposure e
FULL JOIN claims c USING (year, product_id, region_id);


-- January-September submission cohorts, observed at age 90.

CREATE VIEW analytics.pbi_fact_comparable_acquisition AS

SELECT
    submission_id,
    year,
    product_id,
    region_id,
    broker_id,
    risk_segment,
    submission_date,
    observation_date,
    1 AS submission_count,
    quoted AS quoted_count,
    resolved AS resolved_count,
    1 - resolved AS pending_count,
    resolved_quoted AS resolved_quoted_count,
    bound AS bound_count,
    initial_premium AS bound_initial_premium,
    insured_value AS bound_insured_value,
    deductible AS bound_deductible,
    quote_delay AS quote_delay_days,
    decision_delay AS decision_delay_days
FROM analytics.v_cohort_submission_observed
WHERE basis = 'age90_jan_sep';


-- Q1 new business; first 180 coverage days with
-- per-accident claim development fixed at 90 days.

CREATE VIEW analytics.pbi_fact_comparable_new_business AS

SELECT
    t.policy_term_id,
    t.year,
    t.product_id,
    t.region_id,
    t.broker_id,
    t.risk_segment,
    t.coverage_start,
    t.coverage_end,
    1 AS policy_term_count,
    e.active_days,
    e.earned_exposure,
    e.earned_premium,
    e.claim_count,
    e.incurred_indemnity,
    e.incurred_lae
FROM analytics.v_cohort_new_terms t
JOIN analytics.v_cohort_new_experience e
    USING (policy_term_id);


COMMENT ON VIEW analytics.pbi_fact_comparable_claims IS
    'H1 accident cohorts at age 180 days with matched H1 exposure.';

COMMENT ON VIEW analytics.pbi_fact_comparable_acquisition IS
    'January-September submissions observed at submission age 90 days.';

COMMENT ON VIEW analytics.pbi_fact_comparable_new_business IS
    'Q1 new business, first 180 coverage days and accident age 90 claims.';

\ir ../validation/09_power_bi_cohort_checks.sql

COMMIT;
