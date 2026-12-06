\set ON_ERROR_STOP on

BEGIN;

-- IA-004: Policy Retention and Portfolio Growth.
-- Reporting period: 2023-2025.
-- Valuation: December 31, 2025.


-- 1. Annual renewal performance at multiple analytical grains.

CREATE TEMP TABLE ia004_renewals
ON COMMIT DROP AS

WITH source AS (
    SELECT
        EXTRACT(YEAR FROM v.renewal_due_date)::integer
            AS year,

        p.product_code,
        r.province_code,
        b.broker_code,
        v.risk_segment,

        v.eligible_count,
        v.resolved_count,
        v.pending_count,
        v.renewed_count,
        v.customer_nonrenewal_count,
        v.insurer_nonrenewal_count,
        v.offered_count,
        v.resolved_offered_count,
        v.prior_initial_premium,
        v.offer_premium_change,
        v.accepted_premium_change

    FROM analytics.v_renewal_performance v

    JOIN insurance.products p USING (product_id)
    JOIN insurance.regions r USING (region_id)
    JOIN insurance.brokers b USING (broker_id)

    WHERE v.renewal_due_date >= DATE '2023-01-01'
      AND v.renewal_due_date < DATE '2026-01-01'
),

aggregated AS (
    SELECT
        year,

        COALESCE(product_code, 'ALL')
            AS product_code,

        COALESCE(province_code, 'ALL')
            AS province_code,

        COALESCE(risk_segment, 'ALL')
            AS risk_segment,

        COALESCE(broker_code, 'ALL')
            AS broker_code,

        SUM(eligible_count) AS eligible,
        SUM(resolved_count) AS resolved,
        SUM(pending_count) AS pending,
        SUM(renewed_count) AS renewed,

        SUM(customer_nonrenewal_count)
            AS customer_nonrenewal,

        SUM(insurer_nonrenewal_count)
            AS insurer_nonrenewal,

        SUM(offered_count) AS offered,

        SUM(resolved_offered_count)
            AS resolved_offered,

        COALESCE(SUM(prior_initial_premium) FILTER (
            WHERE offered_count = 1
        ), 0) AS prior_offered_premium,

        COALESCE(SUM(offer_premium_change), 0)
            AS total_offer_premium_change,

        COALESCE(SUM(prior_initial_premium) FILTER (
            WHERE renewed_count = 1
        ), 0) AS prior_accepted_premium,

        COALESCE(SUM(accepted_premium_change), 0)
            AS total_accepted_premium_change

    FROM source

    GROUP BY GROUPING SETS (
        (year),
        (year, product_code),
        (year, province_code),
        (year, product_code, province_code),
        (year, risk_segment),
        (year, broker_code)
    )
)

SELECT
    *,

    100.0 * renewed / NULLIF(resolved, 0)
        AS retention_pct,

    100.0 * customer_nonrenewal
        / NULLIF(resolved, 0)
        AS customer_nonrenewal_pct,

    100.0 * insurer_nonrenewal
        / NULLIF(resolved, 0)
        AS insurer_nonrenewal_pct,

    100.0 * renewed / NULLIF(resolved_offered, 0)
        AS offer_acceptance_pct,

    100.0 * pending / NULLIF(eligible, 0)
        AS pending_pct,

    100 * total_offer_premium_change
        / NULLIF(prior_offered_premium, 0)
        AS offered_premium_change_pct,

    100 * total_accepted_premium_change
        / NULLIF(prior_accepted_premium, 0)
        AS accepted_premium_change_pct

FROM aggregated;


-- 2. Compare retention and nonrenewal movements.
--
-- The retention identity is:
-- retention + customer nonrenewal + insurer nonrenewal = 100%.

CREATE TEMP TABLE ia004_retention_changes
ON COMMIT DROP AS

