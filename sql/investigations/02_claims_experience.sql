\set ON_ERROR_STOP on

BEGIN;

-- IA-002: Claims Experience and Loss Drivers.
--
-- final_valuation: full accident years at 2025-12-31.
-- age180_h1: January-June accidents observed exactly
-- 180 days after each accident.


-- 1. Reconstruct comparable claim positions.

CREATE TEMP TABLE ia002_age180
ON COMMIT DROP AS

SELECT
    c.claim_id,

    c.accident_date + 180 AS observation_date,

    COALESCE(SUM(tx.amount) FILTER (
        WHERE tx.transaction_type = 'indemnity_payment'
    ), 0) AS paid_indemnity,

    COALESCE(SUM(tx.amount) FILTER (
        WHERE tx.transaction_type = 'indemnity_reserve_change'
    ), 0) AS indemnity_case_reserve,

    COALESCE(SUM(tx.amount) FILTER (
        WHERE tx.transaction_type = 'lae_payment'
    ), 0) AS paid_lae,

    COALESCE(SUM(tx.amount) FILTER (
        WHERE tx.transaction_type = 'lae_reserve_change'
    ), 0) AS lae_case_reserve,

    COALESCE(
        c.closure_date <= c.accident_date + 180,
        FALSE
    ) AS is_closed

FROM insurance.claims c

LEFT JOIN insurance.claim_transactions tx
  ON tx.claim_id = c.claim_id
 AND tx.transaction_date <= c.accident_date + 180

WHERE c.accident_date >= DATE '2023-01-01'
  AND c.accident_date < DATE '2026-01-01'
  AND EXTRACT(MONTH FROM c.accident_date) <= 6
  AND c.accident_date + 180 <= DATE '2025-12-31'
  AND c.report_date <= c.accident_date + 180

GROUP BY
    c.claim_id,
    c.accident_date,
    c.closure_date;


-- Independent Python comparison at claim level.

CREATE TEMP TABLE ia002_age180_reference
ON COMMIT DROP AS
SELECT *
FROM ia002_age180
WITH NO DATA;

\copy ia002_age180_reference FROM 'private/ia-002/age180_reference.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')


DO $$
BEGIN
    IF EXISTS (
        SELECT * FROM ia002_age180
        EXCEPT ALL
        SELECT * FROM ia002_age180_reference
    ) OR EXISTS (
        SELECT * FROM ia002_age180_reference
        EXCEPT ALL
        SELECT * FROM ia002_age180
    ) THEN
        RAISE EXCEPTION
            'Comparable claim development mismatch.';
    END IF;

    RAISE NOTICE
        'PASS: All comparable claim positions reconcile.';
END
$$;


-- 2. Construct two explicitly distinguished claim populations.

CREATE TEMP TABLE ia002_positions
ON COMMIT DROP AS

SELECT
    'final_valuation'::text AS basis,

    EXTRACT(YEAR FROM c.accident_date)::integer
        AS accident_year,

    c.claim_id,
    p.product_code,
    r.province_code,
    c.risk_segment,
    c.cause_of_loss,
    c.accident_date,
    c.valuation_date AS observation_date,

    c.closure_date IS NOT NULL AS is_closed,

    c.paid_indemnity,
    c.indemnity_case_reserve,
    c.paid_lae,
    c.lae_case_reserve,

    c.incurred_indemnity,
    c.incurred_lae,
    c.reporting_delay_days,
    c.settlement_days

FROM analytics.v_claims_at_valuation c

JOIN insurance.products p
  ON p.product_id = c.product_id

JOIN insurance.regions r
  ON r.region_id = c.region_id

WHERE c.accident_date >= DATE '2023-01-01'
  AND c.accident_date < DATE '2026-01-01'

UNION ALL

SELECT
    'age180_h1'::text AS basis,

    EXTRACT(YEAR FROM c.accident_date)::integer
        AS accident_year,

    c.claim_id,
    p.product_code,
    r.province_code,
    c.risk_segment,
    c.cause_of_loss,
    c.accident_date,
    a.observation_date,

    a.is_closed,

    a.paid_indemnity,
    a.indemnity_case_reserve,
    a.paid_lae,
    a.lae_case_reserve,

    a.paid_indemnity + a.indemnity_case_reserve,
    a.paid_lae + a.lae_case_reserve,

    c.reporting_delay_days,

    CASE WHEN a.is_closed
         THEN c.settlement_days
    END AS settlement_days

FROM ia002_age180 a

