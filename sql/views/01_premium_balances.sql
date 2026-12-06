-- Portfolio-level monthly financial movements and balances.
-- Expense records define the complete observed monthly spine.

CREATE VIEW analytics.monthly_premium_balances AS

WITH reporting_bounds AS (
    SELECT
        MIN(month_start) AS first_month,
        MAX(month_start) AS last_month
    FROM insurance.expenses
),

reporting_months AS (
    SELECT c.calendar_date AS month_start
    FROM analytics.calendar c
    CROSS JOIN reporting_bounds b
    WHERE c.calendar_date = c.month_start
      AND c.calendar_date BETWEEN
          b.first_month AND b.last_month
),

written AS (
    SELECT
        DATE_TRUNC('month', booking_date)::date AS month_start,
        SUM(written_premium_amount) AS written_premium
    FROM insurance.premium_transactions
    GROUP BY 1
),

earned AS (
    SELECT
        month_start,
        SUM(earned_premium) AS earned_premium
    FROM analytics.monthly_earnings
    GROUP BY month_start
),

movements AS (
    SELECT
        m.month_start,
        COALESCE(w.written_premium, 0) AS written_premium,
        COALESCE(e.earned_premium, 0) AS earned_premium
    FROM reporting_months m
    LEFT JOIN written w USING (month_start)
    LEFT JOIN earned e USING (month_start)
),

balances AS (
    SELECT
        *,
        SUM(written_premium - earned_premium) OVER (
            ORDER BY month_start
            ROWS BETWEEN UNBOUNDED PRECEDING
                AND CURRENT ROW
        ) AS closing_unearned_premium
    FROM movements
)

SELECT
    month_start,
    written_premium,
    earned_premium,
    closing_unearned_premium
        - written_premium
        + earned_premium AS opening_unearned_premium,
    closing_unearned_premium
FROM balances;

COMMENT ON VIEW analytics.monthly_premium_balances IS
    'Portfolio monthly premium flows and unearned premium balances.';
