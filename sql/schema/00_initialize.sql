\set ON_ERROR_STOP on

CREATE DATABASE insurance_analytics;

\connect insurance_analytics

BEGIN;

\ir 01_schema.sql
\ir ../validation/01_schema_checks.sql

COMMIT;

\copy (SELECT table_schema, table_name, ordinal_position, column_name, data_type, is_nullable, character_maximum_length, numeric_precision, numeric_scale, column_default FROM information_schema.columns WHERE table_schema IN ('insurance', 'analytics') ORDER BY table_schema, table_name, ordinal_position) TO 'docs/data-dictionary.csv' WITH (FORMAT CSV, HEADER TRUE)

\echo Database initialization completed.