JOIN analytics.v_claims_at_valuation c
  ON c.claim_id = a.claim_id

JOIN insurance.products p
  ON p.product_id = c.product_id

JOIN insurance.regions r
  ON r.region_id = c.region_id;


-- 3. Aggregate matching exposure denominators independently.

CREATE TEMP TABLE ia002_exposure
ON COMMIT DROP AS

WITH monthly AS (
    SELECT
        EXTRACT(YEAR FROM v.month_start)::integer
            AS accident_year,

        EXTRACT(MONTH FROM v.month_start)::integer
            AS accident_month,

        p.product_code,
        r.province_code,
        v.earned_exposure,
        v.earned_premium

    FROM analytics.v_monthly_claims_experience v

    JOIN insurance.products p
      ON p.product_id = v.product_id

    JOIN insurance.regions r
      ON r.region_id = v.region_id

    WHERE v.month_start >= DATE '2023-01-01'
      AND v.month_start < DATE '2026-01-01'
),

populations AS (
    SELECT 'final_valuation'::text AS basis, *
    FROM monthly

    UNION ALL

    SELECT 'age180_h1'::text AS basis, *
    FROM monthly
    WHERE accident_month <= 6
)

SELECT
    basis,
    accident_year,
    COALESCE(product_code, 'ALL') AS product_code,
    COALESCE(province_code, 'ALL') AS province_code,
    SUM(earned_exposure) AS earned_exposure,
    SUM(earned_premium) AS earned_premium

FROM populations

GROUP BY GROUPING SETS (
    (basis, accident_year, product_code, province_code),
    (basis, accident_year)
);


-- 4. Calculate annual claims experience.

CREATE TEMP TABLE ia002_annual
ON COMMIT DROP AS

WITH claim_totals AS (
    SELECT
        basis,
        accident_year,

        COALESCE(product_code, 'ALL')
            AS product_code,

        COALESCE(province_code, 'ALL')
            AS province_code,

        COUNT(*) AS claim_count,

        COUNT(*) FILTER (
            WHERE is_closed
        ) AS closed_claim_count,

        COUNT(*) FILTER (
            WHERE incurred_indemnity = 0
        ) AS zero_indemnity_count,

        COUNT(*) FILTER (
            WHERE incurred_indemnity >= 100000
        ) AS large_loss_count,

        SUM(incurred_indemnity) FILTER (
            WHERE incurred_indemnity >= 100000
        ) AS large_loss_indemnity,

        SUM(incurred_indemnity) FILTER (
            WHERE incurred_indemnity < 100000
        ) AS other_indemnity,

        SUM(paid_indemnity) AS paid_indemnity,

        SUM(indemnity_case_reserve)
            AS indemnity_case_reserve,

        SUM(incurred_indemnity)
            AS incurred_indemnity,

        SUM(incurred_lae) AS incurred_lae,

        AVG(reporting_delay_days)
            AS average_reporting_delay,

        AVG(settlement_days)
            AS average_closed_settlement

    FROM ia002_positions

    GROUP BY GROUPING SETS (
        (basis, accident_year, product_code, province_code),
        (basis, accident_year)
    )
),

combined AS (
    SELECT
        e.*,

        COALESCE(c.claim_count, 0)
            AS claim_count,

        COALESCE(c.closed_claim_count, 0)
            AS closed_claim_count,

        COALESCE(c.zero_indemnity_count, 0)
            AS zero_indemnity_count,

        COALESCE(c.large_loss_count, 0)
            AS large_loss_count,

        COALESCE(c.large_loss_indemnity, 0)
            AS large_loss_indemnity,

        COALESCE(c.other_indemnity, 0)
            AS other_indemnity,

        COALESCE(c.paid_indemnity, 0)
            AS paid_indemnity,

        COALESCE(c.indemnity_case_reserve, 0)
            AS indemnity_case_reserve,

        COALESCE(c.incurred_indemnity, 0)
            AS incurred_indemnity,

        COALESCE(c.incurred_lae, 0)
            AS incurred_lae,

        c.average_reporting_delay,
        c.average_closed_settlement

    FROM ia002_exposure e

    LEFT JOIN claim_totals c
        USING (
            basis,
            accident_year,
            product_code,
            province_code
        )
)

