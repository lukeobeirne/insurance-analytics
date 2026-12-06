CREATE TEMP TABLE submission_reference
ON COMMIT DROP AS
SELECT *
FROM analytics.v_submission_performance
WITH NO DATA;

\copy submission_reference FROM 'private/underwriting-validation/submission_performance.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')


CREATE TEMP TABLE underwriting_reference
ON COMMIT DROP AS
SELECT *
FROM analytics.v_monthly_underwriting_exposure
WITH NO DATA;

\copy underwriting_reference FROM 'private/underwriting-validation/monthly_underwriting_exposure.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')


DO $$
BEGIN

    IF EXISTS (
        SELECT * FROM analytics.v_submission_performance
        EXCEPT ALL
        SELECT * FROM submission_reference
    ) OR EXISTS (
        SELECT * FROM submission_reference
        EXCEPT ALL
        SELECT * FROM analytics.v_submission_performance
    ) THEN
        RAISE EXCEPTION 'Submission reconciliation failed.';
    END IF;

    RAISE NOTICE 'PASS: All submission records reconcile.';


    IF EXISTS (
        SELECT *
        FROM analytics.v_monthly_underwriting_exposure

        EXCEPT ALL

        SELECT * FROM underwriting_reference
    ) OR EXISTS (
        SELECT * FROM underwriting_reference

        EXCEPT ALL

        SELECT *
        FROM analytics.v_monthly_underwriting_exposure
    ) THEN
        RAISE EXCEPTION
            'Monthly underwriting reconciliation failed.';
    END IF;

    RAISE NOTICE 'PASS: All monthly underwriting measures reconcile.';


    IF EXISTS (
        SELECT submission_id
        FROM analytics.v_submission_performance
        GROUP BY submission_id
        HAVING COUNT(*) <> 1
    ) OR EXISTS (
        SELECT
            month_start,
            product_id,
            region_id,
            broker_id,
            risk_segment,
            business_type

        FROM analytics.v_monthly_underwriting_exposure

        GROUP BY 1, 2, 3, 4, 5, 6

        HAVING COUNT(*) <> 1
    ) THEN
        RAISE EXCEPTION 'Duplicate underwriting grain.';
    END IF;

    RAISE NOTICE 'PASS: Unique analytical grains.';


    IF (
        SELECT COUNT(*)
        FROM analytics.v_submission_performance
    ) IS DISTINCT FROM (
        SELECT COUNT(*)
        FROM insurance.submissions
    ) THEN
        RAISE EXCEPTION 'Submission population mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Complete submission population.';


    IF EXISTS (
        SELECT 1
        FROM analytics.v_submission_performance

        WHERE submission_count <>
            resolved_count + pending_count

           OR resolved_count <>
                bound_count
                + declined_count
                + withdrawn_count
                + expired_count

           OR bound_count > resolved_quoted_count
           OR resolved_quoted_count > quoted_count
           OR resolved_quoted_count > resolved_count
           OR quoted_count > submission_count
    ) THEN
        RAISE EXCEPTION 'Invalid submission funnel.';
    END IF;

    RAISE NOTICE 'PASS: Submission funnel identities.';


    IF (
        SELECT SUM(bound_count)
        FROM analytics.v_submission_performance
    ) IS DISTINCT FROM (
        SELECT COUNT(*)
        FROM insurance.policy_terms
        WHERE business_type = 'new'
    ) OR (
        SELECT SUM(bound_initial_premium)
        FROM analytics.v_submission_performance
    ) IS DISTINCT FROM (
        SELECT SUM(initial_term_premium)
        FROM insurance.policy_terms
        WHERE business_type = 'new'
    ) THEN
        RAISE EXCEPTION 'New business reconciliation failed.';
    END IF;

    RAISE NOTICE 'PASS: New business counts and initial premiums.';


    IF EXISTS (
        SELECT 1
        FROM analytics.v_submission_performance

        WHERE quote_delay_days < 0
           OR decision_delay_days < 0
           OR bind_to_inception_days < 0

           OR (
               bound_count = 1
               AND (
                   bound_inception_date IS NULL
                   OR bound_initial_premium IS NULL
                   OR bound_insured_value IS NULL
                   OR bound_deductible IS NULL
                   OR bind_to_inception_days IS NULL
               )
           )

           OR (
               bound_count = 0
               AND (
                   bound_inception_date IS NOT NULL
                   OR bound_initial_premium IS NOT NULL
                   OR bound_insured_value IS NOT NULL
                   OR bound_deductible IS NOT NULL
               )
           )
    ) THEN
        RAISE EXCEPTION 'Invalid submission attributes.';
    END IF;

    RAISE NOTICE 'PASS: Submission chronology and bound attributes.';


    IF (
        SELECT SUM(active_days)
        FROM analytics.v_monthly_underwriting_exposure
    ) IS DISTINCT FROM (
        SELECT SUM(active_days)
        FROM analytics.monthly_earnings
    ) OR (
        SELECT SUM(earned_exposure)
        FROM analytics.v_monthly_underwriting_exposure
    ) IS DISTINCT FROM (
        SELECT SUM(earned_exposure)
        FROM analytics.monthly_earnings
    ) OR (
        SELECT SUM(earned_premium)
        FROM analytics.v_monthly_underwriting_exposure
    ) IS DISTINCT FROM (
        SELECT SUM(earned_premium)
        FROM analytics.monthly_earnings
    ) THEN
        RAISE EXCEPTION 'Underwriting exposure mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Exposure and earned premium totals.';


    IF EXISTS (
        WITH actual AS (
            SELECT
                month_start,
                product_id,
                region_id,
                risk_segment,

                SUM(active_days) AS active_days,
                SUM(earned_exposure) AS earned_exposure,
                SUM(earned_premium) AS earned_premium,
                SUM(claim_count) AS claim_count,

                SUM(incurred_indemnity)
                    AS incurred_indemnity,

                SUM(incurred_lae)
                    AS incurred_lae,

                SUM(large_loss_count)
                    AS large_loss_count,

                SUM(large_loss_indemnity)
                    AS large_loss_indemnity

            FROM analytics.v_monthly_underwriting_exposure
            GROUP BY 1, 2, 3, 4
        ),

        expected AS (
            SELECT
                month_start,
                product_id,
                region_id,
                risk_segment,
                active_days,
                earned_exposure,
                earned_premium,
                claim_count,
                incurred_indemnity,
                incurred_lae,
                large_loss_count,
                large_loss_indemnity

            FROM analytics.v_monthly_claims_experience
        )

        SELECT * FROM actual
        EXCEPT ALL
        SELECT * FROM expected
    ) THEN
        RAISE EXCEPTION
            'Underwriting-to-claims aggregation mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Reconciliation to claims analytical layer.';


    IF (
        SELECT SUM(claim_count)
        FROM analytics.v_monthly_underwriting_exposure
    ) IS DISTINCT FROM (
        SELECT COUNT(*)
        FROM analytics.v_claims_at_valuation
    ) OR (
        SELECT SUM(incurred_indemnity + incurred_lae)
        FROM analytics.v_monthly_underwriting_exposure
    ) IS DISTINCT FROM (
        SELECT SUM(incurred_indemnity + incurred_lae)
        FROM analytics.v_claims_at_valuation
    ) THEN
        RAISE EXCEPTION 'Underwriting claim totals mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Claims population and financial totals.';


    IF EXISTS (
        SELECT 1
        FROM analytics.v_monthly_underwriting_exposure

        WHERE earned_exposure < 0
           OR active_days < 0
           OR claim_count < 0
           OR large_loss_count > claim_count
           OR large_loss_indemnity > incurred_indemnity

           OR (
               claim_count > 0
               AND earned_exposure <= 0
           )
    ) THEN
        RAISE EXCEPTION 'Invalid underwriting experience.';
    END IF;

    RAISE NOTICE 'PASS: Exposure and claim consistency.';

