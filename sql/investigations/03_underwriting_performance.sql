\set ON_ERROR_STOP on

BEGIN;

-- IA-003: Underwriting and Distribution Performance.
--
-- Submission cohorts and subsequent coverage cohorts are
-- separate analytical populations.


-- 1. Construct acquisition cohorts.

CREATE TEMP TABLE ia003_acquisition
ON COMMIT DROP AS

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
),

aggregated AS (
    SELECT
        basis,
        year,

        COALESCE(product_code, 'ALL') AS product_code,
        COALESCE(province_code, 'ALL') AS province_code,
        COALESCE(risk_segment, 'ALL') AS risk_segment,
        COALESCE(broker_code, 'ALL') AS broker_code,

        COUNT(*) AS submissions,
        SUM(quoted) AS quoted,
        SUM(resolved) AS resolved,
        COUNT(*) - SUM(resolved) AS pending,
        SUM(resolved_quoted) AS resolved_quoted,
        SUM(bound) AS bound,

        COALESCE(SUM(initial_premium), 0)
            AS bound_initial_premium,

        AVG(initial_premium)
            AS average_initial_premium,

        AVG(insured_value)
            AS average_insured_value,

        AVG(deductible)
            AS average_deductible,

        AVG(quote_delay)
            AS average_quote_delay,

        AVG(decision_delay)
            AS average_decision_delay

    FROM observed

    GROUP BY GROUPING SETS (
        (basis, year),
        (basis, year, product_code, province_code),
        (basis, year, product_code, risk_segment),
        (basis, year, product_code, province_code, risk_segment),
        (basis, year, broker_code)
    )
)

SELECT
    *,

    100.0 * quoted / NULLIF(submissions, 0)
        AS quote_rate_pct,

    100.0 * bound / NULLIF(resolved_quoted, 0)
        AS quote_to_bind_pct,

    100.0 * bound / NULLIF(resolved, 0)
        AS submission_to_bind_pct

FROM aggregated;


-- 2. Reconstruct first 180 days of new business coverage.
-- Restrict to first-quarter inceptions to provide a complete
-- 90-day development window for every eligible accident.

CREATE TEMP TABLE ia003_cohort_terms
ON COMMIT DROP AS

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


-- 3. Reconstruct earned premium over the observed coverage.
-- Calculate original transaction earnings cumulatively.
-- Cancellation credits are not independently prorated.

CREATE TEMP TABLE ia003_term_earnings
ON COMMIT DROP AS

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

FROM ia003_cohort_terms t

LEFT JOIN insurance.premium_transactions tx
  ON tx.policy_term_id = t.policy_term_id
 AND tx.transaction_type <> 'cancellation'

GROUP BY
    t.policy_term_id,
    t.coverage_start,
    t.coverage_end,
    t.year;


-- 4. Observe each eligible claim at accident age 90 days.
-- Financial movements beyond the observation date are excluded.

CREATE TEMP TABLE ia003_claim_positions
ON COMMIT DROP AS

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

FROM ia003_cohort_terms t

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


-- Aggregate claims independently before joining to term earnings.

CREATE TEMP TABLE ia003_term_experience
ON COMMIT DROP AS

