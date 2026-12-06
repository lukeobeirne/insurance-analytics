CREATE TEMP TABLE renewal_reference
ON COMMIT DROP AS
SELECT *
FROM analytics.v_renewal_performance
WITH NO DATA;

\copy renewal_reference FROM 'private/retention-validation/renewal_performance.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')


CREATE TEMP TABLE movement_reference
ON COMMIT DROP AS
SELECT *
FROM analytics.v_monthly_policy_movements
WITH NO DATA;

\copy movement_reference FROM 'private/retention-validation/monthly_policy_movements.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')


CREATE TEMP TABLE activity_reference
ON COMMIT DROP AS
SELECT *
FROM analytics.v_annual_policy_activity
WITH NO DATA;

\copy activity_reference FROM 'private/retention-validation/annual_policy_activity.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')


DO $$
BEGIN

    IF EXISTS (
        SELECT * FROM analytics.v_renewal_performance
        EXCEPT ALL
        SELECT * FROM renewal_reference
    ) OR EXISTS (
        SELECT * FROM renewal_reference
        EXCEPT ALL
        SELECT * FROM analytics.v_renewal_performance
    ) THEN
        RAISE EXCEPTION 'Renewal reconciliation failed.';
    END IF;

    RAISE NOTICE 'PASS: Every renewal opportunity reconciles.';


    IF EXISTS (
        SELECT * FROM analytics.v_monthly_policy_movements
        EXCEPT ALL
        SELECT * FROM movement_reference
    ) OR EXISTS (
        SELECT * FROM movement_reference
        EXCEPT ALL
        SELECT * FROM analytics.v_monthly_policy_movements
    ) THEN
        RAISE EXCEPTION 'Monthly movement reconciliation failed.';
    END IF;

    RAISE NOTICE 'PASS: All monthly policy movements reconcile.';


    IF EXISTS (
        SELECT * FROM analytics.v_annual_policy_activity
        EXCEPT ALL
        SELECT * FROM activity_reference
    ) OR EXISTS (
        SELECT * FROM activity_reference
        EXCEPT ALL
        SELECT * FROM analytics.v_annual_policy_activity
    ) THEN
        RAISE EXCEPTION 'Annual activity reconciliation failed.';
    END IF;

    RAISE NOTICE 'PASS: Annual activity populations reconcile.';


    IF EXISTS (
        SELECT renewal_id
        FROM analytics.v_renewal_performance
        GROUP BY renewal_id
        HAVING COUNT(*) <> 1
    ) OR EXISTS (
        SELECT
            month_start,
            product_id,
            region_id,
            broker_id,
            risk_segment

        FROM analytics.v_monthly_policy_movements

        GROUP BY 1, 2, 3, 4, 5
        HAVING COUNT(*) <> 1
    ) OR EXISTS (
        SELECT
            year,
            product_id,
            region_id,
            broker_id,
            risk_segment

        FROM analytics.v_annual_policy_activity

        GROUP BY 1, 2, 3, 4, 5
        HAVING COUNT(*) <> 1
    ) THEN
        RAISE EXCEPTION 'Duplicate analytical grain.';
    END IF;

    RAISE NOTICE 'PASS: Unique analytical grains.';


    IF (
        SELECT COUNT(*)
        FROM analytics.v_renewal_performance
    ) IS DISTINCT FROM (
        SELECT COUNT(*)
        FROM insurance.renewal_outcomes
    ) THEN
        RAISE EXCEPTION 'Renewal population mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Complete eligible renewal population.';


    IF EXISTS (
        SELECT 1
        FROM analytics.v_renewal_performance

        WHERE eligible_count <>
            resolved_count + pending_count

           OR resolved_count <>
                renewed_count
                + customer_nonrenewal_count
                + insurer_nonrenewal_count

           OR renewed_count > resolved_offered_count
           OR resolved_offered_count > offered_count
           OR resolved_offered_count > resolved_count

           OR (
               renewed_count = 1
               AND renewed_initial_premium
                   IS DISTINCT FROM renewal_offer_premium
           )
    ) THEN
        RAISE EXCEPTION 'Invalid renewal funnel.';
    END IF;

    RAISE NOTICE 'PASS: Renewal funnel identities.';


    IF (
        SELECT SUM(renewed_count)
        FROM analytics.v_renewal_performance
    ) IS DISTINCT FROM (
        SELECT COUNT(*)
        FROM insurance.policy_terms
        WHERE business_type = 'renewal'
    ) THEN
        RAISE EXCEPTION 'Renewed policy population mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Renewal-to-policy-term reconciliation.';


    IF EXISTS (
        SELECT 1
        FROM analytics.v_monthly_policy_movements

        WHERE opening_in_force
            + new_business_terms
            + renewal_terms
            - cancelled_terms
            - expired_terms
            <> closing_in_force
    ) THEN
        RAISE EXCEPTION 'Policy movement bridge mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Every monthly policy movement bridge.';


    IF EXISTS (
        WITH portfolio AS (
            SELECT
                month_start,
                SUM(opening_in_force) AS opening,
                SUM(closing_in_force) AS closing

            FROM analytics.v_monthly_policy_movements

            GROUP BY month_start
        ),

        continuity AS (
            SELECT
                *,
                LAG(closing, 1, 0::numeric)
                    OVER (ORDER BY month_start)
                    AS previous_closing

            FROM portfolio
        )

        SELECT 1
        FROM continuity
        WHERE opening <> previous_closing
    ) THEN
        RAISE EXCEPTION 'Monthly in-force continuity failure.';
    END IF;

    RAISE NOTICE 'PASS: Monthly in-force continuity.';


    IF (
        SELECT SUM(new_business_terms + renewal_terms)
        FROM analytics.v_monthly_policy_movements
    ) IS DISTINCT FROM (
        SELECT COUNT(*) FROM insurance.policy_terms
    ) OR (
        SELECT SUM(cancelled_terms)
        FROM analytics.v_monthly_policy_movements
    ) IS DISTINCT FROM (
        SELECT COUNT(*)
        FROM insurance.policy_terms
        WHERE cancellation_date IS NOT NULL
    ) THEN
        RAISE EXCEPTION 'Policy movement source totals mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Inception and cancellation source totals.';


    IF (
        SELECT SUM(cancelled_terms)
        FROM analytics.v_monthly_policy_movements
    ) IS DISTINCT FROM (
        SELECT SUM(
            cancelled_active_terms
            + opening_boundary_cancellations
        )
        FROM analytics.v_annual_policy_activity
    ) THEN
        RAISE EXCEPTION 'Annual cancellation reconciliation failed.';
    END IF;

    RAISE NOTICE 'PASS: Annual cancellation reconciliation.';


    IF EXISTS (
        SELECT 1
        FROM analytics.v_annual_policy_activity

        WHERE cancelled_active_terms > active_terms
           OR active_terms < 0
           OR cancelled_active_terms < 0
           OR opening_boundary_cancellations < 0
    ) THEN
        RAISE EXCEPTION 'Invalid annual activity measures.';
    END IF;

    RAISE NOTICE 'PASS: Annual cancellation denominator eligibility.';