SELECT
    *,

    claim_count / NULLIF(earned_exposure, 0)
        AS frequency,

    incurred_indemnity / NULLIF(claim_count, 0)
        AS severity,

    incurred_indemnity / NULLIF(earned_exposure, 0)
        AS pure_premium,

    other_indemnity
        / NULLIF(claim_count - large_loss_count, 0)
        AS severity_excluding_large_losses,

    100 * large_loss_indemnity
        / NULLIF(incurred_indemnity, 0)
        AS large_loss_share_pct,

    100.0 * closed_claim_count
        / NULLIF(claim_count, 0)
        AS closure_rate_pct,

    100 * (incurred_indemnity + incurred_lae)
        / NULLIF(earned_premium, 0)
        AS accident_period_loss_ratio_pct

FROM combined;


-- 5. Decompose indemnity changes.
-- Sequential attribution order:
-- exposure, frequency, severity.
--
-- Interaction effects depend on this chosen order.

CREATE TEMP TABLE ia002_frequency_severity_bridge
ON COMMIT DROP AS

SELECT
    a.basis,
    a.product_code,
    a.province_code,

    a.earned_exposure AS exposure_2024,
    b.earned_exposure AS exposure_2025,

    a.claim_count AS claims_2024,
    b.claim_count AS claims_2025,

    a.frequency AS frequency_2024,
    b.frequency AS frequency_2025,

    a.severity AS severity_2024,
    b.severity AS severity_2025,

    a.pure_premium AS pure_premium_2024,
    b.pure_premium AS pure_premium_2025,

    a.incurred_indemnity AS indemnity_2024,
    b.incurred_indemnity AS indemnity_2025,

    b.incurred_indemnity - a.incurred_indemnity
        AS indemnity_change,

    CASE
        WHEN a.claim_count > 0 AND b.claim_count > 0
        THEN
            (b.earned_exposure - a.earned_exposure)
            * a.frequency * a.severity
    END AS exposure_effect,

    CASE
        WHEN a.claim_count > 0 AND b.claim_count > 0
        THEN
            b.earned_exposure
            * (b.frequency - a.frequency)
            * a.severity
    END AS frequency_effect,

    CASE
        WHEN a.claim_count > 0 AND b.claim_count > 0
        THEN
            b.earned_exposure
            * b.frequency
            * (b.severity - a.severity)
    END AS severity_effect,

    b.large_loss_indemnity - a.large_loss_indemnity
        AS large_loss_change,

    b.other_indemnity - a.other_indemnity
        AS other_indemnity_change

FROM ia002_annual a

JOIN ia002_annual b
  ON b.basis = a.basis
 AND b.product_code = a.product_code
 AND b.province_code = a.province_code

WHERE a.accident_year = 2024
  AND b.accident_year = 2025;


-- 6. Cause-of-loss analysis.
--
-- These are loss distributions, not cause-specific exposure
-- frequencies. Exposure is not duplicated by cause.

CREATE TEMP TABLE ia002_causes
ON COMMIT DROP AS

SELECT
    basis,
    accident_year,
    product_code,
    province_code,
    cause_of_loss,

    COUNT(*) AS claim_count,

    SUM(incurred_indemnity)
        AS incurred_indemnity,

    SUM(incurred_lae)
        AS incurred_lae,

    COUNT(*) FILTER (
        WHERE incurred_indemnity >= 100000
    ) AS large_loss_count,

    AVG(incurred_indemnity)
        AS reported_severity

FROM ia002_positions

GROUP BY 1, 2, 3, 4, 5;


-- 7. Calendar-period financial development.
--
-- Attribute accounting movements by their original
-- accident year. Includes the historical 2022 cohort.

CREATE TEMP TABLE ia002_development
ON COMMIT DROP AS

SELECT
    EXTRACT(YEAR FROM tx.transaction_date)::integer
        AS accounting_year,

    EXTRACT(YEAR FROM c.accident_date)::integer
        AS accident_year,

    p.product_code,
    r.province_code,

    COALESCE(SUM(tx.amount) FILTER (
        WHERE tx.transaction_type = 'indemnity_payment'
    ), 0) AS paid_indemnity,

    COALESCE(SUM(tx.amount) FILTER (
        WHERE tx.transaction_type = 'indemnity_reserve_change'
    ), 0) AS indemnity_reserve_movement,

    COALESCE(SUM(tx.amount) FILTER (
        WHERE tx.transaction_type = 'lae_payment'
    ), 0) AS paid_lae,

    COALESCE(SUM(tx.amount) FILTER (
        WHERE tx.transaction_type = 'lae_reserve_change'
    ), 0) AS lae_reserve_movement,

    SUM(tx.amount) AS total_incurred