WITH claims AS (
    SELECT
        policy_term_id,
        COUNT(*) AS claim_count,
        SUM(incurred_indemnity) AS incurred_indemnity,
        SUM(incurred_lae) AS incurred_lae

    FROM ia003_claim_positions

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

FROM ia003_term_earnings e

LEFT JOIN claims c USING (policy_term_id);


-- 5. Aggregate comparable subsequent experience.

CREATE TEMP TABLE ia003_comparable_experience
ON COMMIT DROP AS

WITH aggregated AS (
    SELECT
        t.year,

        COALESCE(p.product_code, 'ALL') AS product_code,
        COALESCE(r.province_code, 'ALL') AS province_code,
        COALESCE(t.risk_segment, 'ALL') AS risk_segment,
        COALESCE(b.broker_code, 'ALL') AS broker_code,

        COUNT(*) AS policy_terms,

        SUM(e.active_days) AS active_days,
        SUM(e.earned_exposure) AS earned_exposure,
        SUM(e.earned_premium) AS earned_premium,

        AVG(t.initial_term_premium) AS average_initial_premium,
        AVG(t.insured_value) AS average_insured_value,
        AVG(t.deductible) AS average_deductible,

        SUM(e.claim_count) AS claim_count,
        SUM(e.incurred_indemnity) AS incurred_indemnity,
        SUM(e.incurred_lae) AS incurred_lae

    FROM ia003_cohort_terms t

    JOIN ia003_term_experience e USING (policy_term_id)
    JOIN insurance.products p USING (product_id)
    JOIN insurance.regions r USING (region_id)
    JOIN insurance.brokers b USING (broker_id)

    GROUP BY GROUPING SETS (
        (t.year),
        (t.year, p.product_code, r.province_code),
        (t.year, p.product_code, t.risk_segment),
        (t.year, p.product_code, r.province_code, t.risk_segment),
        (t.year, b.broker_code)
    )
)

SELECT
    *,

    earned_premium / NULLIF(earned_exposure, 0)
        AS premium_per_exposure,

    100.0 * claim_count / NULLIF(earned_exposure, 0)
        AS frequency_per_100,

    incurred_indemnity / NULLIF(claim_count, 0)
        AS severity,

    incurred_indemnity / NULLIF(earned_exposure, 0)
        AS pure_premium,

    100 * (incurred_indemnity + incurred_lae)
        / NULLIF(earned_premium, 0)
        AS reported_loss_ratio_pct

FROM aggregated;


-- 6. Full accident-year underwriting experience.
-- This population includes new business and renewal terms
-- and retains unequal maturity at the final valuation.

CREATE TEMP TABLE ia003_full_experience
ON COMMIT DROP AS

WITH source AS (
    SELECT
        EXTRACT(YEAR FROM v.month_start)::integer AS year,

        p.product_code,
        r.province_code,
        b.broker_code,
        v.risk_segment,
        v.business_type,

        v.earned_exposure,
        v.earned_premium,
        v.claim_count,
        v.incurred_indemnity,
        v.incurred_lae,
        v.large_loss_count,
        v.large_loss_indemnity

    FROM analytics.v_monthly_underwriting_exposure v

    JOIN insurance.products p USING (product_id)
    JOIN insurance.regions r USING (region_id)
    JOIN insurance.brokers b USING (broker_id)

    WHERE v.month_start >= DATE '2023-01-01'
      AND v.month_start < DATE '2026-01-01'
),

aggregated AS (
    SELECT
        year,

        COALESCE(product_code, 'ALL') AS product_code,
        COALESCE(province_code, 'ALL') AS province_code,
        COALESCE(broker_code, 'ALL') AS broker_code,
        COALESCE(risk_segment, 'ALL') AS risk_segment,
        COALESCE(business_type, 'ALL') AS business_type,

        SUM(earned_exposure) AS earned_exposure,
        SUM(earned_premium) AS earned_premium,
        SUM(claim_count) AS claim_count,
        SUM(incurred_indemnity) AS incurred_indemnity,
        SUM(incurred_lae) AS incurred_lae,
        SUM(large_loss_count) AS large_loss_count,
        SUM(large_loss_indemnity) AS large_loss_indemnity

    FROM source

    GROUP BY GROUPING SETS (
        (year),
        (year, business_type),
        (year, broker_code),
        (year, product_code, risk_segment),
        (year, product_code, province_code),
        (year, product_code, province_code, risk_segment)
    )
)

SELECT
    *,

    earned_premium / NULLIF(earned_exposure, 0)
        AS premium_per_exposure,

    100.0 * claim_count / NULLIF(earned_exposure, 0)
        AS frequency_per_100,

    incurred_indemnity / NULLIF(claim_count, 0)
        AS severity,

    incurred_indemnity / NULLIF(earned_exposure, 0)
        AS pure_premium,

    100 * (incurred_indemnity + incurred_lae)
        / NULLIF(earned_premium, 0)
        AS reported_loss_ratio_pct

FROM aggregated;


-- 7. Independent reconciliation and analytical controls.

CREATE TEMP TABLE acquisition_reference (
    year integer,
    submissions bigint,
    quoted bigint,
    resolved bigint,
    pending bigint,
    resolved_quoted bigint,
    bound bigint
) ON COMMIT DROP;

\copy acquisition_reference FROM 'private/ia-003/acquisition_reference.csv' WITH (FORMAT CSV, HEADER TRUE)

CREATE TEMP TABLE coverage_reference
ON COMMIT DROP AS
SELECT *
FROM ia003_term_experience
WITH NO DATA;

\copy coverage_reference FROM 'private/ia-003/coverage_reference.csv' WITH (FORMAT CSV, HEADER TRUE)

CREATE TEMP VIEW acquisition_actual AS

SELECT
    year,
    submissions,
    quoted,
    resolved,
    pending,
    resolved_quoted,
    bound

FROM ia003_acquisition

WHERE basis = 'age90_jan_sep'
  AND product_code = 'ALL'
  AND province_code = 'ALL'
  AND risk_segment = 'ALL'
  AND broker_code = 'ALL';


DO $$
BEGIN

    IF EXISTS (
        SELECT * FROM acquisition_actual
        EXCEPT ALL
        SELECT * FROM acquisition_reference
    ) OR EXISTS (
        SELECT * FROM acquisition_reference
        EXCEPT ALL
        SELECT * FROM acquisition_actual
    ) THEN
        RAISE EXCEPTION 'Acquisition reference mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Comparable acquisition cohorts reconcile.';


    IF EXISTS (
        SELECT * FROM ia003_term_experience
        EXCEPT ALL
        SELECT * FROM coverage_reference
    ) OR EXISTS (
        SELECT * FROM coverage_reference
        EXCEPT ALL
        SELECT * FROM ia003_term_experience
    ) THEN
        RAISE EXCEPTION 'Coverage reference mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Every comparable term reconciles.';


    IF EXISTS (
        SELECT 1
        FROM ia003_cohort_terms
        WHERE coverage_start + 269 > DATE '2025-12-31'
           OR coverage_end > coverage_start + 180
           OR coverage_end <= coverage_start
    ) THEN
        RAISE EXCEPTION 'Incomplete coverage observation.';
    END IF;

    RAISE NOTICE 'PASS: Complete coverage observation windows.';


    IF EXISTS (
        SELECT 1
        FROM ia003_claim_positions
        WHERE observation_date > DATE '2025-12-31'
           OR observation_date <> accident_date + 90
           OR incurred_indemnity < 0
           OR incurred_lae < 0
    ) THEN
        RAISE EXCEPTION 'Invalid claim development observation.';
    END IF;

    RAISE NOTICE 'PASS: Claim development boundaries.';


    IF EXISTS (
        SELECT 1
        FROM ia003_acquisition
        WHERE submissions <> resolved + pending
           OR quoted > submissions
           OR resolved_quoted > quoted
           OR resolved_quoted > resolved
           OR bound > resolved_quoted
    ) THEN
        RAISE EXCEPTION 'Invalid acquisition funnel.';
    END IF;

    RAISE NOTICE 'PASS: Acquisition funnel identities.';


    IF EXISTS (
        SELECT policy_term_id
        FROM ia003_term_experience
        GROUP BY policy_term_id
        HAVING COUNT(*) <> 1
    ) OR (
        SELECT COUNT(*) FROM ia003_term_experience
    ) IS DISTINCT FROM (
        SELECT COUNT(*) FROM ia003_cohort_terms
    ) THEN
        RAISE EXCEPTION 'Comparable term population mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Unique and complete term population.';


    IF (
        SELECT SUM(claim_count)
        FROM ia003_term_experience
    ) IS DISTINCT FROM (
        SELECT COUNT(*) FROM ia003_claim_positions
    ) THEN
        RAISE EXCEPTION 'Comparable claim count mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Comparable claim population.';


    IF EXISTS (
        SELECT 1
        FROM ia003_term_experience
        WHERE active_days NOT BETWEEN 1 AND 180
           OR earned_exposure <= 0
           OR earned_premium <= 0
           OR incurred_indemnity < 0
           OR incurred_lae < 0
    ) THEN
        RAISE EXCEPTION 'Invalid comparable exposure.';
    END IF;

    RAISE NOTICE 'PASS: Comparable financial and exposure controls.';


    IF EXISTS (
        SELECT
            year,
            SUM(policy_terms),
            SUM(earned_exposure),
            SUM(earned_premium),
            SUM(claim_count),
            SUM(incurred_indemnity),
            SUM(incurred_lae)

        FROM ia003_comparable_experience

        WHERE product_code <> 'ALL'
          AND province_code <> 'ALL'
          AND risk_segment = 'ALL'
          AND broker_code = 'ALL'

        GROUP BY year

        EXCEPT ALL

        SELECT
            year,
            policy_terms,
            earned_exposure,
            earned_premium,
            claim_count,
            incurred_indemnity,
            incurred_lae

        FROM ia003_comparable_experience

        WHERE product_code = 'ALL'
          AND province_code = 'ALL'
          AND risk_segment = 'ALL'
          AND broker_code = 'ALL'
    ) THEN
        RAISE EXCEPTION 'Comparable segment aggregation mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Comparable segment aggregation.';


    IF EXISTS (
        SELECT
            EXTRACT(YEAR FROM month_start)::integer,
            SUM(earned_exposure),
            SUM(earned_premium),
            SUM(claim_count),
            SUM(incurred_indemnity),
            SUM(incurred_lae)

        FROM analytics.v_monthly_claims_experience

        WHERE month_start >= DATE '2023-01-01'
          AND month_start < DATE '2026-01-01'

        GROUP BY 1

        EXCEPT ALL

        SELECT
            year,
            earned_exposure,
            earned_premium,
            claim_count,
            incurred_indemnity,
            incurred_lae

        FROM ia003_full_experience

        WHERE product_code = 'ALL'
          AND province_code = 'ALL'
          AND risk_segment = 'ALL'
          AND broker_code = 'ALL'
          AND business_type = 'ALL'
    ) THEN
        RAISE EXCEPTION 'Full experience reconciliation failed.';
    END IF;

    RAISE NOTICE 'PASS: Full experience reconciles to IA-002.';

END
$$;


-- 8. Management evidence.

\echo
\echo === ANNUAL ACQUISITION COMPARISON ===

SELECT
    basis,
    year,
    submissions,
    quoted,
    pending,
    bound,
    ROUND(quote_rate_pct, 2) AS quote_rate_pct,
    ROUND(quote_to_bind_pct, 2) AS quote_to_bind_pct,
    ROUND(submission_to_bind_pct, 2) AS submission_to_bind_pct,
    bound_initial_premium,
    ROUND(average_initial_premium, 2) AS average_premium

FROM ia003_acquisition

WHERE product_code = 'ALL'
  AND province_code = 'ALL'
  AND risk_segment = 'ALL'
  AND broker_code = 'ALL'

ORDER BY basis, year;


\echo
\echo === COMMERCIAL PROPERTY ACQUISITION ===

SELECT
    year,
    province_code,
    submissions,
    pending,
    bound,
    ROUND(quote_rate_pct, 2) AS quote_rate_pct,
    ROUND(quote_to_bind_pct, 2) AS quote_to_bind_pct,
    ROUND(average_initial_premium, 2) AS average_premium,
    ROUND(average_insured_value, 2) AS average_insured_value,
    ROUND(average_deductible, 2) AS average_deductible

FROM ia003_acquisition

WHERE basis = 'age90_jan_sep'
  AND product_code = 'COMM_PROP'
  AND province_code IN ('AB', 'ON', 'BC')
  AND risk_segment = 'ALL'
  AND broker_code = 'ALL'

ORDER BY province_code, year;


\echo
\echo === COMMERCIAL PROPERTY RISK SELECTION ===

SELECT
    year,
    risk_segment,
    submissions,
    bound,

    ROUND(quote_rate_pct, 2) AS quote_rate_pct,

    ROUND(submission_to_bind_pct, 2)
        AS submission_to_bind_pct,

    ROUND(
        100.0 * bound / NULLIF(
            SUM(bound) OVER (PARTITION BY year),
            0
        ),
        2
    ) AS bound_risk_mix_pct,

    ROUND(average_initial_premium, 2)
        AS average_premium

FROM ia003_acquisition

WHERE basis = 'age90_jan_sep'
  AND product_code = 'COMM_PROP'
  AND province_code = 'ALL'
  AND risk_segment <> 'ALL'
  AND broker_code = 'ALL'

ORDER BY year, risk_segment;


\echo
\echo === BROKER CONVERSION RANGE IN 2025 ===

WITH eligible AS (
    SELECT
        broker_code,
        submissions,
        resolved,
        bound,
        quote_to_bind_pct,
        submission_to_bind_pct,

        ROW_NUMBER() OVER (
            ORDER BY submission_to_bind_pct DESC, broker_code
        ) AS rank_high,

        ROW_NUMBER() OVER (
            ORDER BY submission_to_bind_pct, broker_code
        ) AS rank_low

    FROM ia003_acquisition

    WHERE basis = 'age90_jan_sep'
      AND year = 2025
      AND product_code = 'ALL'
      AND province_code = 'ALL'
      AND risk_segment = 'ALL'
      AND broker_code <> 'ALL'
      AND resolved >= 100
)

SELECT
    broker_code,
    submissions,
    resolved,
    bound,
    ROUND(quote_to_bind_pct, 2) AS quote_to_bind_pct,
    ROUND(submission_to_bind_pct, 2) AS submission_to_bind_pct

FROM eligible

WHERE rank_high <= 5 OR rank_low <= 5

ORDER BY submission_to_bind_pct DESC;


\echo
\echo === FULL-YEAR COMMERCIAL PROPERTY EXPERIENCE ===

SELECT
    year,
    province_code,
    ROUND(earned_exposure, 2) AS exposure,
    claim_count,
    ROUND(premium_per_exposure, 2) AS premium_per_exposure,
    ROUND(pure_premium, 2) AS pure_premium,
    ROUND(reported_loss_ratio_pct, 2) AS loss_ratio_pct

FROM ia003_full_experience

WHERE product_code = 'COMM_PROP'
  AND province_code IN ('AB', 'ON', 'BC')
  AND risk_segment = 'ALL'
  AND broker_code = 'ALL'
  AND business_type = 'ALL'

ORDER BY province_code, year;


\echo
\echo === COMPARABLE NEW BUSINESS EXPERIENCE ===

SELECT
    year,
    product_code,
    province_code,
    policy_terms,
    ROUND(earned_exposure, 2) AS exposure,
    claim_count,
    ROUND(premium_per_exposure, 2) AS premium_per_exposure,
    ROUND(frequency_per_100, 2) AS frequency_per_100,
    ROUND(severity, 2) AS severity,
    ROUND(pure_premium, 2) AS pure_premium,
    ROUND(reported_loss_ratio_pct, 2) AS loss_ratio_pct

FROM ia003_comparable_experience

WHERE risk_segment = 'ALL'
  AND broker_code = 'ALL'
  AND (
      product_code = 'ALL'
      OR (
          product_code = 'COMM_PROP'
          AND province_code IN ('AB', 'ON', 'BC')
      )
  )

ORDER BY product_code, province_code, year;


\echo
\echo === COMPARABLE COMMERCIAL PROPERTY RISK EXPERIENCE ===

SELECT
    year,
    risk_segment,
    policy_terms,
    claim_count,
    ROUND(earned_exposure, 2) AS exposure,
    ROUND(premium_per_exposure, 2) AS premium_per_exposure,
    ROUND(pure_premium, 2) AS pure_premium,
    ROUND(reported_loss_ratio_pct, 2) AS loss_ratio_pct

FROM ia003_comparable_experience

WHERE product_code = 'COMM_PROP'
  AND province_code = 'ALL'
  AND risk_segment <> 'ALL'
  AND broker_code = 'ALL'

ORDER BY year, risk_segment;


\echo
\echo === COMPARABLE COVERAGE CONTROL TOTALS ===

SELECT
    COUNT(*) AS policy_terms,
    SUM(active_days) AS active_days,
    ROUND(SUM(earned_exposure), 6) AS exposure,
    SUM(earned_premium) AS earned_premium,
    SUM(claim_count) AS claim_count,
    SUM(incurred_indemnity) AS incurred_indemnity,
    SUM(incurred_lae) AS incurred_lae

FROM ia003_term_experience;


-- 9. Export reproducible analytical evidence.

\copy (SELECT * FROM ia003_acquisition ORDER BY basis, year, product_code, province_code, risk_segment, broker_code) TO 'private/ia-003/acquisition.csv' WITH (FORMAT CSV, HEADER TRUE)

\copy (SELECT * FROM ia003_comparable_experience ORDER BY year, product_code, province_code, risk_segment, broker_code) TO 'private/ia-003/comparable_experience.csv' WITH (FORMAT CSV, HEADER TRUE)

\copy (SELECT * FROM ia003_full_experience ORDER BY year, product_code, province_code, risk_segment, broker_code, business_type) TO 'private/ia-003/full_experience.csv' WITH (FORMAT CSV, HEADER TRUE)

\copy (SELECT * FROM ia003_term_experience ORDER BY policy_term_id) TO 'private/ia-003/term_experience.csv' WITH (FORMAT CSV, HEADER TRUE)

DROP VIEW acquisition_actual;

COMMIT;

\echo IA-003 analytical queries completed successfully.
