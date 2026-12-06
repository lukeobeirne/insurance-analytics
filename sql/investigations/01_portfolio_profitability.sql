\set ON_ERROR_STOP on

BEGIN;

-- IA-001: Portfolio Performance and Profitability
-- Reporting period: 2023-2025
-- Valuation: December 31, 2025
-- All financial amounts are CAD.

-- 1. Establish annual portfolio performance.

CREATE TEMP TABLE ia001_annual
ON COMMIT DROP AS

SELECT
    EXTRACT(YEAR FROM month_start)::integer AS year,
    SUM(written_premium) AS written_premium,
    SUM(earned_premium) AS earned_premium,
    SUM(earned_exposure) AS earned_exposure,
    SUM(incurred_indemnity) AS incurred_indemnity,
    SUM(incurred_lae) AS incurred_lae,
    SUM(total_incurred) AS total_incurred,
    SUM(total_underwriting_expenses) AS expenses,
    SUM(underwriting_result) AS underwriting_result,

    100 * SUM(total_incurred)
        / NULLIF(SUM(earned_premium), 0)
        AS loss_ratio_pct,

    100 * SUM(total_underwriting_expenses)
        / NULLIF(SUM(earned_premium), 0)
        AS expense_ratio_pct,

    100 * (
        SUM(total_incurred)
        + SUM(total_underwriting_expenses)
    ) / NULLIF(SUM(earned_premium), 0)
        AS combined_ratio_pct

FROM analytics.v_monthly_profitability

WHERE month_start >= DATE '2023-01-01'
  AND month_start < DATE '2026-01-01'

GROUP BY 1;


-- 2. Calculate year-over-year changes.

CREATE TEMP TABLE ia001_annual_changes
ON COMMIT DROP AS

WITH previous AS (
    SELECT
        *,

        LAG(earned_premium) OVER (
            ORDER BY year
        ) AS prior_earned_premium,

        LAG(total_incurred) OVER (
            ORDER BY year
        ) AS prior_incurred,

        LAG(expenses) OVER (
            ORDER BY year
        ) AS prior_expenses,

        LAG(underwriting_result) OVER (
            ORDER BY year
        ) AS prior_result,

        LAG(loss_ratio_pct) OVER (
            ORDER BY year
        ) AS prior_loss_ratio,

        LAG(expense_ratio_pct) OVER (
            ORDER BY year
        ) AS prior_expense_ratio,

        LAG(combined_ratio_pct) OVER (
            ORDER BY year
        ) AS prior_combined_ratio

    FROM ia001_annual
)

SELECT
    year,

    earned_premium - prior_earned_premium
        AS earned_premium_change,

    100 * (
        earned_premium - prior_earned_premium
    ) / NULLIF(prior_earned_premium, 0)
        AS earned_premium_growth_pct,

    total_incurred - prior_incurred
        AS incurred_change,

    100 * (
        total_incurred - prior_incurred
    ) / NULLIF(prior_incurred, 0)
        AS incurred_growth_pct,

    expenses - prior_expenses
        AS expense_change,

    underwriting_result - prior_result
        AS result_change,

    loss_ratio_pct - prior_loss_ratio
        AS loss_ratio_change_pp,

    expense_ratio_pct - prior_expense_ratio
        AS expense_ratio_change_pp,

    combined_ratio_pct - prior_combined_ratio
        AS combined_ratio_change_pp

FROM previous
WHERE prior_earned_premium IS NOT NULL;


-- 3. Establish annual product/province segment performance.

CREATE TEMP TABLE ia001_segments
ON COMMIT DROP AS