SELECT
    b.product_code,
    b.province_code,
    b.risk_segment,
    b.broker_code,

    a.resolved AS resolved_2024,
    b.resolved AS resolved_2025,

    a.renewed AS renewed_2024,
    b.renewed AS renewed_2025,

    b.pending AS pending_2025,

    a.retention_pct AS retention_2024,
    b.retention_pct AS retention_2025,

    b.retention_pct - a.retention_pct
        AS retention_change_pp,

    b.customer_nonrenewal_pct
        - a.customer_nonrenewal_pct
        AS customer_nonrenewal_change_pp,

    b.insurer_nonrenewal_pct
        - a.insurer_nonrenewal_pct
        AS insurer_nonrenewal_change_pp,

    a.offer_acceptance_pct
        AS offer_acceptance_2024,

    b.offer_acceptance_pct
        AS offer_acceptance_2025,

    a.offered_premium_change_pct
        AS offered_premium_change_2024,

    b.offered_premium_change_pct
        AS offered_premium_change_2025,

    -- Descriptive volume-adjusted renewal shortfall.
    -- Apply the prior retention rate to current resolved volume.

    b.renewed
        - b.resolved * a.retention_pct / 100
        AS renewal_difference_at_prior_rate

FROM ia004_renewals a

JOIN ia004_renewals b
  ON b.product_code = a.product_code
 AND b.province_code = a.province_code
 AND b.risk_segment = a.risk_segment
 AND b.broker_code = a.broker_code

WHERE a.year = 2024
  AND b.year = 2025;


-- 3. Renewal offer changes and acceptance.
--
-- Use all observed offers, including pending offers.
-- Acceptance is calculated among resolved offers only.

CREATE TEMP TABLE ia004_offer_bands
ON COMMIT DROP AS

WITH offered AS (
    SELECT
        EXTRACT(YEAR FROM v.renewal_due_date)::integer
            AS year,

        p.product_code,

        100 * v.offer_premium_change
            / NULLIF(v.prior_initial_premium, 0)
            AS change_pct,

        v.renewed_count,
        v.resolved_offered_count,
        v.pending_count,
        v.prior_initial_premium,
        v.offer_premium_change

    FROM analytics.v_renewal_performance v

    JOIN insurance.products p USING (product_id)

    WHERE v.offered_count = 1
      AND v.renewal_due_date >= DATE '2023-01-01'
      AND v.renewal_due_date < DATE '2026-01-01'
),

classified AS (
    SELECT
        *,

        CASE
            WHEN change_pct < 0 THEN '01: Decrease'
            WHEN change_pct < 5 THEN '02: 0% to <5%'
            WHEN change_pct < 10 THEN '03: 5% to <10%'
            WHEN change_pct < 15 THEN '04: 10% to <15%'
            ELSE '05: 15% or more'
        END AS premium_change_band

    FROM offered
)

SELECT
    year,

    COALESCE(product_code, 'ALL')
        AS product_code,

    premium_change_band,

    COUNT(*) AS offered,

    SUM(resolved_offered_count)
        AS resolved_offered,

    SUM(pending_count) AS pending,

    SUM(renewed_count) AS renewed,

    100.0 * SUM(renewed_count)
        / NULLIF(SUM(resolved_offered_count), 0)
        AS acceptance_pct,

    100 * SUM(offer_premium_change)
        / NULLIF(SUM(prior_initial_premium), 0)
        AS weighted_offer_change_pct

FROM classified

GROUP BY GROUPING SETS (
    (year, premium_change_band),
    (year, product_code, premium_change_band)
);


-- 4. Annual in-force growth and policy movements.
--
-- In-force balances are snapshots, not additive over time.
-- Use January opening and December closing balances.

CREATE TEMP TABLE ia004_growth
ON COMMIT DROP AS

WITH source AS (
    SELECT
        EXTRACT(YEAR FROM v.month_start)::integer
            AS year,

        EXTRACT(MONTH FROM v.month_start)::integer
            AS month,

        p.product_code,
        r.province_code,

        v.opening_in_force,
        v.new_business_terms,
        v.renewal_terms,
        v.cancelled_terms,
        v.expired_terms,
        v.closing_in_force

    FROM analytics.v_monthly_policy_movements v

    JOIN insurance.products p USING (product_id)
    JOIN insurance.regions r USING (region_id)
),

aggregated AS (
    SELECT
        year,

        COALESCE(product_code, 'ALL')
            AS product_code,

        COALESCE(province_code, 'ALL')
            AS province_code,

        COALESCE(SUM(opening_in_force) FILTER (
            WHERE month = 1
        ), 0) AS opening_in_force,

        SUM(new_business_terms) AS new_business,

        SUM(renewal_terms) AS renewals,

        SUM(cancelled_terms) AS cancellations,

        SUM(expired_terms) AS expirations,

        COALESCE(SUM(closing_in_force) FILTER (
            WHERE month = 12
        ), 0) AS closing_in_force

    FROM source

    GROUP BY GROUPING SETS (
        (year),
        (year, product_code),
        (year, province_code),
        (year, product_code, province_code)
    )
)

