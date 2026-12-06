CREATE TEMP TABLE claim_reference
ON COMMIT DROP AS
SELECT *
FROM analytics.v_claims_at_valuation
WITH NO DATA;

\copy claim_reference FROM 'private/claims-experience-validation/claims_at_valuation.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')


CREATE TEMP VIEW monthly_claims_actual AS

SELECT
    month_start,
    product_id,
    region_id,
    risk_segment,
    active_days,
    earned_exposure,
    earned_premium,
    claim_count,
    closed_claim_count,
    open_claim_count,
    zero_indemnity_claim_count,
    large_loss_count,
    large_loss_indemnity,
    paid_indemnity,
    indemnity_case_reserve,
    paid_lae,
    lae_case_reserve,
    incurred_indemnity,
    incurred_lae,
    reporting_delay_days_total,
    settlement_days_total

FROM analytics.v_monthly_claims_experience;


CREATE TEMP TABLE monthly_claims_reference
ON COMMIT DROP AS
SELECT *
FROM monthly_claims_actual
WITH NO DATA;

\copy monthly_claims_reference FROM 'private/claims-experience-validation/monthly_claims_experience.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')


DO $$
BEGIN

    IF EXISTS (
        SELECT * FROM analytics.v_claims_at_valuation
        EXCEPT ALL
        SELECT * FROM claim_reference
    ) OR EXISTS (
        SELECT * FROM claim_reference
        EXCEPT ALL
        SELECT * FROM analytics.v_claims_at_valuation
    ) THEN
        RAISE EXCEPTION 'Claim-level reconciliation failed.';
    END IF;

    RAISE NOTICE 'PASS: All claim-level positions reconcile.';


    IF EXISTS (
        SELECT * FROM monthly_claims_actual
        EXCEPT ALL
        SELECT * FROM monthly_claims_reference
    ) OR EXISTS (
        SELECT * FROM monthly_claims_reference
        EXCEPT ALL
        SELECT * FROM monthly_claims_actual
    ) THEN
        RAISE EXCEPTION 'Monthly claims reconciliation failed.';
    END IF;

    RAISE NOTICE 'PASS: All monthly claims measures reconcile.';


    IF EXISTS (
        SELECT claim_id
        FROM analytics.v_claims_at_valuation
        GROUP BY claim_id
        HAVING COUNT(*) <> 1
    ) OR EXISTS (
        SELECT
            month_start,
            product_id,
            region_id,
            risk_segment
        FROM monthly_claims_actual
        GROUP BY 1, 2, 3, 4
        HAVING COUNT(*) <> 1
    ) THEN
        RAISE EXCEPTION 'Analytical grain violation.';
    END IF;

    RAISE NOTICE 'PASS: Unique analytical grains.';


    IF (
        SELECT SUM(claim_count)
        FROM monthly_claims_actual
    ) IS DISTINCT FROM (
        SELECT COUNT(*)
        FROM analytics.v_claims_at_valuation
    ) OR (
        SELECT COUNT(*)
        FROM analytics.v_claims_at_valuation
    ) IS DISTINCT FROM (
        SELECT COUNT(*) FROM insurance.claims
    ) THEN
        RAISE EXCEPTION 'Claim population mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Claim population completeness.';


    IF (
        SELECT SUM(active_days)
        FROM monthly_claims_actual
    ) IS DISTINCT FROM (
        SELECT SUM(active_days)
        FROM analytics.monthly_earnings
    ) OR (
        SELECT SUM(earned_exposure)
        FROM monthly_claims_actual
    ) IS DISTINCT FROM (
        SELECT SUM(earned_exposure)
        FROM analytics.monthly_earnings
    ) OR (
        SELECT SUM(earned_premium)
        FROM monthly_claims_actual
    ) IS DISTINCT FROM (
        SELECT SUM(earned_premium)
        FROM analytics.monthly_earnings
    ) THEN
        RAISE EXCEPTION 'Exposure or premium mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Exposure and earned premium totals.';


    IF (
        SELECT SUM(incurred_indemnity + incurred_lae)
        FROM monthly_claims_actual
    ) IS DISTINCT FROM (
        SELECT SUM(amount)
        FROM insurance.claim_transactions
    ) THEN
        RAISE EXCEPTION 'Reported incurred mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Total reported incurred control.';


    IF EXISTS (
        SELECT 1
        FROM analytics.v_claims_at_valuation
        WHERE indemnity_case_reserve < 0
           OR lae_case_reserve < 0
           OR incurred_indemnity < 0
           OR incurred_lae < 0
           OR reporting_delay_days < 0
           OR settlement_days < 0
           OR (
               closure_date IS NOT NULL
               AND (
                   indemnity_case_reserve <> 0
                   OR lae_case_reserve <> 0
               )
           )
    ) THEN
        RAISE EXCEPTION 'Invalid claim position.';
    END IF;

    RAISE NOTICE 'PASS: Claim balances and duration constraints.';


    IF EXISTS (
        SELECT 1
        FROM monthly_claims_actual
        WHERE claim_count <>
            closed_claim_count + open_claim_count

           OR large_loss_count > claim_count
           OR zero_indemnity_claim_count > claim_count
           OR large_loss_indemnity > incurred_indemnity

           OR (
               claim_count > 0
               AND earned_exposure <= 0
           )
    ) THEN
        RAISE EXCEPTION 'Invalid monthly claims population.';
    END IF;

    RAISE NOTICE 'PASS: Claim status and exposure consistency.';


    IF EXISTS (
        SELECT 1
        FROM analytics.v_monthly_claims_experience

        WHERE (
            claim_count = 0
            AND reported_claim_severity IS NOT NULL
        ) OR (
            earned_exposure = 0
            AND (
                reported_claim_frequency IS NOT NULL
                OR reported_pure_premium IS NOT NULL
            )
        ) OR (
            closed_claim_count = 0
            AND average_closed_claim_settlement_days
                IS NOT NULL
        )
    ) THEN
        RAISE EXCEPTION 'Undefined claims ratio populated.';
    END IF;

    RAISE NOTICE 'PASS: Undefined denominator handling.';


    IF EXISTS (
        SELECT 1
        FROM analytics.v_monthly_claims_experience

        WHERE claim_count > 0
          AND earned_exposure > 0
          AND ABS(
              reported_claim_frequency
              * reported_claim_severity
              - reported_pure_premium
          ) > 0.000001
    ) THEN
        RAISE EXCEPTION 'Frequency-severity identity failure.';
    END IF;

    RAISE NOTICE 'PASS: Frequency-severity identity.';