SELECT
    EXTRACT(YEAR FROM v.month_start)::integer AS year,
    v.product_id,
    v.region_id,
    p.product_code,
    r.province_code,

    SUM(v.written_premium) AS written_premium,
    SUM(v.earned_premium) AS earned_premium,
    SUM(v.earned_exposure) AS earned_exposure,
    SUM(v.incurred_indemnity) AS incurred_indemnity,
    SUM(v.incurred_lae) AS incurred_lae,
    SUM(v.total_incurred) AS total_incurred,
    SUM(v.total_underwriting_expenses) AS expenses,
    SUM(v.underwriting_result) AS underwriting_result,

    SUM(v.total_incurred)
        / NULLIF(SUM(v.earned_premium), 0)
        AS loss_ratio,

    SUM(v.total_underwriting_expenses)
        / NULLIF(SUM(v.earned_premium), 0)
        AS expense_ratio,

    (
        SUM(v.total_incurred)
        + SUM(v.total_underwriting_expenses)
    ) / NULLIF(SUM(v.earned_premium), 0)
        AS combined_ratio

FROM analytics.v_monthly_profitability v

JOIN insurance.products p
  ON p.product_id = v.product_id

JOIN insurance.regions r
  ON r.region_id = v.region_id

WHERE v.month_start >= DATE '2023-01-01'
  AND v.month_start < DATE '2026-01-01'

GROUP BY 1, 2, 3, 4, 5;


-- 4. Isolate 2024-2025 segment contributions.

CREATE TEMP TABLE ia001_segment_bridge
ON COMMIT DROP AS

WITH comparison AS (
    SELECT
        b.product_code,
        b.province_code,

        a.earned_premium AS earned_2024,
        b.earned_premium AS earned_2025,

        a.total_incurred AS incurred_2024,
        b.total_incurred AS incurred_2025,

        a.expenses AS expenses_2024,
        b.expenses AS expenses_2025,

        a.underwriting_result AS result_2024,
        b.underwriting_result AS result_2025,

        a.loss_ratio AS loss_ratio_2024,
        b.loss_ratio AS loss_ratio_2025,

        a.expense_ratio AS expense_ratio_2024,
        b.expense_ratio AS expense_ratio_2025,

        a.combined_ratio AS combined_ratio_2024,
        b.combined_ratio AS combined_ratio_2025,

        a.earned_premium / NULLIF(
            (SELECT earned_premium
             FROM ia001_annual WHERE year = 2024),
            0
        ) AS weight_2024,

        b.earned_premium / NULLIF(
            (SELECT earned_premium
             FROM ia001_annual WHERE year = 2025),
            0
        ) AS weight_2025

    FROM ia001_segments a

    JOIN ia001_segments b
      ON b.product_id = a.product_id
     AND b.region_id = a.region_id

    WHERE a.year = 2024
      AND b.year = 2025
)

SELECT
    *,

    earned_2025 - earned_2024
        AS earned_premium_change,

    incurred_2025 - incurred_2024
        AS incurred_change,

    expenses_2025 - expenses_2024
        AS expense_change,

    result_2025 - result_2024
        AS result_change,

    100 * (
        combined_ratio_2025 - combined_ratio_2024
    ) AS segment_combined_ratio_change_pp,

    100 * (
        weight_2025 * combined_ratio_2025
        - weight_2024 * combined_ratio_2024
    ) AS portfolio_contribution_pp,

    -- Symmetric mix and within-segment decomposition.
    -- Average ratios isolate changes in premium weights.

    100 * (
        weight_2025 - weight_2024
    ) * (
        combined_ratio_2025 + combined_ratio_2024
    ) / 2 AS mix_effect_pp,

    -- Average weights isolate changes in segment performance.

    100 * (
        weight_2025 + weight_2024
    ) / 2 * (
        combined_ratio_2025 - combined_ratio_2024
    ) AS within_segment_effect_pp

FROM comparison;


-- 5. Aggregate performance by product and province.

CREATE TEMP TABLE ia001_dimension_performance
ON COMMIT DROP AS

WITH dimensions AS (
    SELECT
        year,
        'product'::text AS dimension,
        product_code AS segment,
        earned_premium,
        total_incurred,
        expenses,
        underwriting_result
    FROM ia001_segments

    UNION ALL

    SELECT
        year,
        'province'::text AS dimension,
        province_code AS segment,
        earned_premium,
        total_incurred,
        expenses,
        underwriting_result
    FROM ia001_segments
)

