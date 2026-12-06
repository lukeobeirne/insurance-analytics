\set ON_ERROR_STOP on

BEGIN;

-- 1. Renewal opportunities attributed to prior policy terms.

CREATE VIEW analytics.v_renewal_performance AS

SELECT
    r.renewal_id,
    r.prior_policy_term_id,
    prior.policy_id,
    p.product_id,
    prior.region_id,
    prior.broker_id,
    prior.risk_segment,
    r.renewal_due_date,

    DATE_TRUNC('month', r.renewal_due_date)::date
        AS renewal_month,

    r.renewal_outcome,
    r.decision_date,

    prior.initial_term_premium
        AS prior_initial_premium,

    r.renewal_offer_premium,
    r.renewed_policy_term_id,

    renewed.initial_term_premium
        AS renewed_initial_premium,

    1 AS eligible_count,

    (r.renewal_outcome <> 'pending')::integer
        AS resolved_count,

    (r.renewal_outcome = 'pending')::integer
        AS pending_count,

    (r.renewal_outcome = 'renewed')::integer
        AS renewed_count,

    (r.renewal_outcome = 'customer_nonrenewal')::integer
        AS customer_nonrenewal_count,

    (r.renewal_outcome = 'insurer_nonrenewal')::integer
        AS insurer_nonrenewal_count,

    (r.renewal_offer_premium IS NOT NULL)::integer
        AS offered_count,

    (
        r.renewal_offer_premium IS NOT NULL
        AND r.renewal_outcome <> 'pending'
    )::integer AS resolved_offered_count,

    r.renewal_offer_premium
        - prior.initial_term_premium
        AS offer_premium_change,

    renewed.initial_term_premium
        - prior.initial_term_premium
        AS accepted_premium_change

FROM insurance.renewal_outcomes r

JOIN insurance.policy_terms prior
  ON prior.policy_term_id = r.prior_policy_term_id

JOIN insurance.policies p
  ON p.policy_id = prior.policy_id

LEFT JOIN insurance.policy_terms renewed
  ON renewed.policy_term_id = r.renewed_policy_term_id;


COMMENT ON VIEW analytics.v_renewal_performance IS
    'One eligible renewal opportunity, attributed to historical prior-term dimensions and renewal due date.';


-- 2. Monthly in-force balances and policy-term movements.
--
-- Opening balance: immediately before the first day.
-- Closing balance: end of the last day.
--
-- An expiry on the first day of a month belongs to that
-- month's movement population.

CREATE VIEW analytics.v_monthly_policy_movements AS

WITH terms AS (
    SELECT
        t.policy_term_id,
        p.product_id,
        t.region_id,
        t.broker_id,
        t.risk_segment,
        t.business_type,
        t.inception_date,

        COALESCE(
            t.cancellation_date,
            t.scheduled_expiry_date
        ) AS effective_end,

        t.cancellation_date IS NOT NULL AS cancelled

    FROM insurance.policy_terms t

    JOIN insurance.policies p USING (policy_id)
),

months AS (
    SELECT DISTINCT
        month_start,

        (month_start + INTERVAL '1 month')::date
            AS next_month

    FROM analytics.calendar

    WHERE month_start <= :'valuation_date'::date
)

SELECT
    m.month_start,
    t.product_id,
    t.region_id,
    t.broker_id,
    t.risk_segment,

    COUNT(*) FILTER (
        WHERE t.inception_date < m.month_start
          AND t.effective_end >= m.month_start
    ) AS opening_in_force,

    COUNT(*) FILTER (
        WHERE t.business_type = 'new'
          AND t.inception_date >= m.month_start
          AND t.inception_date < m.next_month
    ) AS new_business_terms,

    COUNT(*) FILTER (
        WHERE t.business_type = 'renewal'
          AND t.inception_date >= m.month_start
          AND t.inception_date < m.next_month
    ) AS renewal_terms,

    COUNT(*) FILTER (
        WHERE t.cancelled
          AND t.effective_end >= m.month_start
          AND t.effective_end < m.next_month
    ) AS cancelled_terms,

    COUNT(*) FILTER (
        WHERE NOT t.cancelled
          AND t.effective_end >= m.month_start
          AND t.effective_end < m.next_month
    ) AS expired_terms,

    COUNT(*) FILTER (
        WHERE t.inception_date < m.next_month
          AND t.effective_end >= m.next_month
    ) AS closing_in_force

FROM months m

JOIN terms t
  ON t.inception_date < m.next_month
 AND t.effective_end >= m.month_start

GROUP BY 1, 2, 3, 4, 5;


COMMENT ON VIEW analytics.v_monthly_policy_movements IS
    'Monthly policy-term movements and in-force balances at historical product, province, broker and risk grain. Renewal terms replace expiring terms.';


-- 3. Annual distinct active-term population.
--
-- Do not sum monthly distinct term populations to obtain
-- annual cancellation denominators.

CREATE VIEW analytics.v_annual_policy_activity AS

WITH years AS (
    SELECT DISTINCT
        calendar_year AS year,
        year_start,
        (year_start + INTERVAL '1 year')::date
            AS next_year

    FROM analytics.calendar

    WHERE year_start <= :'valuation_date'::date
),

terms AS (
    SELECT
        t.policy_term_id,
        p.product_id,
        t.region_id,
        t.broker_id,
        t.risk_segment,
        t.inception_date,

        COALESCE(
            t.cancellation_date,
            t.scheduled_expiry_date
        ) AS effective_end,

        t.cancellation_date

    FROM insurance.policy_terms t

    JOIN insurance.policies p USING (policy_id)
),

aggregated AS (
    SELECT
        y.year,
        t.product_id,
        t.region_id,
        t.broker_id,
        t.risk_segment,

        COUNT(*) FILTER (
            WHERE t.effective_end > y.year_start
        ) AS active_terms,

        COUNT(*) FILTER (
            WHERE t.cancellation_date > y.year_start
              AND t.cancellation_date < y.next_year
        ) AS cancelled_active_terms,

        COUNT(*) FILTER (
            WHERE t.cancellation_date = y.year_start
        ) AS opening_boundary_cancellations

    FROM years y

    JOIN terms t
      ON t.inception_date < y.next_year
     AND t.effective_end >= y.year_start

    GROUP BY 1, 2, 3, 4, 5
)

SELECT *
FROM aggregated
WHERE active_terms > 0
   OR cancelled_active_terms > 0
   OR opening_boundary_cancellations > 0;


COMMENT ON VIEW analytics.v_annual_policy_activity IS
    'Annual distinct active policy terms and matched cancellation numerator. January 1 boundary cancellations are separately disclosed.';


\ir ../validation/07_retention_checks.sql

COMMIT;

\echo Retention and growth views created and reconciled.
