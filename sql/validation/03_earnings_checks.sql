-- Import independently calculated reference records.

CREATE TEMP TABLE expected_monthly_earnings (
    LIKE analytics.monthly_earnings INCLUDING INDEXES
) ON COMMIT DROP;

\copy expected_monthly_earnings FROM 'private/earnings-validation/monthly_earnings.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')

CREATE TEMP TABLE expected_monthly_balances (
    month_start date PRIMARY KEY,
    written_premium numeric(18,2),
    earned_premium numeric(18,2),
    opening_unearned_premium numeric(18,2),
    closing_unearned_premium numeric(18,2)
) ON COMMIT DROP;

\copy expected_monthly_balances FROM 'private/earnings-validation/monthly_balances.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')

DO $$
DECLARE
    history date;
    cutoff date;
    final_calendar_date date;
    expected_days bigint;
    actual_days bigint;
BEGIN
    SELECT history_start, valuation_date
    INTO history, cutoff
    FROM transformation_context;

    SELECT GREATEST(
        cutoff,
        MAX(scheduled_expiry_date)
    )
    INTO final_calendar_date
    FROM insurance.policy_terms;

    expected_days := final_calendar_date - history + 1;

    SELECT COUNT(*)
    INTO actual_days
    FROM analytics.calendar;

    IF actual_days <> expected_days
       OR (
           SELECT MIN(calendar_date)
           FROM analytics.calendar
       ) <> history
       OR (
           SELECT MAX(calendar_date)
           FROM analytics.calendar
       ) <> final_calendar_date
    THEN
        RAISE EXCEPTION 'Calendar coverage mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Complete calendar coverage.';

    IF NOT EXISTS (
        SELECT 1
        FROM analytics.calendar
        WHERE calendar_date = DATE '2024-02-29'
          AND month_end = DATE '2024-02-29'
    ) THEN
        RAISE EXCEPTION 'Missing leap-day calendar record.';
    END IF;

    RAISE NOTICE 'PASS: Leap-year calendar.';

    -- Validate every policy-term/month record.

    IF EXISTS (
        SELECT *
        FROM expected_monthly_earnings

        EXCEPT ALL

        SELECT *
        FROM analytics.monthly_earnings
    ) OR EXISTS (
        SELECT *
        FROM analytics.monthly_earnings

        EXCEPT ALL

        SELECT *
        FROM expected_monthly_earnings
    ) THEN
        RAISE EXCEPTION
            'Python-to-SQL monthly earnings mismatch.';
    END IF;

    RAISE NOTICE
        'PASS: All monthly earnings records reconcile exactly.';

    -- No financial activity outside observed coverage months.

    IF EXISTS (
        SELECT 1
        FROM analytics.monthly_earnings e
        JOIN insurance.policy_terms t
          ON t.policy_term_id = e.policy_term_id
        WHERE e.active_days <= 0
           OR e.month_start >
              DATE_TRUNC('month', cutoff)::date
           OR e.month_start >= COALESCE(
               t.cancellation_date,
               t.scheduled_expiry_date
           )
           OR e.active_days > (
               (
                   e.month_start + INTERVAL '1 month'
               )::date - e.month_start
           )
           OR e.earned_exposure <= 0
           OR e.earned_premium < 0
    ) THEN
        RAISE EXCEPTION 'Invalid monthly earnings record.';
    END IF;

    RAISE NOTICE 'PASS: Monthly earnings coverage boundaries.';

    -- Each term's observed written premium must reconcile
    -- to earned premium and remaining unearned premium.

    IF EXISTS (
        WITH written AS (
            SELECT
                policy_term_id,
                SUM(written_premium_amount) AS amount
            FROM insurance.premium_transactions
            GROUP BY policy_term_id
        ),

        earned AS (
            SELECT
                policy_term_id,
                SUM(earned_premium) AS amount
            FROM analytics.monthly_earnings
            GROUP BY policy_term_id
        )

        SELECT 1
        FROM insurance.policy_terms t
        LEFT JOIN written w USING (policy_term_id)
        LEFT JOIN earned e USING (policy_term_id)
        WHERE w.amount IS NULL
           OR w.amount - COALESCE(e.amount, 0) < 0
           OR (
               COALESCE(
                   t.cancellation_date,
                   t.scheduled_expiry_date
               ) <= cutoff + 1
               AND w.amount <> COALESCE(e.amount, 0)
           )
    ) THEN
        RAISE EXCEPTION 'Policy-term premium balance failure.';
    END IF;

    RAISE NOTICE
        'PASS: Policy-term earned and unearned premium balances.';

    -- Reconcile every monthly portfolio balance to Python.

    IF EXISTS (
        SELECT *
        FROM expected_monthly_balances

        EXCEPT ALL

        SELECT *
        FROM analytics.monthly_premium_balances
    ) OR EXISTS (
        SELECT *
        FROM analytics.monthly_premium_balances

        EXCEPT ALL

        SELECT *
        FROM expected_monthly_balances
    ) THEN
        RAISE EXCEPTION 'Monthly premium balance mismatch.';
    END IF;

    RAISE NOTICE
        'PASS: All monthly portfolio premium balances reconcile.';

    IF EXISTS (
        SELECT 1
        FROM analytics.monthly_premium_balances
        WHERE closing_unearned_premium < 0
           OR closing_unearned_premium <>
              opening_unearned_premium
              + written_premium
              - earned_premium
    ) THEN
        RAISE EXCEPTION 'Premium roll-forward failure.';
    END IF;

    RAISE NOTICE 'PASS: Monthly unearned premium roll-forward.';
END
$$;

-- Record the size and financial totals of derived tables.

SELECT COUNT(*) AS calendar_records
FROM analytics.calendar;

SELECT
    COUNT(*) AS monthly_earnings_records,
    SUM(active_days) AS active_coverage_days,
    ROUND(SUM(earned_exposure), 6) AS earned_exposure,
    SUM(earned_premium) AS earned_premium
FROM analytics.monthly_earnings;

SELECT
    SUM(written_premium) AS total_written_premium,
    SUM(earned_premium) AS total_earned_premium,
    SUM(written_premium - earned_premium)
        AS closing_unearned_premium
FROM analytics.monthly_premium_balances;

-- Annual premium roll-forwards include the historical year.

SELECT
    EXTRACT(YEAR FROM month_start)::integer AS year,

    (
        ARRAY_AGG(
            opening_unearned_premium
            ORDER BY month_start
        )
    )[1] AS opening_unearned_premium,

    SUM(written_premium) AS written_premium,

    SUM(earned_premium) AS earned_premium,

    (
        ARRAY_AGG(
            closing_unearned_premium
            ORDER BY month_start DESC
        )
    )[1] AS closing_unearned_premium

FROM analytics.monthly_premium_balances
GROUP BY 1
ORDER BY 1;

\echo PASS: All analytical transformation checks completed.
