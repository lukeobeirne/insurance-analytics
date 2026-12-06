DO $$
DECLARE
    d record;
    f record;
    k record;

    actual_count bigint;
    unique_count bigint;
    invalid boolean;

BEGIN

    -- Verify dimension cardinality and unique keys.

    FOR d IN
        SELECT *
        FROM (
            VALUES
                ('pbi_dim_year', 'year', 4),
                ('pbi_dim_month', 'month_start', 48),
                ('pbi_dim_product', 'product_id', 3),
                ('pbi_dim_region', 'region_id', 5),
                ('pbi_dim_broker', 'broker_id', 50),
                ('pbi_dim_risk', 'risk_segment', 3)
        ) AS v (
            view_name,
            key_name,
            expected_count
        )
    LOOP

        EXECUTE format(
            'SELECT COUNT(*), COUNT(DISTINCT %I)
             FROM analytics.%I',
            d.key_name,
            d.view_name
        )
        INTO actual_count, unique_count;

        IF actual_count <> d.expected_count
           OR unique_count <> actual_count THEN

            RAISE EXCEPTION
                'Invalid dimension: %',
                d.view_name;
        END IF;

        RAISE NOTICE
            'PASS: % - % unique keys.',
            d.view_name,
            actual_count;

    END LOOP;


    -- Verify all facts preserve the independently validated
    -- source populations and reference valid dimension keys.

    FOR f IN
        SELECT *
        FROM (
            VALUES
                (
                    'pbi_fact_profitability',
                    720,
                    'month_start',
                    'pbi_dim_month',
                    'month_start',
                    FALSE,
                    FALSE
                ),
                (
                    'pbi_fact_claims',
                    3867,
                    'accident_month',
                    'pbi_dim_month',
                    'month_start',
                    TRUE,
                    TRUE
                ),
                (
                    'pbi_fact_underwriting_exposure',
                    125855,
                    'month_start',
                    'pbi_dim_month',
                    'month_start',
                    TRUE,
                    TRUE
                ),
                (
                    'pbi_fact_submissions',
                    100000,
                    'submission_month',
                    'pbi_dim_month',
                    'month_start',
                    TRUE,
                    TRUE
                ),
                (
                    'pbi_fact_renewals',
                    33068,
                    'renewal_month',
                    'pbi_dim_month',
                    'month_start',
                    TRUE,
                    TRUE
                ),
                (
                    'pbi_fact_policy_movements',
                    80779,
                    'month_start',
                    'pbi_dim_month',
                    'month_start',
                    TRUE,
                    TRUE
                ),
                (
                    'pbi_fact_annual_activity',
                    7631,
                    'year',
                    'pbi_dim_year',
                    'year',
                    TRUE,
                    TRUE
                )
        ) AS v (
            fact_name,
            expected_count,
            time_column,
            time_dimension,
            time_key,
            has_broker,
            has_risk
        )
    LOOP

        EXECUTE format(
            'SELECT COUNT(*) FROM analytics.%I',
            f.fact_name
        )
        INTO actual_count;

        IF actual_count <> f.expected_count THEN

            RAISE EXCEPTION
                'Unexpected fact population: % - %',
                f.fact_name,
                actual_count;

        END IF;

        RAISE NOTICE
            'PASS: % - % records.',
            f.fact_name,
            actual_count;


        FOR k IN

            SELECT
                f.time_column AS fact_key,
                f.time_dimension AS dim_name,
                f.time_key AS dim_key

            UNION ALL

            SELECT
                'product_id',
                'pbi_dim_product',
                'product_id'

            UNION ALL

            SELECT
                'region_id',
                'pbi_dim_region',
                'region_id'

            UNION ALL

            SELECT
                'broker_id',
                'pbi_dim_broker',
                'broker_id'

            WHERE f.has_broker

            UNION ALL

            SELECT
                'risk_segment',
                'pbi_dim_risk',
                'risk_segment'

            WHERE f.has_risk

        LOOP

            EXECUTE format(
                'SELECT EXISTS (
                    SELECT 1
                    FROM analytics.%I a
                    LEFT JOIN analytics.%I b
                        ON a.%I = b.%I
                    WHERE b.%I IS NULL
                )',
                f.fact_name,
                k.dim_name,
                k.fact_key,
                k.dim_key,
                k.dim_key
            )
            INTO invalid;

            IF invalid THEN

                RAISE EXCEPTION
                    'Unmatched dimension key: %.%',
                    f.fact_name,
                    k.fact_key;

            END IF;

        END LOOP;

        RAISE NOTICE
            'PASS: % dimension relationships.',
            f.fact_name;

    END LOOP;


    -- Verify year-to-month dimension relationship.

    IF EXISTS (
        SELECT 1

        FROM analytics.pbi_dim_month m

        LEFT JOIN analytics.pbi_dim_year y
          ON y.year = m.year

        WHERE y.year IS NULL
    ) THEN

        RAISE EXCEPTION 'Invalid month-to-year relationship.';

    END IF;

    RAISE NOTICE 'PASS: Year-to-month dimension relationship.';


    -- Verify the central 2025 financial controls from IA-001.

    IF NOT EXISTS (
        SELECT 1

        FROM analytics.pbi_fact_profitability

        WHERE month_start >= DATE '2025-01-01'
          AND month_start < DATE '2026-01-01'

        HAVING SUM(written_premium) = 60853444.36
           AND SUM(earned_premium) = 52628577.87
           AND SUM(total_incurred) = 38752052.40
           AND SUM(total_underwriting_expenses) = 14810151.43
           AND SUM(underwriting_result) = -933625.96
    ) THEN

        RAISE EXCEPTION '2025 profitability controls failed.';

    END IF;

    RAISE NOTICE 'PASS: 2025 profitability controls.';


    -- Reconcile claim detail with the matched exposure fact.

    IF EXISTS (
        WITH detail AS (
            SELECT
                accident_month AS month_start,
                product_id,
                region_id,

                COUNT(*) AS claim_count,

                SUM(incurred_indemnity)
                    AS incurred_indemnity,

                SUM(incurred_lae)
                    AS incurred_lae

            FROM analytics.pbi_fact_claims

            GROUP BY 1, 2, 3
        ),

        exposure AS (
            SELECT
                month_start,
                product_id,
                region_id,
                SUM(claim_count) AS claim_count,
                SUM(incurred_indemnity) AS incurred_indemnity,
                SUM(incurred_lae) AS incurred_lae

            FROM analytics.pbi_fact_underwriting_exposure

            GROUP BY 1, 2, 3

            HAVING SUM(claim_count) > 0
        )

        SELECT * FROM detail
        EXCEPT ALL
        SELECT * FROM exposure
    ) THEN

        RAISE EXCEPTION 'Claims reporting reconciliation failed.';

    END IF;

    RAISE NOTICE 'PASS: Claims reporting reconciliation.';


    -- Verify 2025 submission cohort.

    IF NOT EXISTS (
        SELECT 1

        FROM analytics.pbi_fact_submissions

        WHERE submission_month >= DATE '2025-01-01'
          AND submission_month < DATE '2026-01-01'

        HAVING SUM(submission_count) = 31000
           AND SUM(bound_count) = 9323
           AND SUM(pending_count) = 2164
    ) THEN

        RAISE EXCEPTION '2025 submission controls failed.';

    END IF;

    RAISE NOTICE 'PASS: 2025 submission controls.';


    -- Verify 2025 renewal controls.

    IF NOT EXISTS (
        SELECT 1

        FROM analytics.pbi_fact_renewals

        WHERE renewal_month >= DATE '2025-01-01'
          AND renewal_month < DATE '2026-01-01'

        HAVING SUM(eligible_count) = 16711
           AND SUM(resolved_count) = 16662
           AND SUM(renewed_count) = 12334
           AND SUM(pending_count) = 49
    ) THEN

        RAISE EXCEPTION '2025 renewal controls failed.';

    END IF;

    RAISE NOTICE 'PASS: 2025 renewal controls.';


    -- Verify matched renewal premium populations.

    IF EXISTS (
        SELECT 1

        FROM analytics.pbi_fact_renewals

        WHERE (
            offered_count = 1
            AND prior_offered_premium
                IS DISTINCT FROM prior_initial_premium
        )

        OR (
            offered_count = 0
            AND prior_offered_premium IS NOT NULL
        )

        OR (
            renewed_count = 1
            AND prior_accepted_premium
                IS DISTINCT FROM prior_initial_premium
        )

        OR (
            renewed_count = 0
            AND prior_accepted_premium IS NOT NULL
        )

        OR (
            offered_count = 0
            AND offer_change_band <> 'No offer'
        )
    ) THEN

        RAISE EXCEPTION 'Invalid renewal reporting population.';

    END IF;

    RAISE NOTICE 'PASS: Matched renewal premium denominators.';


    -- Verify period-end snapshot, not a sum across months.

    IF (
        SELECT SUM(closing_in_force)

        FROM analytics.pbi_fact_policy_movements

        WHERE month_start = DATE '2025-12-01'
    ) IS DISTINCT FROM 22057::numeric THEN

        RAISE EXCEPTION 'December in-force control failed.';

    END IF;

    RAISE NOTICE 'PASS: December 2025 in-force snapshot.';


    -- Verify the annual cancellation population.

    IF NOT EXISTS (
        SELECT 1

        FROM analytics.pbi_fact_annual_activity

        WHERE year = 2025

        HAVING SUM(active_terms) = 39760
           AND SUM(cancelled_active_terms) = 1026
           AND SUM(opening_boundary_cancellations) = 3
    ) THEN

        RAISE EXCEPTION '2025 cancellation controls failed.';

    END IF;

    RAISE NOTICE 'PASS: 2025 cancellation controls.';

END
$$;


\echo
\echo === POWER BI REPORTING INTERFACE ===

SELECT
    table_schema,
    table_name

FROM information_schema.views

WHERE table_schema = 'analytics'
  AND table_name LIKE 'pbi\_%' ESCAPE '\'

ORDER BY table_name;


\echo
\echo === ANNUAL POWER BI FINANCIAL CONTROLS ===

SELECT
    EXTRACT(YEAR FROM month_start)::integer AS year,

    SUM(written_premium) AS written_premium,
    SUM(earned_premium) AS earned_premium,
    SUM(total_incurred) AS total_incurred,
    SUM(total_underwriting_expenses) AS expenses,
    SUM(underwriting_result) AS underwriting_result,

    ROUND(
        100 * (
            SUM(total_incurred)
            + SUM(total_underwriting_expenses)
        )
        / NULLIF(SUM(earned_premium), 0),
        2
    ) AS combined_ratio_pct

FROM analytics.pbi_fact_profitability

GROUP BY 1
ORDER BY 1;

\echo PASS: Power BI reporting interface validated.
