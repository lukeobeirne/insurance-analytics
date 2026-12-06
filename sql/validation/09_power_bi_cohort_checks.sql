-- Reconcile against the independently produced Python references.

CREATE TEMP TABLE cohort_claim_reference
ON COMMIT DROP AS
SELECT *
FROM analytics.v_cohort_claim_age180
WITH NO DATA;

\copy cohort_claim_reference FROM 'private/ia-002/age180_reference.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')

CREATE TEMP TABLE cohort_acquisition_reference (
    year integer,
    submissions bigint,
    quoted bigint,
    resolved bigint,
    pending bigint,
    resolved_quoted bigint,
    bound bigint
) ON COMMIT DROP;

\copy cohort_acquisition_reference FROM 'private/ia-003/acquisition_reference.csv' WITH (FORMAT CSV, HEADER TRUE)

CREATE TEMP TABLE cohort_coverage_reference
ON COMMIT DROP AS
SELECT *
FROM analytics.v_cohort_new_experience
WITH NO DATA;

\copy cohort_coverage_reference FROM 'private/ia-003/coverage_reference.csv' WITH (FORMAT CSV, HEADER TRUE)

CREATE TEMP TABLE cohort_acquisition_actual
ON COMMIT DROP AS
SELECT
    year,
    SUM(submission_count) AS submissions,
    SUM(quoted_count) AS quoted,
    SUM(resolved_count) AS resolved,
    SUM(pending_count) AS pending,
    SUM(resolved_quoted_count) AS resolved_quoted,
    SUM(bound_count) AS bound
FROM analytics.pbi_fact_comparable_acquisition
GROUP BY year;

DO $$
DECLARE
    f record;
    k record;
    invalid boolean;
