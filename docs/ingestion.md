# Source Data Ingestion

## Purpose

Load the reproducible synthetic source dataset into PostgreSQL while preserving source records and enforcing relational and business integrity.

## Architecture

- data/raw: generated CSV source files and manifest.
- staging: typed source-compatible staging tables.
- insurance: constrained relational source tables.
- analytics: derived reporting tables and views.

## Pre-ingestion validation

Before loading:

- Verify configuration and generator hashes.
- Verify source file hashes.
- Verify CSV headers and column counts.
- Reconcile source row counts to the generation manifest.
- Run the Python regression suite.

## Ingestion process

The SQL ingestion script:

1. Verifies that the target source tables are empty.
2. Creates typed staging tables.
3. Imports CSV records using PostgreSQL COPY.
4. Reconciles staging counts to the generation manifest.
5. Loads relational tables in dependency order.
6. Enforces database constraints.
7. Compares staging and relational records in both directions.
8. Validates cross-record insurance business rules.
9. Displays financial control totals.
10. Commits the complete validated load.

The load occurs inside a database transaction.

Any failed ingestion or validation rule before commit causes the load to roll back.

## Business controls

- Historical valuation boundaries.
- Policy term continuity.
- Customer and product compatibility.
- Submission-to-policy reconciliation.
- Premium issuance reconciliation.
- Premium effective periods.
- Cancellation return premium.
- Claims coverage eligibility.
- Claims financial chronology.
- Historical reserve balances.
- Closed claim reserves.
- Simplified indemnity limits.
- Renewal eligibility.
- Renewal-to-policy reconciliation.

## Source preservation

Staging tables remain available after successful ingestion.

Staging uses the same column types as the relational schema but does not copy primary keys, foreign keys, uniqueness constraints or CHECK constraints.

The original CSV files remain the byte-level source of truth.

Typed staging is appropriate for the clean canonical synthetic dataset. Malformed-record ingestion and exception handling will be demonstrated separately through controlled test fixtures.

## Operational boundaries

The ingestion script deliberately refuses to overwrite an existing successful load.

A controlled reload procedure will be implemented separately.

Database credentials must not be stored in version control.

This initial implementation uses the existing local PostgreSQL administrator account.

Calendar and monthly earnings are populated separately during analytical transformation.

## Implementation

- sql/ingestion/01_load_source.sql
- sql/validation/02_source_checks.sql

Run the ingestion script from the repository root using psql.

Provide history_start, valuation_date and the 12 rows_<table_name> variables from the verified generation manifest.

The validation script is executed within the ingestion transaction and uses its temporary control tables.