SELECT
    year,
    dimension,
    segment,

    SUM(earned_premium) AS earned_premium,
    SUM(total_incurred) AS total_incurred,
    SUM(expenses) AS expenses,
    SUM(underwriting_result) AS underwriting_result,

    100 * SUM(total_incurred)
        / NULLIF(SUM(earned_premium), 0)
        AS loss_ratio_pct,

    100 * SUM(expenses)
        / NULLIF(SUM(earned_premium), 0)
        AS expense_ratio_pct,

    100 * (
        SUM(total_incurred) + SUM(expenses)
    ) / NULLIF(SUM(earned_premium), 0)
        AS combined_ratio_pct

FROM dimensions

GROUP BY 1, 2, 3;


-- 6. Monthly portfolio performance.

CREATE TEMP TABLE ia001_monthly
ON COMMIT DROP AS

SELECT
    month_start,
    SUM(written_premium) AS written_premium,
    SUM(earned_premium) AS earned_premium,
    SUM(earned_exposure) AS earned_exposure,
    SUM(total_incurred) AS total_incurred,
    SUM(total_underwriting_expenses) AS expenses,
    SUM(underwriting_result) AS underwriting_result,

    100 * SUM(total_incurred)
        / NULLIF(SUM(earned_premium), 0)
        AS loss_ratio_pct,

    100 * SUM(total_underwriting_expenses)
        / NULLIF(SUM(earned_premium), 0)
        AS expense_ratio_pct,

    100 * (
        SUM(total_incurred)
        + SUM(total_underwriting_expenses)
    ) / NULLIF(SUM(earned_premium), 0)
        AS combined_ratio_pct

FROM analytics.v_monthly_profitability

WHERE month_start >= DATE '2023-01-01'
  AND month_start < DATE '2026-01-01'

GROUP BY month_start;


-- 7. Validate all analytical results.

DO $$
DECLARE
    expected_segments integer;
    actual_change numeric;
    contribution_total numeric;
    decomposition_total numeric;
    result_delta numeric;
    segment_delta numeric;