END
$$;


\echo
\echo === RECONCILED CLAIMS POPULATIONS ===

SELECT
    COUNT(*) AS claims,
    COUNT(*) FILTER (
        WHERE closure_date IS NULL
    ) AS open_claims,

    COUNT(*) FILTER (
        WHERE closure_date IS NOT NULL
    ) AS closed_claims,

    COUNT(*) FILTER (
        WHERE is_large_loss
    ) AS large_losses

FROM analytics.v_claims_at_valuation;


SELECT COUNT(*) AS monthly_experience_segments
FROM monthly_claims_actual;


\echo
\echo === ANNUAL ACCIDENT-PERIOD EXPERIENCE ===

SELECT
    EXTRACT(YEAR FROM month_start)::integer
        AS accident_year,

    ROUND(SUM(earned_exposure), 2)
        AS earned_exposure,

    SUM(claim_count) AS claims,

    ROUND(
        100 * SUM(claim_count)
        / NULLIF(SUM(earned_exposure), 0),
        2
    ) AS claims_per_100_property_years,

    SUM(incurred_indemnity)
        AS incurred_indemnity,

    SUM(incurred_lae)
        AS incurred_lae,

    ROUND(
        SUM(incurred_indemnity)
        / NULLIF(SUM(claim_count), 0),
        2
    ) AS reported_severity,

    ROUND(
        SUM(incurred_indemnity)
        / NULLIF(SUM(earned_exposure), 0),
        2
    ) AS reported_pure_premium,

    SUM(large_loss_count)
        AS large_losses,

    ROUND(
        100 * SUM(large_loss_indemnity)
        / NULLIF(SUM(incurred_indemnity), 0),
        2
    ) AS large_loss_share_pct

FROM monthly_claims_actual

GROUP BY 1
ORDER BY 1;


DROP VIEW monthly_claims_actual;

\echo PASS: Claims experience reconciliation completed.
