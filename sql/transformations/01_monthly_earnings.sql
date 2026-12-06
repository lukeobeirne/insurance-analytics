\set ON_ERROR_STOP on

BEGIN;

CREATE TEMP TABLE transformation_context
ON COMMIT DROP AS
SELECT
    :'history_start'::date AS history_start,
    :'valuation_date'::date AS valuation_date;

DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM analytics.calendar
    ) OR EXISTS (
        SELECT 1 FROM analytics.monthly_earnings
    ) THEN
        RAISE EXCEPTION 'Derived tables are already populated.';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM insurance.policy_terms
    ) THEN
        RAISE EXCEPTION 'Source data has not been loaded.';
    END IF;

    RAISE NOTICE 'PASS: Transformation preconditions.';
END
$$;

-- Calendar dimension extends through the latest scheduled expiry.

WITH boundaries AS (
    SELECT
        ctx.history_start AS first_date,
        GREATEST(
            ctx.valuation_date,
            (
                SELECT MAX(scheduled_expiry_date)
                FROM insurance.policy_terms
            )
        ) AS last_date
    FROM transformation_context ctx
),

dates AS (
    SELECT generated::date AS calendar_date
    FROM boundaries b
    CROSS JOIN LATERAL GENERATE_SERIES(
        b.first_date::timestamp,
        b.last_date::timestamp,
        INTERVAL '1 day'
    ) generated
)

INSERT INTO analytics.calendar (
    calendar_date,
    calendar_year,
    calendar_quarter,
    calendar_month,
    month_start,
    month_end,
    year_start,
    year_end
)

SELECT
    calendar_date,
    EXTRACT(YEAR FROM calendar_date)::integer,
    EXTRACT(QUARTER FROM calendar_date)::integer,
    EXTRACT(MONTH FROM calendar_date)::integer,
    DATE_TRUNC('month', calendar_date)::date,
    (
        DATE_TRUNC('month', calendar_date)
        + INTERVAL '1 month - 1 day'
    )::date,
    DATE_TRUNC('year', calendar_date)::date,
    (
        DATE_TRUNC('year', calendar_date)
        + INTERVAL '1 year - 1 day'
    )::date
FROM dates
ORDER BY calendar_date;

-- Construct active coverage intervals.

WITH term_bounds AS (
    SELECT
        t.policy_term_id,
        GREATEST(
            t.inception_date,
            ctx.history_start
        ) AS active_start,
        LEAST(
            COALESCE(
                t.cancellation_date,
                t.scheduled_expiry_date
            ),
            ctx.valuation_date + 1
        ) AS active_end
    FROM insurance.policy_terms t
    CROSS JOIN transformation_context ctx
),

-- Expand each term only into months with active coverage.

term_months AS (
    SELECT
        t.policy_term_id,
        m.month_start::date AS month_start,
        GREATEST(
            t.active_start,
            m.month_start::date
        ) AS interval_start,
        LEAST(
            t.active_end,
            (
                m.month_start + INTERVAL '1 month'
            )::date
        ) AS interval_end
    FROM term_bounds t
    CROSS JOIN LATERAL GENERATE_SERIES(
        DATE_TRUNC('month', t.active_start::timestamp),
        DATE_TRUNC(
            'month',
            (t.active_end - 1)::timestamp
        ),
        INTERVAL '1 month'
    ) AS m(month_start)
    WHERE t.active_end > t.active_start
),

coverage AS (
    SELECT
        *,
        interval_end - interval_start AS active_days,
        MAKE_DATE(
            EXTRACT(YEAR FROM month_start)::integer + 1,
            1, 1
        ) - MAKE_DATE(
            EXTRACT(YEAR FROM month_start)::integer,
            1, 1
        ) AS year_days
    FROM term_months
),

-- Allocate original transactions over active coverage.
-- Cancellation credits reverse the unearned remainder.
-- They are not independently prorated.

premium_allocations AS (
    SELECT
        c.policy_term_id,
        c.month_start,
        c.active_days,
        c.year_days,
        SUM(
            ROUND(
                p.written_premium_amount
                * GREATEST(
                    0,
                    LEAST(
                        p.effective_to - p.effective_from,
                        c.interval_end - p.effective_from
                    )
                )::numeric
                / (p.effective_to - p.effective_from),
                2
            )
            -
            ROUND(
                p.written_premium_amount
                * GREATEST(
                    0,
                    LEAST(
                        p.effective_to - p.effective_from,
                        c.interval_start - p.effective_from
                    )
                )::numeric
                / (p.effective_to - p.effective_from),
                2
            )
        ) AS earned_premium
    FROM coverage c
    JOIN insurance.premium_transactions p
      ON p.policy_term_id = c.policy_term_id
     AND p.transaction_type <> 'cancellation'
    GROUP BY
        c.policy_term_id,
        c.month_start,
        c.active_days,
        c.year_days
)

INSERT INTO analytics.monthly_earnings (
    policy_term_id,
    month_start,
    active_days,
    earned_exposure,
    earned_premium
)

SELECT
    policy_term_id,
    month_start,
    active_days,
    ROUND(active_days::numeric / year_days, 12),
    earned_premium
FROM premium_allocations;

\ir ../views/01_premium_balances.sql
\ir ../validation/03_earnings_checks.sql

COMMIT;

ANALYZE analytics.calendar;
ANALYZE analytics.monthly_earnings;

\echo Analytical transformations completed successfully.