END
$$;


-- Reconcile each month-end snapshot directly to distinct
-- policies active on the corresponding month-end date.

DO $$
BEGIN
    IF EXISTS (
        WITH months AS (
            SELECT DISTINCT
                month_start,
                month_end

            FROM analytics.calendar

            WHERE month_start <= (
                SELECT MAX(month_start)
                FROM analytics.v_monthly_policy_movements
            )
        ),

        expected AS (
            SELECT
                m.month_start,
                COUNT(DISTINCT t.policy_id)
                    AS in_force

            FROM months m

            LEFT JOIN insurance.policy_terms t
              ON t.inception_date <= m.month_end

             AND COALESCE(
                    t.cancellation_date,
                    t.scheduled_expiry_date
                 ) > m.month_end

            GROUP BY m.month_start
        ),

        actual AS (
            SELECT
                month_start,
                SUM(closing_in_force) AS in_force

            FROM analytics.v_monthly_policy_movements

            GROUP BY month_start
        )

        SELECT * FROM actual
        EXCEPT ALL
        SELECT * FROM expected
    ) THEN
        RAISE EXCEPTION 'Distinct in-force policy mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Distinct month-end in-force policies.';
END
$$;


\echo
\echo === ANNUAL RENEWAL PERFORMANCE ===

SELECT
    EXTRACT(YEAR FROM renewal_due_date)::integer AS year,

    SUM(eligible_count) AS eligible,
    SUM(resolved_count) AS resolved,
    SUM(pending_count) AS pending,
    SUM(renewed_count) AS renewed,

    SUM(customer_nonrenewal_count)
        AS customer_nonrenewal,

    SUM(insurer_nonrenewal_count)
        AS insurer_nonrenewal,

    ROUND(
        100.0 * SUM(renewed_count)
        / NULLIF(SUM(resolved_count), 0),
        2
    ) AS retention_pct,

    ROUND(
        100.0 * SUM(renewed_count)
        / NULLIF(SUM(resolved_offered_count), 0),
        2
    ) AS resolved_offer_acceptance_pct,

    ROUND(
        100 * SUM(accepted_premium_change)
        / NULLIF(
            SUM(prior_initial_premium) FILTER (
                WHERE renewed_count = 1
            ),
            0
        ),
        2
    ) AS accepted_premium_change_pct

FROM analytics.v_renewal_performance

GROUP BY 1
ORDER BY 1;


\echo
\echo === ANNUAL PORTFOLIO MOVEMENT BRIDGE ===

SELECT
    EXTRACT(YEAR FROM month_start)::integer AS year,

    SUM(opening_in_force) FILTER (
        WHERE EXTRACT(MONTH FROM month_start) = 1
    ) AS opening_in_force,

    SUM(new_business_terms) AS new_business,
    SUM(renewal_terms) AS renewals,
    SUM(cancelled_terms) AS cancellations,
    SUM(expired_terms) AS expirations,

    SUM(closing_in_force) FILTER (
        WHERE EXTRACT(MONTH FROM month_start) = 12
    ) AS closing_in_force

FROM analytics.v_monthly_policy_movements

GROUP BY 1
ORDER BY 1;


\echo
\echo === ANNUAL POLICY CANCELLATIONS ===

SELECT
    year,
    SUM(active_terms) AS active_terms,

    SUM(cancelled_active_terms)
        AS cancelled_active_terms,

    SUM(opening_boundary_cancellations)
        AS boundary_cancellations,

    ROUND(
        100.0 * SUM(cancelled_active_terms)
        / NULLIF(SUM(active_terms), 0),
        2
    ) AS cancellation_rate_pct

FROM analytics.v_annual_policy_activity

GROUP BY year
ORDER BY year;


\echo
\echo === ANALYTICAL POPULATIONS ===

SELECT
    (
        SELECT COUNT(*)
        FROM analytics.v_renewal_performance
    ) AS renewal_records,

    (
        SELECT COUNT(*)
        FROM analytics.v_monthly_policy_movements
    ) AS movement_records,

    (
        SELECT COUNT(*)
        FROM analytics.v_annual_policy_activity
    ) AS activity_records;

\echo PASS: Retention and growth reconciliation completed.
