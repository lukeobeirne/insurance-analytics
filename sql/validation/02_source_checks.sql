-- Executed inside the ingestion transaction.
-- Any failed rule prevents the entire load from committing.

DO $$
DECLARE
    cutoff date;
    history date;
BEGIN
    SELECT valuation_date, history_start
    INTO cutoff, history
    FROM ingestion_context;

    -- Source event dates must fall within observed history.

    IF EXISTS (
        SELECT 1
        FROM insurance.policy_terms
        WHERE inception_date NOT BETWEEN history AND cutoff
           OR cancellation_date > cutoff

        UNION ALL

        SELECT 1
        FROM insurance.submissions
        WHERE submission_date NOT BETWEEN history AND cutoff
           OR quote_date > cutoff
           OR decision_date > cutoff
           OR bind_date > cutoff

        UNION ALL

        SELECT 1
        FROM insurance.premium_transactions
        WHERE booking_date NOT BETWEEN history AND cutoff

        UNION ALL

        SELECT 1
        FROM insurance.claims
        WHERE accident_date NOT BETWEEN history AND cutoff
           OR report_date > cutoff
           OR closure_date > cutoff

        UNION ALL

        SELECT 1
        FROM insurance.claim_transactions
        WHERE transaction_date NOT BETWEEN history AND cutoff

        UNION ALL

        SELECT 1
        FROM insurance.renewal_outcomes
        WHERE renewal_due_date NOT BETWEEN history AND cutoff
           OR decision_date > cutoff

        UNION ALL

        SELECT 1
        FROM insurance.expenses
        WHERE month_start NOT BETWEEN
            date_trunc('month', history)::date AND cutoff
    ) THEN
        RAISE EXCEPTION 'Source valuation boundary violation.';
    END IF;

    RAISE NOTICE 'PASS: Source valuation boundaries.';

    -- Every policy must have an initial term.

    IF EXISTS (
        SELECT 1
        FROM insurance.policies p
        WHERE NOT EXISTS (
            SELECT 1
            FROM insurance.policy_terms t
            WHERE t.policy_id = p.policy_id
              AND t.term_number = 1
        )
    ) THEN
        RAISE EXCEPTION 'Policy without an initial term.';
    END IF;

    -- Renewal terms must be consecutive and non-overlapping.

    IF EXISTS (
        SELECT 1
        FROM insurance.policy_terms t
        LEFT JOIN insurance.policy_terms prior
          ON prior.policy_id = t.policy_id
         AND prior.term_number = t.term_number - 1
        WHERE t.term_number > 1
          AND (
              prior.policy_term_id IS NULL
              OR prior.cancellation_date IS NOT NULL
              OR prior.scheduled_expiry_date <> t.inception_date
              OR prior.region_id <> t.region_id
          )
    ) THEN
        RAISE EXCEPTION 'Invalid policy term continuity.';
    END IF;

    RAISE NOTICE 'PASS: Policy term continuity.';

    -- Confirm customer and product compatibility.

    IF EXISTS (
        SELECT 1
        FROM insurance.policies p
        JOIN insurance.customers c
          ON c.customer_id = p.customer_id
        JOIN insurance.products pr
          ON pr.product_id = p.product_id
        WHERE
            (pr.insurance_line = 'commercial'
             AND c.customer_type <> 'organization')
         OR (pr.insurance_line = 'personal'
             AND c.customer_type <> 'individual')
    ) THEN
        RAISE EXCEPTION 'Customer/product mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Customer and product compatibility.';

    -- Bound submissions must agree with issued policy terms.

    IF EXISTS (
        SELECT 1
        FROM insurance.submissions s
        JOIN insurance.policy_terms t
          ON t.policy_term_id = s.bound_policy_term_id
        JOIN insurance.policies p
          ON p.policy_id = t.policy_id
        WHERE t.term_number <> 1
           OR s.bind_date > t.inception_date
           OR s.product_id <> p.product_id
           OR s.region_id <> t.region_id
           OR s.broker_id <> t.broker_id
           OR s.risk_segment <> t.risk_segment
           OR s.quoted_premium <> t.initial_term_premium
    ) THEN
        RAISE EXCEPTION 'Bound submission mismatch.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM insurance.policy_terms t
        WHERE t.term_number = 1
          AND NOT EXISTS (
              SELECT 1
              FROM insurance.submissions s
              WHERE s.bound_policy_term_id = t.policy_term_id
          )
    ) THEN
        RAISE EXCEPTION 'Initial term without bound submission.';
    END IF;

    RAISE NOTICE 'PASS: Submission-to-policy reconciliation.';

    -- Every term requires exactly one matching issuance.

    IF EXISTS (
        SELECT 1
        FROM insurance.policy_terms t
        LEFT JOIN insurance.premium_transactions p
          ON p.policy_term_id = t.policy_term_id
         AND p.transaction_type = 'issuance'
        WHERE p.premium_transaction_id IS NULL
           OR p.effective_from <> t.inception_date
           OR p.effective_to <> t.scheduled_expiry_date
           OR p.written_premium_amount <> t.initial_term_premium
    ) THEN
        RAISE EXCEPTION 'Issuance reconciliation failure.';
    END IF;

    RAISE NOTICE 'PASS: Premium issuance reconciliation.';

    -- Validate effective dates for all premium movements.

    IF EXISTS (
        SELECT 1
        FROM insurance.premium_transactions p
        JOIN insurance.policy_terms t
          ON t.policy_term_id = p.policy_term_id
        WHERE p.effective_from < t.inception_date
           OR p.effective_to <> t.scheduled_expiry_date
           OR (
               p.transaction_type = 'endorsement'
               AND (
                   p.effective_from <= t.inception_date
                   OR p.effective_from >= COALESCE(
                       t.cancellation_date,
                       t.scheduled_expiry_date
                   )
               )
           )
           OR (
               p.transaction_type = 'cancellation'
               AND p.effective_from IS DISTINCT FROM
                   t.cancellation_date
           )
    ) THEN
        RAISE EXCEPTION 'Invalid premium transaction period.';
    END IF;

    RAISE NOTICE 'PASS: Premium transaction periods.';

    -- Reconstruct cancellation return premium independently
    -- using PostgreSQL numeric arithmetic.

    IF EXISTS (
        SELECT 1
        FROM insurance.policy_terms t
        LEFT JOIN insurance.premium_transactions c
          ON c.policy_term_id = t.policy_term_id
         AND c.transaction_type = 'cancellation'
        WHERE
            (t.cancellation_date IS NULL
             AND c.premium_transaction_id IS NOT NULL)
         OR (t.cancellation_date IS NOT NULL
             AND c.premium_transaction_id IS NULL)
    ) THEN
        RAISE EXCEPTION 'Cancellation transaction mismatch.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM insurance.policy_terms t
        JOIN insurance.premium_transactions c
          ON c.policy_term_id = t.policy_term_id
         AND c.transaction_type = 'cancellation'
        JOIN insurance.premium_transactions p
          ON p.policy_term_id = t.policy_term_id
         AND p.transaction_type <> 'cancellation'
        GROUP BY
            t.policy_term_id,
            t.cancellation_date,
            c.written_premium_amount
        HAVING c.written_premium_amount <> SUM(
            ROUND(
                p.written_premium_amount
                * (t.cancellation_date - p.effective_from)::numeric
                / (p.effective_to - p.effective_from),
                2
            )
            - p.written_premium_amount
        )
    ) THEN
        RAISE EXCEPTION 'Cancellation amount mismatch.';
    END IF;

    RAISE NOTICE 'PASS: Cancellation premium reconciliation.';

    -- Claims must arise during active insurance coverage.

    IF EXISTS (
        SELECT 1
        FROM insurance.claims c
        JOIN insurance.policy_terms t
          ON t.policy_term_id = c.policy_term_id
        WHERE c.accident_date < t.inception_date
           OR c.accident_date >= COALESCE(
               t.cancellation_date,
               t.scheduled_expiry_date
           )
    ) THEN
        RAISE EXCEPTION 'Claim outside active coverage.';
    END IF;

    RAISE NOTICE 'PASS: Claims coverage eligibility.';

    -- Financial movements must occur after reporting and
    -- no later than closure, where applicable.

    IF EXISTS (
        SELECT 1
        FROM insurance.claim_transactions tx
        JOIN insurance.claims c
          ON c.claim_id = tx.claim_id
        WHERE tx.transaction_date < c.report_date
           OR tx.transaction_date > COALESCE(
               c.closure_date, cutoff
           )
    ) THEN
        RAISE EXCEPTION 'Claim transaction chronology failure.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM insurance.claims c
        WHERE NOT EXISTS (
            SELECT 1
            FROM insurance.claim_transactions tx
            WHERE tx.claim_id = c.claim_id
        )
    ) THEN
        RAISE EXCEPTION 'Claim without financial records.';
    END IF;

    RAISE NOTICE 'PASS: Claim transaction chronology.';

    -- Reconstruct reserve balances using SQL window functions.

    IF EXISTS (
        SELECT 1
        FROM (
            SELECT
                claim_id,
                transaction_type,
                SUM(amount) OVER (
                    PARTITION BY claim_id, transaction_type
                    ORDER BY
                        transaction_date,
                        claim_transaction_id
                    ROWS BETWEEN UNBOUNDED PRECEDING
                        AND CURRENT ROW
                ) AS outstanding_reserve
            FROM insurance.claim_transactions
            WHERE transaction_type IN (
                'indemnity_reserve_change',
                'lae_reserve_change'
            )
        ) balances
        WHERE outstanding_reserve < 0
    ) THEN
        RAISE EXCEPTION 'Negative historical case reserve.';
    END IF;

    RAISE NOTICE 'PASS: Historical reserve balances.';

    -- Closed claims must have no outstanding case reserves.

    IF EXISTS (
        SELECT 1
        FROM insurance.claims c
        JOIN insurance.claim_transactions tx
          ON tx.claim_id = c.claim_id
        WHERE c.closure_date IS NOT NULL
          AND tx.transaction_type IN (
              'indemnity_reserve_change',
              'lae_reserve_change'
          )
        GROUP BY c.claim_id, tx.transaction_type
        HAVING SUM(tx.amount) <> 0
    ) THEN
        RAISE EXCEPTION 'Closed claim with outstanding reserves.';
    END IF;

    RAISE NOTICE 'PASS: Closed claim reserve balances.';

    -- Reported indemnity must respect the simplified limit.

    IF EXISTS (
        SELECT 1
        FROM insurance.claims c
        JOIN insurance.policy_terms t
          ON t.policy_term_id = c.policy_term_id
        JOIN insurance.claim_transactions tx
          ON tx.claim_id = c.claim_id
        WHERE tx.transaction_type IN (
            'indemnity_payment',
            'indemnity_reserve_change'
        )
        GROUP BY c.claim_id, t.insured_value
        HAVING SUM(tx.amount) > t.insured_value
    ) THEN
        RAISE EXCEPTION 'Reported indemnity exceeds insured limit.';
    END IF;

    RAISE NOTICE 'PASS: Claim indemnity limits.';

    -- Every eligible expired term requires a renewal outcome.

    IF EXISTS (
        SELECT 1
        FROM insurance.policy_terms t
        WHERE t.cancellation_date IS NULL
          AND t.scheduled_expiry_date <= cutoff
          AND NOT EXISTS (
              SELECT 1
              FROM insurance.renewal_outcomes r
              WHERE r.prior_policy_term_id = t.policy_term_id
          )
    ) THEN
        RAISE EXCEPTION 'Missing eligible renewal opportunity.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM insurance.renewal_outcomes r
        JOIN insurance.policy_terms prior
          ON prior.policy_term_id = r.prior_policy_term_id
        WHERE prior.cancellation_date IS NOT NULL
           OR r.renewal_due_date <> prior.scheduled_expiry_date
           OR (
               r.renewal_outcome = 'insurer_nonrenewal'
               AND r.renewal_offer_premium IS NOT NULL
           )
           OR (
               r.renewal_outcome <> 'insurer_nonrenewal'
               AND r.renewal_offer_premium IS NULL
           )
    ) THEN
        RAISE EXCEPTION 'Invalid renewal opportunity.';
    END IF;

    RAISE NOTICE 'PASS: Renewal opportunity eligibility.';

    -- Successful renewals must match subsequent policy terms.

    IF EXISTS (
        SELECT 1
        FROM insurance.renewal_outcomes r
        JOIN insurance.policy_terms prior
          ON prior.policy_term_id = r.prior_policy_term_id
        JOIN insurance.policy_terms renewed
          ON renewed.policy_term_id = r.renewed_policy_term_id
        WHERE prior.policy_id <> renewed.policy_id
           OR renewed.term_number <> prior.term_number + 1
           OR renewed.inception_date <> r.renewal_due_date
           OR renewed.initial_term_premium <>
              r.renewal_offer_premium
    ) THEN
        RAISE EXCEPTION 'Renewed policy term mismatch.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM insurance.policy_terms t
        WHERE t.term_number > 1
          AND NOT EXISTS (
              SELECT 1
              FROM insurance.renewal_outcomes r
              WHERE r.renewed_policy_term_id = t.policy_term_id
          )
    ) THEN
        RAISE EXCEPTION 'Renewal term without successful outcome.';
    END IF;

    RAISE NOTICE 'PASS: Renewal-to-policy reconciliation.';
END
$$;

-- Display authoritative source counts.

SELECT
    table_name,
    expected_rows
FROM ingestion_expected
ORDER BY load_order;

SELECT
    SUM(expected_rows) AS total_reconciled_source_records
FROM ingestion_expected;

-- Display financial control totals.

SELECT
    transaction_type,
    COUNT(*) AS records,
    SUM(written_premium_amount) AS amount
FROM insurance.premium_transactions
GROUP BY transaction_type
ORDER BY transaction_type;

SELECT
    SUM(written_premium_amount) AS total_written_premium
FROM insurance.premium_transactions;

SELECT
    transaction_type,
    COUNT(*) AS records,
    SUM(amount) AS amount
FROM insurance.claim_transactions
GROUP BY transaction_type
ORDER BY transaction_type;

SELECT
    SUM(amount) AS total_reported_incurred
FROM insurance.claim_transactions;

SELECT
    expense_category,
    COUNT(*) AS records,
    SUM(amount) AS amount
FROM insurance.expenses
GROUP BY expense_category
ORDER BY expense_category;

SELECT
    SUM(amount) AS total_underwriting_expenses
FROM insurance.expenses;

\echo PASS: All cross-record source checks completed.