FROM insurance.claim_transactions tx

JOIN analytics.v_claims_at_valuation c
  ON c.claim_id = tx.claim_id

JOIN insurance.products p
  ON p.product_id = c.product_id

JOIN insurance.regions r
  ON r.region_id = c.region_id

WHERE tx.transaction_date >= DATE '2023-01-01'
  AND tx.transaction_date < DATE '2026-01-01'

GROUP BY 1, 2, 3, 4;


-- 8. Largest individual losses.
-- Retain at most five per segment and accident cohort.

CREATE TEMP TABLE ia002_top_losses
ON COMMIT DROP AS

WITH ranked AS (
    SELECT
        basis,
        accident_year,
        product_code,
        province_code,
        claim_id,
        cause_of_loss,
        incurred_indemnity,
        incurred_lae,
        is_closed,

        ROW_NUMBER() OVER (
            PARTITION BY
                basis,
                accident_year,
                product_code,
                province_code
            ORDER BY incurred_indemnity DESC, claim_id
        ) AS loss_rank

    FROM ia002_positions
)

SELECT *
FROM ranked
WHERE loss_rank <= 5;


-- 9. Validate investigation outputs.

DO $$
BEGIN

    IF EXISTS (
        SELECT 1
        FROM ia002_positions
        GROUP BY basis, claim_id
        HAVING COUNT(*) <> 1
    ) THEN
        RAISE EXCEPTION 'Duplicate claim positions.';
    END IF;

    RAISE NOTICE 'PASS: Unique claim populations.';


    IF EXISTS (
        SELECT 1
        FROM ia002_positions
        WHERE indemnity_case_reserve < 0
           OR lae_case_reserve < 0
           OR incurred_indemnity < 0
           OR (
               is_closed
               AND (
                   indemnity_case_reserve <> 0
                   OR lae_case_reserve <> 0
               )
           )
           OR (
               basis = 'age180_h1'
               AND (
                   observation_date <> accident_date + 180
                   OR observation_date > DATE '2025-12-31'
                   OR EXTRACT(MONTH FROM accident_date) > 6
               )
           )
    ) THEN
        RAISE EXCEPTION 'Invalid observation or claim balance.';
    END IF;

    RAISE NOTICE 'PASS: Observation and reserve boundaries.';


    IF EXISTS (
        SELECT
            EXTRACT(YEAR FROM month_start)::integer,
            SUM(claim_count),
            SUM(earned_exposure),
            SUM(incurred_indemnity),
            SUM(incurred_lae)

        FROM analytics.v_monthly_claims_experience

        WHERE month_start >= DATE '2023-01-01'
          AND month_start < DATE '2026-01-01'

        GROUP BY 1

        EXCEPT ALL

        SELECT
            accident_year,
            claim_count,
            earned_exposure,
            incurred_indemnity,
            incurred_lae

        FROM ia002_annual

        WHERE basis = 'final_valuation'
          AND product_code = 'ALL'
          AND province_code = 'ALL'
    ) THEN
        RAISE EXCEPTION 'Annual claims control mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Annual final-valuation controls.';


    IF EXISTS (
        SELECT
            EXTRACT(YEAR FROM month_start)::integer,
            SUM(earned_exposure),
            SUM(earned_premium)

        FROM analytics.v_monthly_claims_experience

        WHERE month_start >= DATE '2023-01-01'
          AND month_start < DATE '2026-01-01'
          AND EXTRACT(MONTH FROM month_start) <= 6

        GROUP BY 1

        EXCEPT ALL

        SELECT
            accident_year,
            earned_exposure,
            earned_premium

        FROM ia002_annual

        WHERE basis = 'age180_h1'
          AND product_code = 'ALL'
          AND province_code = 'ALL'
    ) THEN
        RAISE EXCEPTION 'Comparable exposure mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Comparable exposure denominators.';


    IF EXISTS (
        SELECT 1
        FROM ia002_annual
        WHERE incurred_indemnity <>
            paid_indemnity + indemnity_case_reserve

           OR incurred_indemnity <>
            large_loss_indemnity + other_indemnity

           OR large_loss_count > claim_count
           OR closed_claim_count > claim_count
           OR zero_indemnity_count > claim_count

           OR (
               claim_count > 0
               AND earned_exposure <= 0
           )
    ) THEN
        RAISE EXCEPTION 'Annual financial identity failure.';
    END IF;

    RAISE NOTICE 'PASS: Claim financial identities.';


    IF EXISTS (
        SELECT
            basis,
            accident_year,
            SUM(claim_count),
            SUM(earned_exposure),
            SUM(incurred_indemnity),
            SUM(incurred_lae)

        FROM ia002_annual
        WHERE product_code <> 'ALL'
        GROUP BY 1, 2

        EXCEPT ALL

        SELECT
            basis,
            accident_year,
            claim_count,
            earned_exposure,
            incurred_indemnity,
            incurred_lae

        FROM ia002_annual
        WHERE product_code = 'ALL'
          AND province_code = 'ALL'
    ) THEN
        RAISE EXCEPTION 'Segment-to-portfolio claims mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Segment-to-portfolio reconciliation.';


    IF EXISTS (
        SELECT 1
        FROM ia002_frequency_severity_bridge

        WHERE (
            claims_2024 > 0
            AND claims_2025 > 0
            AND (
                exposure_effect IS NULL
                OR frequency_effect IS NULL
                OR severity_effect IS NULL
                OR ABS(
                    indemnity_change
                    - exposure_effect
                    - frequency_effect
                    - severity_effect
                ) > 0.01
            )
        )

        OR indemnity_change <>
            large_loss_change + other_indemnity_change
    ) THEN
        RAISE EXCEPTION 'Indemnity bridge mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Indemnity change decomposition.';


    IF EXISTS (
        SELECT
            basis,
            accident_year,
            product_code,
            province_code,
            SUM(claim_count),
            SUM(incurred_indemnity),
            SUM(incurred_lae)

        FROM ia002_causes

        GROUP BY 1, 2, 3, 4

        EXCEPT ALL

        SELECT
            basis,
            accident_year,
            product_code,
            province_code,
            claim_count,
            incurred_indemnity,
            incurred_lae

        FROM ia002_annual

        WHERE product_code <> 'ALL'
          AND claim_count > 0
    ) THEN
        RAISE EXCEPTION 'Cause-of-loss reconciliation failed.';
    END IF;

    RAISE NOTICE 'PASS: Cause-of-loss reconciliation.';


    IF EXISTS (
        SELECT
            accounting_year,
            SUM(total_incurred)

        FROM ia002_development

        GROUP BY 1

        EXCEPT ALL

        SELECT
            EXTRACT(YEAR FROM month_start)::integer,
            SUM(total_incurred)

        FROM analytics.v_monthly_profitability

        WHERE month_start >= DATE '2023-01-01'
          AND month_start < DATE '2026-01-01'

        GROUP BY 1
    ) THEN
        RAISE EXCEPTION 'Calendar-period development mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Calendar-period financial reconciliation.';


    IF EXISTS (
        SELECT 1
        FROM ia002_development
        WHERE accounting_year < accident_year
           OR total_incurred <>
                paid_indemnity
                + indemnity_reserve_movement
                + paid_lae
                + lae_reserve_movement
    ) THEN
        RAISE EXCEPTION 'Invalid historical development.';
    END IF;

    RAISE NOTICE 'PASS: Historical development identities.';

