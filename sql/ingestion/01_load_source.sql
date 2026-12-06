\set ON_ERROR_STOP on

BEGIN;

CREATE TEMP TABLE ingestion_context
ON COMMIT DROP AS
SELECT
    :'history_start'::date AS history_start,
    :'valuation_date'::date AS valuation_date;

CREATE TEMP TABLE ingestion_expected (
    load_order integer PRIMARY KEY,
    table_name text NOT NULL UNIQUE,
    expected_rows bigint NOT NULL
) ON COMMIT DROP;

INSERT INTO ingestion_expected VALUES
    (1, 'customers', :rows_customers),
    (2, 'products', :rows_products),
    (3, 'regions', :rows_regions),
    (4, 'brokers', :rows_brokers),
    (5, 'policies', :rows_policies),
    (6, 'policy_terms', :rows_policy_terms),
    (7, 'submissions', :rows_submissions),
    (8, 'premium_transactions', :rows_premium_transactions),
    (9, 'claims', :rows_claims),
    (10, 'claim_transactions', :rows_claim_transactions),
    (11, 'expenses', :rows_expenses),
    (12, 'renewal_outcomes', :rows_renewal_outcomes);

-- Refuse to overwrite previously loaded data.
-- Create staging tables with source-compatible column types.

DO $$
DECLARE
    entry record;
    existing_rows bigint;
BEGIN
    FOR entry IN
        SELECT *
        FROM ingestion_expected
        ORDER BY load_order
    LOOP
        IF to_regclass(
            format('staging.%I', entry.table_name)
        ) IS NOT NULL THEN
            RAISE EXCEPTION
                'Staging table already exists: %',
                entry.table_name;
        END IF;

        EXECUTE format(
            'SELECT count(*) FROM insurance.%I',
            entry.table_name
        )
        INTO existing_rows;

        IF existing_rows <> 0 THEN
            RAISE EXCEPTION
                'Target table is not empty: %',
                entry.table_name;
        END IF;

        EXECUTE format(
            'CREATE TABLE staging.%I
             (LIKE insurance.%I)',
            entry.table_name,
            entry.table_name
        );
    END LOOP;

    RAISE NOTICE
        'PASS: Empty targets and 12 staging tables.';
END
$$;

-- Import CSV files from the repository root.

\copy staging.customers FROM 'data/raw/customers.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')
\copy staging.products FROM 'data/raw/products.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')
\copy staging.regions FROM 'data/raw/regions.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')
\copy staging.brokers FROM 'data/raw/brokers.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')
\copy staging.policies FROM 'data/raw/policies.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')
\copy staging.policy_terms FROM 'data/raw/policy_terms.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')
\copy staging.submissions FROM 'data/raw/submissions.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')
\copy staging.premium_transactions FROM 'data/raw/premium_transactions.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')
\copy staging.claims FROM 'data/raw/claims.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')
\copy staging.claim_transactions FROM 'data/raw/claim_transactions.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')
\copy staging.expenses FROM 'data/raw/expenses.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')
\copy staging.renewal_outcomes FROM 'data/raw/renewal_outcomes.csv' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8')

-- Validate staging counts against the generation manifest.
-- Load relational tables in foreign-key dependency order.

DO $$
DECLARE
    entry record;
    staged_rows bigint;
    loaded_rows bigint;
    differences boolean;
BEGIN
    FOR entry IN
        SELECT *
        FROM ingestion_expected
        ORDER BY load_order
    LOOP
        EXECUTE format(
            'SELECT count(*) FROM staging.%I',
            entry.table_name
        )
        INTO staged_rows;

        IF staged_rows <> entry.expected_rows THEN
            RAISE EXCEPTION
                'Staging count mismatch for %: expected %, found %',
                entry.table_name,
                entry.expected_rows,
                staged_rows;
        END IF;

        EXECUTE format(
            'INSERT INTO insurance.%I
             SELECT * FROM staging.%I',
            entry.table_name,
            entry.table_name
        );

        GET DIAGNOSTICS loaded_rows = ROW_COUNT;

        IF loaded_rows <> entry.expected_rows THEN
            RAISE EXCEPTION
                'Load count mismatch for %',
                entry.table_name;
        END IF;

        -- Compare complete records in both directions.

        EXECUTE format(
            'SELECT
                EXISTS (
                    SELECT * FROM staging.%1$I
                    EXCEPT ALL
                    SELECT * FROM insurance.%1$I
                )
                OR EXISTS (
                    SELECT * FROM insurance.%1$I
                    EXCEPT ALL
                    SELECT * FROM staging.%1$I
                )',
            entry.table_name
        )
        INTO differences;

        IF differences THEN
            RAISE EXCEPTION
                'Source-to-target differences in %',
                entry.table_name;
        END IF;

        RAISE NOTICE
            'PASS: % - % records reconciled',
            entry.table_name,
            loaded_rows;
    END LOOP;
END
$$;

-- Validate cross-record business rules before committing.

\ir ../validation/02_source_checks.sql

COMMIT;

ANALYZE;

\echo All source tables loaded and reconciled successfully.