BEGIN
    SELECT
        (SELECT COUNT(*) FROM insurance.products)
        * (SELECT COUNT(*) FROM insurance.regions)
    INTO expected_segments;

    IF (SELECT COUNT(*) FROM ia001_annual) <> 3
       OR (SELECT COUNT(*) FROM ia001_monthly) <> 36
       OR (SELECT COUNT(*) FROM ia001_segments)
            <> expected_segments * 3
       OR (SELECT COUNT(*) FROM ia001_segment_bridge)
            <> expected_segments THEN

        RAISE EXCEPTION 'Investigation population mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Reporting populations.';

    IF EXISTS (
        SELECT 1
        FROM ia001_segments
        WHERE earned_premium <= 0
           OR combined_ratio IS NULL
    ) THEN
        RAISE EXCEPTION
            'Segment ratio decomposition requires positive premium.';
    END IF;

    RAISE NOTICE 'PASS: Segment denominator eligibility.';

    IF EXISTS (
        SELECT
            year,
            SUM(written_premium),
            SUM(earned_premium),
            SUM(earned_exposure),
            SUM(incurred_indemnity),
            SUM(incurred_lae),
            SUM(total_incurred),
            SUM(expenses),
            SUM(underwriting_result)
        FROM ia001_segments
        GROUP BY year

        EXCEPT ALL

        SELECT
            year,
            written_premium,
            earned_premium,
            earned_exposure,
            incurred_indemnity,
            incurred_lae,
            total_incurred,
            expenses,
            underwriting_result
        FROM ia001_annual
    ) THEN
        RAISE EXCEPTION 'Segment-to-portfolio mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Segment-to-portfolio reconciliation.';

    IF EXISTS (
        SELECT
            EXTRACT(YEAR FROM month_start)::integer,
            SUM(written_premium),
            SUM(earned_premium),
            SUM(earned_exposure),
            SUM(total_incurred),
            SUM(expenses),
            SUM(underwriting_result)
        FROM ia001_monthly
        GROUP BY 1

        EXCEPT ALL

        SELECT
            year,
            written_premium,
            earned_premium,
            earned_exposure,
            total_incurred,
            expenses,
            underwriting_result
        FROM ia001_annual
    ) THEN
        RAISE EXCEPTION 'Monthly-to-annual mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Monthly-to-annual reconciliation.';

    IF EXISTS (
        SELECT 1
        FROM ia001_annual_changes
        WHERE earned_premium_change
            - incurred_change
            - expense_change
            <> result_change
    ) THEN
        RAISE EXCEPTION 'Underwriting result bridge mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Annual underwriting result bridge.';

    SELECT result_change
    INTO result_delta
    FROM ia001_annual_changes
    WHERE year = 2025;

    SELECT SUM(result_change)
    INTO segment_delta
    FROM ia001_segment_bridge;

    IF segment_delta IS DISTINCT FROM result_delta THEN
        RAISE EXCEPTION 'Segment result bridge mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Segment underwriting result bridge.';

    IF EXISTS (
        SELECT 1
        FROM ia001_segment_bridge
        WHERE ABS(
            portfolio_contribution_pp
            - mix_effect_pp
            - within_segment_effect_pp
        ) > 0.00000001
    ) THEN
        RAISE EXCEPTION 'Segment ratio decomposition mismatch.';
    END IF;

    SELECT combined_ratio_change_pp
    INTO actual_change
    FROM ia001_annual_changes
    WHERE year = 2025;

    SELECT
        SUM(portfolio_contribution_pp),
        SUM(mix_effect_pp + within_segment_effect_pp)

    INTO contribution_total, decomposition_total

    FROM ia001_segment_bridge;

    IF ABS(actual_change - contribution_total) > 0.00000001
       OR ABS(actual_change - decomposition_total) > 0.00000001
    THEN
        RAISE EXCEPTION 'Portfolio ratio decomposition mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Portfolio combined ratio decomposition.';

    IF ABS(
        (SELECT SUM(weight_2024) FROM ia001_segment_bridge)
        - 1
    ) > 0.00000001
    OR ABS(
        (SELECT SUM(weight_2025) FROM ia001_segment_bridge)
        - 1
    ) > 0.00000001 THEN

        RAISE EXCEPTION 'Portfolio segment weight mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Portfolio premium weights.';
END
$$;


-- 8. Display investigation evidence.

\echo
\echo === ANNUAL PORTFOLIO PERFORMANCE ===

SELECT
    year,
    written_premium,
    earned_premium,
    ROUND(earned_exposure, 2) AS earned_exposure,
    total_incurred,
    expenses,
    underwriting_result,
    ROUND(loss_ratio_pct, 2) AS loss_ratio_pct,
    ROUND(expense_ratio_pct, 2) AS expense_ratio_pct,
    ROUND(combined_ratio_pct, 2) AS combined_ratio_pct
FROM ia001_annual
ORDER BY year;


\echo
\echo === YEAR-OVER-YEAR CHANGES ===

SELECT
    year,
    ROUND(earned_premium_growth_pct, 2)
        AS premium_growth_pct,
    ROUND(incurred_growth_pct, 2)
        AS incurred_growth_pct,

    earned_premium_change,
    incurred_change,
    expense_change,
    result_change,

    ROUND(loss_ratio_change_pp, 2)
        AS loss_ratio_change_pp,

    ROUND(expense_ratio_change_pp, 2)
        AS expense_ratio_change_pp,

    ROUND(combined_ratio_change_pp, 2)
        AS combined_ratio_change_pp

FROM ia001_annual_changes

ORDER BY year;


\echo
\echo === PRODUCT AND PROVINCE PERFORMANCE ===