END
$$;


\echo
\echo === ANNUAL SUBMISSION FUNNEL ===

SELECT
    EXTRACT(YEAR FROM submission_date)::integer AS year,

    SUM(submission_count) AS submissions,
    SUM(quoted_count) AS quoted,
    SUM(resolved_count) AS resolved,
    SUM(pending_count) AS pending,
    SUM(bound_count) AS bound,

    ROUND(
        100.0 * SUM(quoted_count)
        / NULLIF(SUM(submission_count), 0),
        2
    ) AS quote_rate_pct,

    ROUND(
        100.0 * SUM(bound_count)
        / NULLIF(SUM(resolved_quoted_count), 0),
        2
    ) AS resolved_quote_bind_pct,

    ROUND(
        100.0 * SUM(bound_count)
        / NULLIF(SUM(resolved_count), 0),
        2
    ) AS resolved_submission_bind_pct,

    SUM(bound_initial_premium)
        AS bound_initial_premium

FROM analytics.v_submission_performance

GROUP BY 1
ORDER BY 1;


\echo
\echo === ANNUAL EXPERIENCE BY BUSINESS TYPE ===

SELECT
    EXTRACT(YEAR FROM month_start)::integer AS year,
    business_type,

    ROUND(SUM(earned_exposure), 2)
        AS earned_exposure,

    SUM(earned_premium)
        AS earned_premium,

    SUM(claim_count)
        AS claim_count,

    SUM(incurred_indemnity + incurred_lae)
        AS reported_incurred,

    ROUND(
        100 * SUM(incurred_indemnity + incurred_lae)
        / NULLIF(SUM(earned_premium), 0),
        2
    ) AS reported_loss_ratio_pct

FROM analytics.v_monthly_underwriting_exposure

GROUP BY 1, 2
ORDER BY 1, 2;


\echo
\echo === UNDERWRITING POPULATION ===

SELECT
    COUNT(*) AS monthly_underwriting_segments,

    COUNT(DISTINCT broker_id)
        AS represented_brokers,

    SUM(claim_count)
        AS total_claims,

    SUM(earned_premium)
        AS total_earned_premium

FROM analytics.v_monthly_underwriting_exposure;

\echo PASS: Underwriting analytical reconciliation completed.
