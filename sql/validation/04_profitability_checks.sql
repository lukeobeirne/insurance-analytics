CREATE TEMP TABLE portfolio_reference (
    month_start date,
    product_id integer,
    region_id integer,
    written_premium numeric,
    earned_premium numeric,
    active_days bigint,
    earned_exposure numeric,
    paid_indemnity numeric,
    indemnity_reserve_movement numeric,
    paid_lae numeric,
    lae_reserve_movement numeric,
    commission_expense numeric,
    underwriting_expense numeric,
    administration_expense numeric,
    incurred_indemnity numeric,
    incurred_lae numeric,
    total_incurred numeric,
    total_underwriting_expenses numeric,
    underwriting_result numeric
) ON COMMIT DROP;

\copy portfolio_reference FROM 'private/profitability-validation/monthly_portfolio.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')

CREATE TEMP VIEW portfolio_actual AS
SELECT
    month_start,
    product_id,
    region_id,
    written_premium,
    earned_premium,
    active_days,
    earned_exposure,
    paid_indemnity,
    indemnity_reserve_movement,
    paid_lae,
    lae_reserve_movement,
    commission_expense,
    underwriting_expense,
    administration_expense,
    incurred_indemnity,
    incurred_lae,
    total_incurred,
    total_underwriting_expenses,
    underwriting_result
FROM analytics.v_monthly_profitability;

DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM portfolio_actual
        GROUP BY month_start, product_id, region_id
        HAVING COUNT(*) <> 1
    ) THEN
        RAISE EXCEPTION 'Duplicate financial reporting grain.';
    END IF;

    RAISE NOTICE 'PASS: Unique financial reporting grain.';

    IF EXISTS (
        SELECT month_start, product_id, region_id
        FROM portfolio_actual

        EXCEPT

        SELECT month_start, product_id, region_id
        FROM insurance.expenses
    ) OR EXISTS (
        SELECT month_start, product_id, region_id
        FROM insurance.expenses

        EXCEPT

        SELECT month_start, product_id, region_id
        FROM portfolio_actual
    ) THEN
        RAISE EXCEPTION 'Financial reporting population mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Complete monthly reporting population.';

    IF EXISTS (
        SELECT * FROM portfolio_actual
        EXCEPT ALL
        SELECT * FROM portfolio_reference
    ) OR EXISTS (
        SELECT * FROM portfolio_reference
        EXCEPT ALL
        SELECT * FROM portfolio_actual
    ) THEN
        RAISE EXCEPTION 'Python-to-SQL financial reconciliation failed.';
    END IF;

    RAISE NOTICE 'PASS: All monthly financial measures reconcile.';

    IF (
        SELECT SUM(written_premium)
        FROM portfolio_actual
    ) IS DISTINCT FROM (
        SELECT SUM(written_premium_amount)
        FROM insurance.premium_transactions
    ) THEN
        RAISE EXCEPTION 'Written premium total mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Written premium control total.';

    IF (
        SELECT SUM(earned_premium)
        FROM portfolio_actual
    ) IS DISTINCT FROM (
        SELECT SUM(earned_premium)
        FROM analytics.monthly_earnings
    ) THEN
        RAISE EXCEPTION 'Earned premium total mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Earned premium control total.';

    IF (
        SELECT SUM(total_incurred)
        FROM portfolio_actual
    ) IS DISTINCT FROM (
        SELECT SUM(amount)
        FROM insurance.claim_transactions
    ) THEN
        RAISE EXCEPTION 'Claim financial total mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Incurred claim control total.';

    IF (
        SELECT SUM(total_underwriting_expenses)
        FROM portfolio_actual
    ) IS DISTINCT FROM (
        SELECT SUM(amount)
        FROM insurance.expenses
    ) THEN
        RAISE EXCEPTION 'Expense total mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Underwriting expense control total.';

    IF EXISTS (
        SELECT 1
        FROM analytics.v_monthly_profitability
        WHERE earned_premium = 0
          AND (
              reported_loss_ratio IS NOT NULL
              OR expense_ratio IS NOT NULL
              OR reported_combined_ratio IS NOT NULL
              OR underwriting_margin IS NOT NULL
          )
    ) THEN
        RAISE EXCEPTION 'Undefined ratio incorrectly populated.';
    END IF;

    RAISE NOTICE 'PASS: Zero-denominator handling.';

    IF EXISTS (
        SELECT 1
        FROM analytics.v_monthly_profitability
        WHERE earned_premium <> 0
          AND (
              ABS(
                  reported_combined_ratio
                  - reported_loss_ratio
                  - expense_ratio
              ) > 0.0000000001

              OR ABS(
                  underwriting_margin
                  + reported_combined_ratio
                  - 1
              ) > 0.0000000001
          )
    ) THEN
        RAISE EXCEPTION 'Financial ratio identity failure.';
    END IF;

    RAISE NOTICE 'PASS: Financial ratio identities.';
END
$$;

SELECT
    COUNT(*) AS reconciled_monthly_segments
FROM portfolio_actual;

SELECT
    EXTRACT(YEAR FROM month_start)::integer AS year,

    SUM(written_premium) AS written_premium,
    SUM(earned_premium) AS earned_premium,

    ROUND(
        SUM(earned_exposure), 6
    ) AS earned_exposure,

    SUM(total_incurred) AS total_incurred,

    SUM(total_underwriting_expenses)
        AS underwriting_expenses,

    SUM(underwriting_result)
        AS underwriting_result,

    ROUND(
        100 * SUM(total_incurred)
        / NULLIF(SUM(earned_premium), 0),
        2
    ) AS loss_ratio_pct,

    ROUND(
        100 * SUM(total_underwriting_expenses)
        / NULLIF(SUM(earned_premium), 0),
        2
    ) AS expense_ratio_pct,

    ROUND(
        100 * (
            SUM(total_incurred)
            + SUM(total_underwriting_expenses)
        ) / NULLIF(SUM(earned_premium), 0),
        2
    ) AS combined_ratio_pct

FROM portfolio_actual
GROUP BY 1
ORDER BY 1;

DROP VIEW portfolio_actual;

\echo PASS: Portfolio profitability reconciliation completed.