SELECT
    *,

    closing_in_force - opening_in_force
        AS net_growth,

    expirations - renewals
        AS net_expirations,

    100.0 * (closing_in_force - opening_in_force)
        / NULLIF(opening_in_force, 0)
        AS growth_pct

FROM aggregated;


-- 5. Compare policy growth with financial growth.

CREATE TEMP TABLE ia004_financial_growth
ON COMMIT DROP AS

WITH financials AS (
    SELECT
        EXTRACT(YEAR FROM month_start)::integer
            AS year,

        SUM(written_premium) AS written_premium,
        SUM(earned_premium) AS earned_premium,
        SUM(earned_exposure) AS earned_exposure,
        SUM(underwriting_result) AS underwriting_result

    FROM analytics.v_monthly_profitability

    GROUP BY 1
),

previous AS (
    SELECT
        *,

        LAG(written_premium) OVER (
            ORDER BY year
        ) AS prior_written_premium,

        LAG(earned_premium) OVER (
            ORDER BY year
        ) AS prior_earned_premium,

        LAG(earned_exposure) OVER (
            ORDER BY year
        ) AS prior_earned_exposure

    FROM financials
)

SELECT
    f.year,

    g.opening_in_force,
    g.closing_in_force,
    g.net_growth,
    g.growth_pct AS in_force_growth_pct,

    f.written_premium,
    f.earned_premium,
    f.earned_exposure,
    f.underwriting_result,

    100 * (f.written_premium - f.prior_written_premium)
        / NULLIF(f.prior_written_premium, 0)
        AS written_premium_growth_pct,

    100 * (f.earned_premium - f.prior_earned_premium)
        / NULLIF(f.prior_earned_premium, 0)
        AS earned_premium_growth_pct,

    100 * (f.earned_exposure - f.prior_earned_exposure)
        / NULLIF(f.prior_earned_exposure, 0)
        AS exposure_growth_pct,

    f.earned_premium / NULLIF(f.earned_exposure, 0)
        AS premium_per_exposure

FROM previous f

JOIN ia004_growth g
  ON g.year = f.year
 AND g.product_code = 'ALL'
 AND g.province_code = 'ALL'

WHERE f.year >= 2023;


-- 6. Cancellation rates with matched annual denominators.

CREATE TEMP TABLE ia004_cancellations
ON COMMIT DROP AS

SELECT
    v.year,

    COALESCE(p.product_code, 'ALL')
        AS product_code,

    COALESCE(r.province_code, 'ALL')
        AS province_code,

    SUM(v.active_terms) AS active_terms,

    SUM(v.cancelled_active_terms)
        AS cancelled_active_terms,

    SUM(v.opening_boundary_cancellations)
        AS boundary_cancellations,

    100.0 * SUM(v.cancelled_active_terms)
        / NULLIF(SUM(v.active_terms), 0)
        AS cancellation_rate_pct

FROM analytics.v_annual_policy_activity v

JOIN insurance.products p USING (product_id)
JOIN insurance.regions r USING (region_id)

WHERE v.year BETWEEN 2023 AND 2025

GROUP BY GROUPING SETS (
    (v.year),
    (v.year, p.product_code),
    (v.year, r.province_code),
    (v.year, p.product_code, r.province_code)
);


-- 7. Cancellation reasons and policy tenure.
-- Include boundary events for complete event reconciliation.

CREATE TEMP TABLE ia004_cancellation_reasons
ON COMMIT DROP AS

SELECT
    EXTRACT(YEAR FROM t.cancellation_date)::integer
        AS year,

    COALESCE(p.product_code, 'ALL')
        AS product_code,

    COALESCE(r.province_code, 'ALL')
        AS province_code,

    t.cancellation_reason,

    COUNT(*) AS cancellation_events,

    COUNT(*) FILTER (
        WHERE EXTRACT(MONTH FROM t.cancellation_date) = 1
          AND EXTRACT(DAY FROM t.cancellation_date) = 1
    ) AS opening_boundary_events,

    AVG(t.cancellation_date - t.inception_date)
        AS average_term_days_before_cancellation,

    COUNT(*) FILTER (
        WHERE t.business_type = 'new'
    ) AS new_business_cancellations,

    COUNT(*) FILTER (
        WHERE t.business_type = 'renewal'
    ) AS renewal_cancellations