END
$$;


-- 10. Display management evidence.

\echo
\echo === PORTFOLIO CLAIMS EXPERIENCE ===

SELECT
    basis,
    accident_year,
    ROUND(earned_exposure, 2) AS exposure,
    claim_count,
    ROUND(100 * frequency, 2) AS frequency_pct,
    ROUND(severity, 2) AS severity,
    ROUND(pure_premium, 2) AS pure_premium,
    incurred_indemnity,
    large_loss_count,
    ROUND(large_loss_share_pct, 2) AS large_loss_share_pct,
    ROUND(closure_rate_pct, 2) AS closure_rate_pct

FROM ia002_annual

WHERE product_code = 'ALL'
  AND province_code = 'ALL'

ORDER BY basis, accident_year;


\echo
\echo === PRIORITY COMMERCIAL PROPERTY SEGMENTS ===

SELECT
    basis,
    accident_year,
    province_code,
    ROUND(earned_exposure, 2) AS exposure,
    claim_count,
    ROUND(100 * frequency, 2) AS frequency_pct,
    ROUND(severity, 2) AS severity,
    ROUND(pure_premium, 2) AS pure_premium,
    incurred_indemnity,
    large_loss_count,
    large_loss_indemnity,
    ROUND(large_loss_share_pct, 2) AS large_loss_share_pct

FROM ia002_annual

WHERE product_code = 'COMM_PROP'
  AND province_code IN ('AB', 'ON', 'BC')