BEGIN

    IF EXISTS (
        SELECT * FROM analytics.v_cohort_claim_age180
        EXCEPT ALL
        SELECT * FROM cohort_claim_reference
    ) OR EXISTS (
        SELECT * FROM cohort_claim_reference
        EXCEPT ALL
        SELECT * FROM analytics.v_cohort_claim_age180
    ) THEN
        RAISE EXCEPTION 'Comparable claim reference mismatch.';
    END IF;

    RAISE NOTICE 'PASS: All individual age-180 claim positions reconcile.';

    IF EXISTS (
        SELECT * FROM cohort_acquisition_actual
        EXCEPT ALL
        SELECT * FROM cohort_acquisition_reference
    ) OR EXISTS (
        SELECT * FROM cohort_acquisition_reference
        EXCEPT ALL
        SELECT * FROM cohort_acquisition_actual
    ) THEN
        RAISE EXCEPTION 'Comparable acquisition reference mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Comparable acquisition reconciles.';

    IF EXISTS (
        SELECT
            policy_term_id, active_days, earned_exposure,
            earned_premium, claim_count, incurred_indemnity,
            incurred_lae
        FROM analytics.pbi_fact_comparable_new_business
        EXCEPT ALL
        SELECT * FROM cohort_coverage_reference
    ) OR EXISTS (
        SELECT * FROM cohort_coverage_reference
        EXCEPT ALL
        SELECT
            policy_term_id, active_days, earned_exposure,
            earned_premium, claim_count, incurred_indemnity,
            incurred_lae
        FROM analytics.pbi_fact_comparable_new_business
    ) THEN
        RAISE EXCEPTION 'Comparable coverage reference mismatch.';
    END IF;

    RAISE NOTICE 'PASS: All individual comparable policy terms reconcile.';

    IF (
        SELECT COUNT(*)
        FROM analytics.pbi_fact_comparable_claims
    ) <> 45 OR EXISTS (
        SELECT year, product_id, region_id
        FROM analytics.pbi_fact_comparable_claims
        GROUP BY 1, 2, 3
        HAVING COUNT(*) <> 1
    ) THEN
        RAISE EXCEPTION 'Invalid comparable claims grain.';
    END IF;

    IF (
        SELECT COUNT(*)
        FROM analytics.pbi_fact_comparable_acquisition
    ) <> 61296 OR EXISTS (
        SELECT submission_id
        FROM analytics.pbi_fact_comparable_acquisition
        GROUP BY 1
        HAVING COUNT(*) <> 1
    ) THEN
        RAISE EXCEPTION 'Invalid acquisition grain.';
    END IF;

    IF (
        SELECT COUNT(*)
        FROM analytics.pbi_fact_comparable_new_business
    ) <> 6528 OR EXISTS (
        SELECT policy_term_id
        FROM analytics.pbi_fact_comparable_new_business
        GROUP BY 1
        HAVING COUNT(*) <> 1
    ) THEN
        RAISE EXCEPTION 'Invalid comparable new-business grain.';
    END IF;

    RAISE NOTICE 'PASS: All three reporting grains are unique.';

    -- Verify every applicable dimension key.

    FOR f IN
        SELECT * FROM (
            VALUES
                ('pbi_fact_comparable_claims', FALSE),
                ('pbi_fact_comparable_acquisition', TRUE),
                ('pbi_fact_comparable_new_business', TRUE)
        ) AS x(view_name, detailed)
    LOOP
        FOR k IN
            SELECT * FROM (
                VALUES
                    ('year', 'pbi_dim_year', FALSE),
                    ('product_id', 'pbi_dim_product', FALSE),
                    ('region_id', 'pbi_dim_region', FALSE),
                    ('broker_id', 'pbi_dim_broker', TRUE),
                    ('risk_segment', 'pbi_dim_risk', TRUE)
            ) AS x(key_name, dim_name, detailed_only)
            WHERE NOT detailed_only OR f.detailed
        LOOP
            EXECUTE format(
                'SELECT EXISTS (
                    SELECT 1
                    FROM analytics.%I f
                    LEFT JOIN analytics.%I d USING (%I)
                    WHERE d.%I IS NULL
                )',
                f.view_name,
                k.dim_name,
                k.key_name,
                k.key_name
            ) INTO invalid;

            IF invalid THEN
                RAISE EXCEPTION 'Invalid key: % / %',
                    f.view_name, k.key_name;
            END IF;
        END LOOP;
    END LOOP;

    RAISE NOTICE 'PASS: All comparable dimension keys.';

    IF EXISTS (
        SELECT 1
        FROM analytics.v_cohort_claim_age180 a
        JOIN insurance.claims c USING (claim_id)
        WHERE a.observation_date <> c.accident_date + 180
           OR a.observation_date > DATE '2025-12-31'
           OR c.report_date > a.observation_date
           OR EXTRACT(MONTH FROM c.accident_date) > 6
    ) THEN
        RAISE EXCEPTION 'Invalid claims observation boundary.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM analytics.pbi_fact_comparable_acquisition
        WHERE observation_date <> submission_date + 90
           OR observation_date > DATE '2025-12-31'
           OR EXTRACT(MONTH FROM submission_date) > 9
           OR submission_count <> resolved_count + pending_count
           OR quoted_count > submission_count
           OR resolved_quoted_count > quoted_count
           OR resolved_quoted_count > resolved_count
           OR bound_count > resolved_quoted_count
    ) THEN
        RAISE EXCEPTION 'Invalid acquisition observation or funnel.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM analytics.pbi_fact_comparable_new_business
        WHERE EXTRACT(MONTH FROM coverage_start) > 3
           OR coverage_start + 269 > DATE '2025-12-31'
           OR active_days NOT BETWEEN 1 AND 180
           OR active_days <> coverage_end - coverage_start
           OR earned_exposure <= 0
           OR earned_premium <= 0
    ) THEN
        RAISE EXCEPTION 'Invalid new-business coverage boundary.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM analytics.v_cohort_new_claims c
        JOIN insurance.claims s USING (claim_id)
        WHERE c.observation_date <> c.accident_date + 90
           OR c.observation_date > DATE '2025-12-31'
           OR s.report_date > c.observation_date
    ) THEN
        RAISE EXCEPTION 'Invalid new-business development boundary.';
    END IF;

    RAISE NOTICE 'PASS: Cohort observation boundaries and funnel identities.';

    -- Published annual controls from IA-002.

    IF EXISTS (
        SELECT * FROM (
            VALUES
                (2023, 323, 3454.10, 5321418.18, 7),
                (2024, 572, 6334.46, 8742805.32, 10),
                (2025, 850, 9183.71, 15623379.44, 15)
        ) AS expected (
            year, claims, exposure, indemnity, large_losses
        )
        EXCEPT
        SELECT
            year,
            SUM(claim_count),
            ROUND(SUM(earned_exposure), 2),
            SUM(incurred_indemnity),
            SUM(large_loss_count)
        FROM analytics.pbi_fact_comparable_claims
        GROUP BY year
    ) THEN
        RAISE EXCEPTION 'Annual comparable claims controls failed.';
    END IF;

    RAISE NOTICE 'PASS: Annual comparable claims controls.';

    -- Acquisition premium controls.

    IF EXISTS (
        SELECT * FROM (
            VALUES
                (2023, 13923947.58),
                (2024, 18402298.38),
                (2025, 20884126.92)
        ) AS expected(year, premium)
        EXCEPT
        SELECT year, SUM(bound_initial_premium)
        FROM analytics.pbi_fact_comparable_acquisition
        GROUP BY year
    ) THEN
        RAISE EXCEPTION 'Comparable acquisition premium mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Comparable acquisition premiums.';

    IF NOT EXISTS (
        SELECT 1
        FROM analytics.pbi_fact_comparable_new_business
        HAVING COUNT(*) = 6528
           AND SUM(claim_count) = 248
           AND SUM(active_days) = 1159834
           AND ROUND(SUM(earned_exposure), 6) = 3174.719380
           AND SUM(earned_premium) = 8035941.50
           AND SUM(incurred_indemnity) = 3726390.10
           AND SUM(incurred_lae) = 368285.61
    ) THEN
        RAISE EXCEPTION 'New-business financial controls failed.';
    END IF;

    RAISE NOTICE 'PASS: Comparable new-business financial controls.';

END
$$;

\echo
\echo === COMPARABLE CLAIMS ===

SELECT
    year,
    SUM(claim_count) AS claims,
    ROUND(SUM(earned_exposure), 2) AS exposure,
    SUM(incurred_indemnity) AS indemnity,
    ROUND(
        SUM(incurred_indemnity) /
        NULLIF(SUM(earned_exposure), 0), 2
    ) AS pure_premium
FROM analytics.pbi_fact_comparable_claims
GROUP BY year
ORDER BY year;

\echo
\echo === COMPARABLE ACQUISITION ===

SELECT
    *,
    ROUND(100.0 * bound / NULLIF(resolved_quoted, 0), 2)
        AS quote_to_bind_pct
FROM cohort_acquisition_actual
ORDER BY year;

\echo
\echo === COMPARABLE NEW BUSINESS ===

SELECT
    year,
    COUNT(*) AS policy_terms,
    SUM(claim_count) AS claims,
    SUM(earned_premium) AS earned_premium,
    ROUND(
        100 * SUM(incurred_indemnity + incurred_lae)
        / NULLIF(SUM(earned_premium), 0), 2
    ) AS loss_ratio_pct
FROM analytics.pbi_fact_comparable_new_business
GROUP BY year
ORDER BY year;

\echo PASS: Comparable reporting sources validated.