FROM insurance.policy_terms t

JOIN insurance.policies pol USING (policy_id)

JOIN insurance.products p
  ON p.product_id = pol.product_id

JOIN insurance.regions r
  ON r.region_id = t.region_id

WHERE t.cancellation_date >= DATE '2023-01-01'
  AND t.cancellation_date < DATE '2026-01-01'

GROUP BY GROUPING SETS (
    (
        EXTRACT(YEAR FROM t.cancellation_date),
        t.cancellation_reason
    ),
    (
        EXTRACT(YEAR FROM t.cancellation_date),
        p.product_code,
        r.province_code,
        t.cancellation_reason
    )
);


-- 8. Reconcile analytical outputs.

DO $$
BEGIN

    IF (
        SELECT COUNT(*)
        FROM ia004_renewals
        WHERE product_code = 'ALL'
          AND province_code = 'ALL'
          AND risk_segment = 'ALL'
          AND broker_code = 'ALL'
    ) <> 3 OR (
        SELECT COUNT(*)
        FROM ia004_financial_growth
    ) <> 3 THEN
        RAISE EXCEPTION 'Annual population mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Annual reporting populations.';


    IF EXISTS (
        SELECT 1
        FROM ia004_renewals

        WHERE eligible <> resolved + pending

           OR resolved <>
                renewed
                + customer_nonrenewal
                + insurer_nonrenewal

           OR renewed > resolved_offered
           OR resolved_offered > offered

           OR ABS(
               retention_pct
               + customer_nonrenewal_pct
               + insurer_nonrenewal_pct
               - 100
           ) > 0.00000001
    ) THEN
        RAISE EXCEPTION 'Renewal identity failure.';
    END IF;

    RAISE NOTICE 'PASS: Renewal outcome and rate identities.';


    IF EXISTS (
        SELECT
            year,
            SUM(eligible),
            SUM(resolved),
            SUM(pending),
            SUM(renewed),
            SUM(customer_nonrenewal),
            SUM(insurer_nonrenewal)

        FROM ia004_renewals

        WHERE product_code <> 'ALL'
          AND province_code <> 'ALL'
          AND risk_segment = 'ALL'
          AND broker_code = 'ALL'

        GROUP BY year

        EXCEPT ALL

        SELECT
            year,
            eligible,
            resolved,
            pending,
            renewed,
            customer_nonrenewal,
            insurer_nonrenewal

        FROM ia004_renewals

        WHERE product_code = 'ALL'
          AND province_code = 'ALL'
          AND risk_segment = 'ALL'
          AND broker_code = 'ALL'
    ) THEN
        RAISE EXCEPTION 'Renewal segment reconciliation failed.';
    END IF;

    RAISE NOTICE 'PASS: Renewal segment-to-portfolio totals.';


    IF EXISTS (
        SELECT 1
        FROM ia004_retention_changes

        WHERE ABS(
            retention_change_pp
            + customer_nonrenewal_change_pp
            + insurer_nonrenewal_change_pp
        ) > 0.00000001
    ) THEN
        RAISE EXCEPTION 'Retention change attribution mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Retention change attribution.';


    IF EXISTS (
        SELECT
            year,
            SUM(offered),
            SUM(resolved_offered),
            SUM(renewed)

        FROM ia004_offer_bands

        WHERE product_code = 'ALL'

        GROUP BY year

        EXCEPT ALL

        SELECT
            year,
            offered,
            resolved_offered,
            renewed

        FROM ia004_renewals

        WHERE product_code = 'ALL'
          AND province_code = 'ALL'
          AND risk_segment = 'ALL'
          AND broker_code = 'ALL'
    ) THEN
        RAISE EXCEPTION 'Renewal offer band reconciliation failed.';
    END IF;

    RAISE NOTICE 'PASS: Offer band populations.';


    IF EXISTS (
        SELECT 1
        FROM ia004_offer_bands

        WHERE offered <> resolved_offered + pending
           OR renewed > resolved_offered
    ) THEN
        RAISE EXCEPTION 'Invalid renewal offer population.';
    END IF;

    RAISE NOTICE 'PASS: Offer acceptance denominators.';


    IF EXISTS (
        SELECT 1
        FROM ia004_growth

        WHERE opening_in_force
            + new_business
            + renewals
            - cancellations
            - expirations
            <> closing_in_force
    ) THEN
        RAISE EXCEPTION 'Annual growth bridge mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Annual policy growth bridges.';


    IF EXISTS (
        SELECT 1
        FROM ia004_growth g

        JOIN ia004_renewals r
          ON r.year = g.year
         AND r.product_code = 'ALL'
         AND r.province_code = 'ALL'
         AND r.risk_segment = 'ALL'
         AND r.broker_code = 'ALL'

        WHERE g.product_code = 'ALL'
          AND g.province_code = 'ALL'

          AND (
              g.expirations <> r.eligible
              OR g.renewals <> r.renewed
              OR g.net_expirations <>
                    r.customer_nonrenewal
                    + r.insurer_nonrenewal
                    + r.pending
          )
    ) THEN
        RAISE EXCEPTION 'Renewal-to-growth reconciliation failed.';
    END IF;

    RAISE NOTICE 'PASS: Renewal outcomes reconcile to portfolio growth.';


    IF EXISTS (
        SELECT
            year,
            SUM(opening_in_force),
            SUM(new_business),
            SUM(renewals),
            SUM(cancellations),
            SUM(expirations),
            SUM(closing_in_force)

        FROM ia004_growth

        WHERE product_code <> 'ALL'
          AND province_code <> 'ALL'

        GROUP BY year

        EXCEPT ALL

        SELECT
            year,
            opening_in_force,
            new_business,
            renewals,
            cancellations,
            expirations,
            closing_in_force

        FROM ia004_growth

        WHERE product_code = 'ALL'
          AND province_code = 'ALL'
    ) THEN
        RAISE EXCEPTION 'Growth segment aggregation failed.';
    END IF;

    RAISE NOTICE 'PASS: Growth segment-to-portfolio reconciliation.';


    IF EXISTS (
        SELECT 1
        FROM ia004_cancellations

        WHERE cancelled_active_terms > active_terms
           OR cancelled_active_terms < 0
           OR boundary_cancellations < 0
    ) THEN
        RAISE EXCEPTION 'Invalid cancellation denominator.';
    END IF;

    RAISE NOTICE 'PASS: Matched cancellation denominators.';


    IF EXISTS (
        SELECT
            year,
            SUM(cancellation_events),
            SUM(opening_boundary_events)

        FROM ia004_cancellation_reasons

        WHERE product_code = 'ALL'
          AND province_code = 'ALL'

        GROUP BY year

        EXCEPT ALL

        SELECT
            year,
            cancelled_active_terms + boundary_cancellations,
            boundary_cancellations

        FROM ia004_cancellations

        WHERE product_code = 'ALL'
          AND province_code = 'ALL'
    ) THEN
        RAISE EXCEPTION 'Cancellation reason reconciliation failed.';
    END IF;

    RAISE NOTICE 'PASS: Cancellation reason population.';


    IF EXISTS (
        SELECT 1
        FROM ia004_growth g

        JOIN ia004_cancellations c
          USING (year, product_code, province_code)

        WHERE g.cancellations <>
            c.cancelled_active_terms + c.boundary_cancellations
    ) THEN
        RAISE EXCEPTION 'Cancellation movement reconciliation failed.';
    END IF;

    RAISE NOTICE 'PASS: Cancellation events reconcile to growth.';