ORDER BY basis, province_code, accident_year;


\echo
\echo === FREQUENCY-SEVERITY DECOMPOSITION ===

SELECT
    basis,
    product_code,
    province_code,
    indemnity_change,
    ROUND(exposure_effect, 2) AS exposure_effect,
    ROUND(frequency_effect, 2) AS frequency_effect,
    ROUND(severity_effect, 2) AS severity_effect,
    large_loss_change,
    other_indemnity_change

FROM ia002_frequency_severity_bridge

WHERE product_code = 'ALL'
   OR (
       product_code = 'COMM_PROP'
       AND province_code IN ('AB', 'ON', 'BC')
   )

ORDER BY basis, product_code, province_code;


\echo
\echo === PRIORITY SEGMENT CAUSES OF LOSS ===

SELECT
    basis,
    accident_year,
    province_code,
    cause_of_loss,
    claim_count,
    incurred_indemnity,
    large_loss_count,
    ROUND(reported_severity, 2) AS severity

FROM ia002_causes

WHERE product_code = 'COMM_PROP'
  AND province_code IN ('AB', 'ON')
  AND accident_year IN (2024, 2025)

ORDER BY
    basis,
    province_code,
    accident_year,
    incurred_indemnity DESC;


\echo
\echo === CALENDAR-PERIOD DEVELOPMENT BY ACCIDENT YEAR ===

SELECT
    accounting_year,
    accident_year,
    SUM(paid_indemnity) AS paid_indemnity,
    SUM(indemnity_reserve_movement) AS reserve_movement,
    SUM(paid_lae + lae_reserve_movement) AS incurred_lae,
    SUM(total_incurred) AS total_incurred

FROM ia002_development

GROUP BY 1, 2
ORDER BY 1, 2;


\echo
\echo === PRIOR AND CURRENT ACCIDENT-YEAR CONTRIBUTIONS ===

SELECT
    accounting_year,
    product_code,
    province_code,

    COALESCE(SUM(total_incurred) FILTER (
        WHERE accident_year < accounting_year
    ), 0) AS prior_accident_year_incurred,

    COALESCE(SUM(total_incurred) FILTER (
        WHERE accident_year = accounting_year
    ), 0) AS current_accident_year_incurred,

    SUM(total_incurred) AS total_incurred

FROM ia002_development

WHERE accounting_year IN (2024, 2025)
  AND product_code = 'COMM_PROP'
  AND province_code IN ('AB', 'ON', 'BC')

GROUP BY 1, 2, 3
ORDER BY province_code, accounting_year;


\echo
\echo === LARGEST PRIORITY SEGMENT LOSSES ===

SELECT
    accident_year,
    province_code,
    claim_id,
    cause_of_loss,
    incurred_indemnity,
    is_closed,
    loss_rank

FROM ia002_top_losses

WHERE basis = 'final_valuation'
  AND product_code = 'COMM_PROP'
  AND province_code IN ('AB', 'ON')
  AND accident_year IN (2024, 2025)

ORDER BY province_code, accident_year, loss_rank;


-- 11. Export reproducible investigation evidence.

\copy (SELECT * FROM ia002_annual ORDER BY basis, accident_year, product_code, province_code) TO 'private/ia-002/annual_experience.csv' WITH (FORMAT CSV, HEADER TRUE)
\copy (SELECT * FROM ia002_frequency_severity_bridge ORDER BY basis, product_code, province_code) TO 'private/ia-002/frequency_severity_bridge.csv' WITH (FORMAT CSV, HEADER TRUE)
\copy (SELECT * FROM ia002_causes ORDER BY basis, accident_year, product_code, province_code, cause_of_loss) TO 'private/ia-002/cause_of_loss.csv' WITH (FORMAT CSV, HEADER TRUE)
\copy (SELECT * FROM ia002_development ORDER BY accounting_year, accident_year, product_code, province_code) TO 'private/ia-002/calendar_development.csv' WITH (FORMAT CSV, HEADER TRUE)
\copy (SELECT * FROM ia002_top_losses ORDER BY basis, accident_year, product_code, province_code, loss_rank) TO 'private/ia-002/top_losses.csv' WITH (FORMAT CSV, HEADER TRUE)
\copy (SELECT * FROM ia002_age180 ORDER BY claim_id) TO 'private/ia-002/comparable_claim_positions.csv' WITH (FORMAT CSV, HEADER TRUE)

COMMIT;

\echo IA-002 analytical queries completed successfully.