SELECT
    b.dimension,
    b.segment,

    b.earned_premium AS earned_2025,
    b.total_incurred AS incurred_2025,

    a.underwriting_result AS result_2024,
    b.underwriting_result AS result_2025,

    b.underwriting_result - a.underwriting_result
        AS result_change,

    ROUND(a.combined_ratio_pct, 2)
        AS combined_ratio_2024,

    ROUND(b.combined_ratio_pct, 2)
        AS combined_ratio_2025,

    ROUND(
        b.combined_ratio_pct - a.combined_ratio_pct,
        2
    ) AS change_pp

FROM ia001_dimension_performance a

JOIN ia001_dimension_performance b
  ON b.dimension = a.dimension
 AND b.segment = a.segment

WHERE a.year = 2024
  AND b.year = 2025

ORDER BY b.dimension, result_change;


\echo
\echo === PRODUCT-PROVINCE RESULT BRIDGE ===

SELECT
    product_code,
    province_code,
    earned_2025,
    result_2024,
    result_2025,
    result_change,

    ROUND(100 * combined_ratio_2024, 2)
        AS combined_ratio_2024,

    ROUND(100 * combined_ratio_2025, 2)
        AS combined_ratio_2025,

    ROUND(portfolio_contribution_pp, 4)
        AS contribution_pp

FROM ia001_segment_bridge

ORDER BY result_change;


\echo
\echo === COMBINED RATIO DECOMPOSITION ===

SELECT
    product_code,
    province_code,

    ROUND(100 * weight_2024, 2)
        AS premium_weight_2024_pct,

    ROUND(100 * weight_2025, 2)
        AS premium_weight_2025_pct,

    ROUND(mix_effect_pp, 4)
        AS mix_effect_pp,

    ROUND(within_segment_effect_pp, 4)
        AS within_segment_effect_pp,

    ROUND(portfolio_contribution_pp, 4)
        AS total_effect_pp

FROM ia001_segment_bridge

ORDER BY portfolio_contribution_pp DESC;


\echo
\echo === TOTAL MIX AND WITHIN-SEGMENT EFFECTS ===

SELECT
    ROUND(SUM(mix_effect_pp), 4)
        AS mix_effect_pp,

    ROUND(SUM(within_segment_effect_pp), 4)
        AS within_segment_effect_pp,

    ROUND(SUM(portfolio_contribution_pp), 4)
        AS total_combined_ratio_change_pp

FROM ia001_segment_bridge;


\echo
\echo === WORST FIVE MONTHS IN 2025 ===

SELECT
    month_start,
    earned_premium,
    total_incurred,
    expenses,
    underwriting_result,
    ROUND(combined_ratio_pct, 2)
        AS combined_ratio_pct

FROM ia001_monthly

WHERE month_start >= DATE '2025-01-01'

ORDER BY underwriting_result

LIMIT 5;


-- 9. Export reproducible investigation evidence.

\copy (SELECT * FROM ia001_annual ORDER BY year) TO 'private/ia-001/annual_performance.csv' WITH (FORMAT CSV, HEADER TRUE)
\copy (SELECT * FROM ia001_annual_changes ORDER BY year) TO 'private/ia-001/annual_changes.csv' WITH (FORMAT CSV, HEADER TRUE)
\copy (SELECT * FROM ia001_segments ORDER BY year, product_code, province_code) TO 'private/ia-001/annual_segments.csv' WITH (FORMAT CSV, HEADER TRUE)
\copy (SELECT * FROM ia001_segment_bridge ORDER BY result_change) TO 'private/ia-001/segment_bridge.csv' WITH (FORMAT CSV, HEADER TRUE)
\copy (SELECT * FROM ia001_dimension_performance ORDER BY year, dimension, segment) TO 'private/ia-001/dimension_performance.csv' WITH (FORMAT CSV, HEADER TRUE)
\copy (SELECT * FROM ia001_monthly ORDER BY month_start) TO 'private/ia-001/monthly_performance.csv' WITH (FORMAT CSV, HEADER TRUE)

COMMIT;

\echo IA-001 analytical queries completed successfully.