END
$$;


-- 9. Display management evidence.

\echo
\echo === ANNUAL RETENTION PERFORMANCE ===

SELECT
    year,
    eligible,
    resolved,
    pending,
    renewed,
    customer_nonrenewal,
    insurer_nonrenewal,
    ROUND(retention_pct, 2) AS retention_pct,
    ROUND(offer_acceptance_pct, 2) AS acceptance_pct,
    ROUND(offered_premium_change_pct, 2) AS offer_change_pct,
    ROUND(accepted_premium_change_pct, 2) AS accepted_change_pct

FROM ia004_renewals

WHERE product_code = 'ALL'
  AND province_code = 'ALL'
  AND risk_segment = 'ALL'
  AND broker_code = 'ALL'

ORDER BY year;


\echo
\echo === PRODUCT RETENTION CHANGES ===

SELECT
    product_code,
    resolved_2024,
    resolved_2025,
    ROUND(retention_2024, 2) AS retention_2024,
    ROUND(retention_2025, 2) AS retention_2025,
    ROUND(retention_change_pp, 2) AS change_pp,

    ROUND(customer_nonrenewal_change_pp, 2)
        AS customer_nonrenewal_change_pp,

    ROUND(insurer_nonrenewal_change_pp, 2)
        AS insurer_nonrenewal_change_pp,

    ROUND(renewal_difference_at_prior_rate, 2)
        AS renewal_difference

