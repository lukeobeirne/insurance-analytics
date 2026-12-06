-- Verify required tables before exercising constraints.

DO $$
DECLARE
    expected_table text;
BEGIN
    FOREACH expected_table IN ARRAY ARRAY[
        'insurance.customers',
        'insurance.products',
        'insurance.regions',
        'insurance.brokers',
        'insurance.policies',
        'insurance.policy_terms',
        'insurance.submissions',
        'insurance.premium_transactions',
        'insurance.claims',
        'insurance.claim_transactions',
        'insurance.expenses',
        'insurance.renewal_outcomes',
        'analytics.calendar',
        'analytics.monthly_earnings'
    ]
    LOOP
        IF to_regclass(expected_table) IS NULL THEN
            RAISE EXCEPTION 'Missing table: %', expected_table;
        END IF;

        RAISE NOTICE 'PASS: Table %', expected_table;
    END LOOP;
END
$$;

-- Valid records are temporary and will be rolled back.

SAVEPOINT schema_fixture;

INSERT INTO insurance.customers
VALUES (1, 'individual');

INSERT INTO insurance.products
VALUES (1, 'HOME', 'Homeowners', 'personal');

INSERT INTO insurance.regions
VALUES (1, 'BC', 'British Columbia');

INSERT INTO insurance.brokers
VALUES (1, 'TEST001', 'Synthetic Test Broker');

INSERT INTO insurance.policies
VALUES (1, 1, 1);

INSERT INTO insurance.policy_terms
VALUES
(
    1, 1, 1, 1, 1,
    '2023-01-01', '2024-01-01',
    NULL, NULL, 'new', 'standard',
    500000, 1000, 1200
),
(
    2, 1, 2, 1, 1,
    '2024-01-01', '2025-01-01',
    NULL, NULL, 'renewal', 'standard',
    520000, 1000, 1260
);

INSERT INTO insurance.submissions
VALUES
(
    1, 1, 1, 1,
    '2022-12-15', '2022-12-20',
    1200, '2022-12-22', '2022-12-22',
    'bound', 'standard', 1
);

INSERT INTO insurance.premium_transactions
VALUES
(
    1, 1, 'issuance',
    '2023-01-01', '2023-01-01',
    '2024-01-01', 1200
);

INSERT INTO insurance.claims
VALUES
(
    1, 1, '2023-03-01', '2023-03-05',
    '2023-04-01', 'water_damage'
);

INSERT INTO insurance.claim_transactions
VALUES
    (1, 1, '2023-03-05', 'indemnity_reserve_change', 5000),
    (2, 1, '2023-04-01', 'indemnity_payment', 5000),
    (3, 1, '2023-04-01', 'indemnity_reserve_change', -5000);

INSERT INTO insurance.expenses
VALUES (1, '2023-01-01', 1, 1, 'commission', 180);

INSERT INTO insurance.renewal_outcomes
VALUES
(
    1, 1, '2024-01-01',
    'renewed', '2023-12-15', 1260, 2
);

INSERT INTO analytics.calendar
VALUES
(
    '2023-01-01', 2023, 1, 1,
    '2023-01-01', '2023-01-31',
    '2023-01-01', '2023-12-31'
);

INSERT INTO analytics.monthly_earnings
VALUES (1, '2023-01-01', 31, 0.084931506849, 101.92);

\echo PASS: Valid records accepted across all 14 tables.

-- Verify that invalid records are rejected.