FROM ia004_retention_changes

WHERE product_code <> 'ALL'
  AND province_code = 'ALL'
  AND risk_segment = 'ALL'
  AND broker_code = 'ALL'

ORDER BY retention_change_pp;


\echo
\echo === PRODUCT-PROVINCE RETENTION CHANGES ===

SELECT
    product_code,
    province_code,
    resolved_2024,
    resolved_2025,
    ROUND(retention_2024, 2) AS retention_2024,
    ROUND(retention_2025, 2) AS retention_2025,
    ROUND(retention_change_pp, 2) AS change_pp,

    ROUND(customer_nonrenewal_change_pp, 2)
        AS customer_change_pp,

    ROUND(insurer_nonrenewal_change_pp, 2)
        AS insurer_change_pp,

    ROUND(offered_premium_change_2025, 2)
        AS offer_change_2025_pct,

    ROUND(renewal_difference_at_prior_rate, 2)
        AS renewal_difference

FROM ia004_retention_changes

WHERE product_code <> 'ALL'
  AND province_code <> 'ALL'
  AND risk_segment = 'ALL'
  AND broker_code = 'ALL'

ORDER BY renewal_difference_at_prior_rate;


\echo
\echo === RISK SEGMENT RETENTION ===

SELECT
    year,
    risk_segment,
    resolved,
    renewed,

    ROUND(retention_pct, 2)
        AS retention_pct,

    ROUND(customer_nonrenewal_pct, 2)
        AS customer_nonrenewal_pct,

    ROUND(insurer_nonrenewal_pct, 2)
        AS insurer_nonrenewal_pct,

    ROUND(offered_premium_change_pct, 2)
        AS offer_change_pct

FROM ia004_renewals

WHERE product_code = 'ALL'
  AND province_code = 'ALL'
  AND risk_segment <> 'ALL'
  AND broker_code = 'ALL'

ORDER BY risk_segment, year;


\echo
\echo === RENEWAL OFFER CHANGE AND ACCEPTANCE ===

SELECT
    year,
    premium_change_band,
    offered,
    resolved_offered,
    pending,
    renewed,

    ROUND(acceptance_pct, 2)
        AS acceptance_pct,

    ROUND(weighted_offer_change_pct, 2)
        AS offer_change_pct

FROM ia004_offer_bands

WHERE product_code = 'ALL'
  AND year IN (2024, 2025)

ORDER BY year, premium_change_band;


\echo
\echo === CONDOMINIUM RENEWAL OFFER ACCEPTANCE ===

SELECT
    year,
    premium_change_band,
    resolved_offered,
    renewed,
    ROUND(acceptance_pct, 2) AS acceptance_pct

FROM ia004_offer_bands

WHERE product_code = 'CONDO'
  AND year IN (2024, 2025)

ORDER BY year, premium_change_band;


\echo
\echo === ANNUAL PORTFOLIO GROWTH BRIDGE ===

SELECT
    g.year,
    g.opening_in_force,
    g.new_business,
    g.cancellations,
    r.customer_nonrenewal,
    r.insurer_nonrenewal,
    r.pending,
    g.closing_in_force,
    g.net_growth,

    ROUND(g.growth_pct, 2)
        AS growth_pct

FROM ia004_growth g

JOIN ia004_renewals r
  ON r.year = g.year
 AND r.product_code = 'ALL'
 AND r.province_code = 'ALL'
 AND r.risk_segment = 'ALL'
 AND r.broker_code = 'ALL'

WHERE g.product_code = 'ALL'
  AND g.province_code = 'ALL'

ORDER BY g.year;


\echo
\echo === PORTFOLIO FINANCIAL AND EXPOSURE GROWTH ===

SELECT
    year,
    closing_in_force,

    ROUND(in_force_growth_pct, 2)
        AS policy_growth_pct,

    ROUND(written_premium_growth_pct, 2)
        AS written_growth_pct,

    ROUND(earned_premium_growth_pct, 2)
        AS earned_growth_pct,

    ROUND(exposure_growth_pct, 2)
        AS exposure_growth_pct,

    ROUND(premium_per_exposure, 2)
        AS premium_per_exposure,

    underwriting_result

FROM ia004_financial_growth

ORDER BY year;


\echo
\echo === PRODUCT-PROVINCE GROWTH IN 2025 ===

SELECT
    product_code,
    province_code,
    opening_in_force,
    new_business,
    renewals,
    cancellations,
    expirations,
    closing_in_force,
    net_growth,
    ROUND(growth_pct, 2) AS growth_pct

FROM ia004_growth

WHERE year = 2025
  AND product_code <> 'ALL'
  AND province_code <> 'ALL'

ORDER BY net_growth DESC;


\echo
\echo === ANNUAL CANCELLATION RATES ===

SELECT
    year,
    product_code,
    active_terms,
    cancelled_active_terms,
    boundary_cancellations,

    ROUND(cancellation_rate_pct, 2)
        AS cancellation_rate_pct

FROM ia004_cancellations

WHERE province_code = 'ALL'

ORDER BY product_code, year;


\echo
\echo === PRODUCT-PROVINCE CANCELLATION RATES IN 2025 ===

SELECT
    product_code,
    province_code,
    active_terms,
    cancelled_active_terms,

    ROUND(cancellation_rate_pct, 2)
        AS cancellation_rate_pct

FROM ia004_cancellations

WHERE year = 2025
  AND product_code <> 'ALL'
  AND province_code <> 'ALL'

ORDER BY cancellation_rate_pct DESC;


\echo
\echo === CANCELLATION REASONS ===

SELECT
    year,
    cancellation_reason,
    cancellation_events,
    new_business_cancellations,
    renewal_cancellations,

    ROUND(average_term_days_before_cancellation, 2)
        AS average_term_days

FROM ia004_cancellation_reasons

WHERE product_code = 'ALL'
  AND province_code = 'ALL'

ORDER BY year, cancellation_events DESC;


\echo
\echo === BROKER RETENTION SCREENING ===

SELECT
    broker_code,
    resolved_2024,
    resolved_2025,
    ROUND(retention_2024, 2) AS retention_2024,
    ROUND(retention_2025, 2) AS retention_2025,
    ROUND(retention_change_pp, 2) AS change_pp,

    ROUND(renewal_difference_at_prior_rate, 2)
        AS renewal_difference

FROM ia004_retention_changes

WHERE broker_code <> 'ALL'
  AND resolved_2024 >= 100
  AND resolved_2025 >= 100

ORDER BY renewal_difference_at_prior_rate

LIMIT 10;


-- 10. Export reproducible evidence.

\copy (SELECT * FROM ia004_renewals ORDER BY year, product_code, province_code, risk_segment, broker_code) TO 'private/ia-004/renewals.csv' WITH (FORMAT CSV, HEADER TRUE)

\copy (SELECT * FROM ia004_retention_changes ORDER BY product_code, province_code, risk_segment, broker_code) TO 'private/ia-004/retention_changes.csv' WITH (FORMAT CSV, HEADER TRUE)

\copy (SELECT * FROM ia004_offer_bands ORDER BY year, product_code, premium_change_band) TO 'private/ia-004/offer_bands.csv' WITH (FORMAT CSV, HEADER TRUE)

\copy (SELECT * FROM ia004_growth ORDER BY year, product_code, province_code) TO 'private/ia-004/policy_growth.csv' WITH (FORMAT CSV, HEADER TRUE)

\copy (SELECT * FROM ia004_financial_growth ORDER BY year) TO 'private/ia-004/financial_growth.csv' WITH (FORMAT CSV, HEADER TRUE)

\copy (SELECT * FROM ia004_cancellations ORDER BY year, product_code, province_code) TO 'private/ia-004/cancellations.csv' WITH (FORMAT CSV, HEADER TRUE)

\copy (SELECT * FROM ia004_cancellation_reasons ORDER BY year, product_code, province_code, cancellation_reason) TO 'private/ia-004/cancellation_reasons.csv' WITH (FORMAT CSV, HEADER TRUE)

COMMIT;

\echo IA-004 analytical queries completed successfully.