DO $$
BEGIN
    BEGIN
        INSERT INTO insurance.customers
        VALUES (1, 'individual');

        RAISE EXCEPTION 'Duplicate primary key accepted.';
    EXCEPTION
        WHEN unique_violation THEN
            RAISE NOTICE 'PASS: Duplicate primary key rejected.';
    END;

    BEGIN
        INSERT INTO insurance.policies
        VALUES (2, 999999, 1);

        RAISE EXCEPTION 'Invalid foreign key accepted.';
    EXCEPTION
        WHEN foreign_key_violation THEN
            RAISE NOTICE 'PASS: Invalid foreign key rejected.';
    END;

    BEGIN
        INSERT INTO insurance.customers
        VALUES (2, 'invalid');

        RAISE EXCEPTION 'Invalid category accepted.';
    EXCEPTION
        WHEN check_violation THEN
            RAISE NOTICE 'PASS: Invalid category rejected.';
    END;

    BEGIN
        UPDATE insurance.policy_terms
        SET initial_term_premium = -100
        WHERE policy_term_id = 1;

        RAISE EXCEPTION 'Negative initial premium accepted.';
    EXCEPTION
        WHEN check_violation THEN
            RAISE NOTICE 'PASS: Negative initial premium rejected.';
    END;

    BEGIN
        UPDATE insurance.policy_terms
        SET cancellation_date = '2022-12-31',
            cancellation_reason = 'test'
        WHERE policy_term_id = 1;

        RAISE EXCEPTION 'Invalid cancellation date accepted.';
    EXCEPTION
        WHEN check_violation THEN
            RAISE NOTICE 'PASS: Invalid cancellation date rejected.';
    END;

    BEGIN
        INSERT INTO insurance.premium_transactions
        VALUES
        (
            2, 1, 'issuance',
            '2023-01-01', '2023-01-01',
            '2024-01-01', 1200
        );

        RAISE EXCEPTION 'Duplicate issuance accepted.';
    EXCEPTION
        WHEN unique_violation THEN
            RAISE NOTICE 'PASS: Duplicate issuance rejected.';
    END;

    BEGIN
        INSERT INTO insurance.claim_transactions
        VALUES (4, 1, '2023-04-01', 'indemnity_payment', -100);

        RAISE EXCEPTION 'Negative claim payment accepted.';
    EXCEPTION
        WHEN check_violation THEN
            RAISE NOTICE 'PASS: Negative claim payment rejected.';
    END;

    BEGIN
        UPDATE insurance.claims
        SET report_date = '2023-02-01'
        WHERE claim_id = 1;

        RAISE EXCEPTION 'Invalid claim chronology accepted.';
    EXCEPTION
        WHEN check_violation THEN
            RAISE NOTICE 'PASS: Invalid claim chronology rejected.';
    END;

    BEGIN
        UPDATE insurance.submissions
        SET bound_policy_term_id = NULL
        WHERE submission_id = 1;

        RAISE EXCEPTION 'Incomplete bound submission accepted.';
    EXCEPTION
        WHEN check_violation THEN
            RAISE NOTICE 'PASS: Incomplete bound submission rejected.';
    END;

    BEGIN
        UPDATE insurance.renewal_outcomes
        SET renewed_policy_term_id = NULL
        WHERE renewal_id = 1;

        RAISE EXCEPTION 'Incomplete renewal accepted.';
    EXCEPTION
        WHEN check_violation THEN
            RAISE NOTICE 'PASS: Incomplete renewal rejected.';
    END;

    BEGIN
        INSERT INTO insurance.expenses
        VALUES (2, '2023-01-01', 1, 1, 'commission', 200);

        RAISE EXCEPTION 'Duplicate expense allocation accepted.';
    EXCEPTION
        WHEN unique_violation THEN
            RAISE NOTICE 'PASS: Duplicate expense allocation rejected.';
    END;

    BEGIN
        UPDATE analytics.monthly_earnings
        SET earned_exposure = -0.1
        WHERE policy_term_id = 1;

        RAISE EXCEPTION 'Negative earned exposure accepted.';
    EXCEPTION
        WHEN check_violation THEN
            RAISE NOTICE 'PASS: Negative earned exposure rejected.';
    END;
END
$$;

ROLLBACK TO SAVEPOINT schema_fixture;
RELEASE SAVEPOINT schema_fixture;

-- Confirm that no test records remain.

DO $$
DECLARE
    relation record;
    row_count bigint;
BEGIN
    FOR relation IN
        SELECT schemaname, tablename
        FROM pg_tables
        WHERE schemaname IN ('insurance', 'analytics')
    LOOP
        EXECUTE format(
            'SELECT count(*) FROM %I.%I',
            relation.schemaname,
            relation.tablename
        )
        INTO row_count;

        IF row_count <> 0 THEN
            RAISE EXCEPTION
                'Unexpected records in %.%',
                relation.schemaname,
                relation.tablename;
        END IF;
    END LOOP;

    RAISE NOTICE 'PASS: All temporary test records removed.';
END
$$;

\echo All schema validation checks passed.
