# Reproduction Guide

## Requirements

- Windows with PowerShell.
- Python 3.13.13, the version used for canonical generation.
- PostgreSQL 18 with the psql command-line client.
- Power BI Desktop with PBIP, PBIR and TMDL support.
- Git.

Python generation and validation require only the standard library.
No external Python packages are required.

The commands below must be executed from the repository root
in a fresh clone.

## 1. Generate and validate source data

```powershell
python -m src.generation.dataset
python -m src.generation.lifecycle
python -m src.generation.premiums
python -m src.generation.claims
python -m unittest discover -s tests -v
```

Stop if any command fails.

The first command generates the canonical dataset.
The following three generation commands create independent
development previews required by the regression suite.

The canonical source files and manifest are written under
`data/raw`. Preview files are written under `private`.

The canonical configuration uses seed 42 and produces 349,503
records across 12 source tables.

The regression suite validates source integrity, manifests,
deterministic generation, insurance business rules and
independent financial calculations.

## 2. Generate independent analytical references

```powershell
$ErrorActionPreference = "Stop"

$directories = @(
    "private/earnings-validation"
    "private/profitability-validation"
    "private/claims-experience-validation"
    "private/underwriting-validation"
    "private/retention-validation"
    "private/ia-001"
    "private/ia-002"
    "private/ia-003"
    "private/ia-004"
)

foreach ($directory in $directories) {
    New-Item -ItemType Directory -Force $directory | Out-Null
}

$modules = @(
    "monthly_earnings_reference"
    "portfolio_reference"
    "claims_experience_reference"
    "underwriting_reference"
    "retention_reference"
    "claims_maturity_reference"
    "underwriting_cohort_reference"
)

foreach ($module in $modules) {
    python -m "src.validation.$module"

    if ($LASTEXITCODE -ne 0) {
        throw "Reference generation failed: $module"
    }
}
```

The independent references read canonical source CSV files.
Subsequent analytical references may depend on previously
generated reference files.

The module order must be preserved.

## 3. Build the PostgreSQL analytical database

Start PostgreSQL before executing the following commands.

The standard Power BI connection uses the
`insurance_analytics` database.

The database must not already exist. Initialization deliberately
fails rather than overwriting an existing database.

Adjust the PostgreSQL client path, server, port and database
user for your installation. The database user must have
permission to create the database and its objects.

Enter credentials locally when prompted. Do not store
passwords in the repository.

```powershell
& {
    $ErrorActionPreference = "Stop"

    $psql = "psql"
    $server = "localhost"
    $port = 5432
    $user = "postgres"

    $manifest = Get-Content "data/raw/manifest.json" `
        -Raw -Encoding UTF8 | ConvertFrom-Json

    $variables = @(
        "-v", "ON_ERROR_STOP=1"
        "-v", "history_start=$($manifest.history_start)"
        "-v", "valuation_date=$($manifest.valuation_date)"
    )

    foreach ($entry in $manifest.files.PSObject.Properties) {
        $table = [IO.Path]::GetFileNameWithoutExtension(
            $entry.Name
        )

        $variables += @(
            "-v", "rows_${table}=$($entry.Value.rows)"
        )
    }

    function Invoke-Sql {
        param(
            [string]$Database,
            [string]$File
        )

        & $psql -X `
            -h $server `
            -p $port `
            -U $user `
            -d $Database `
            @variables `
            -f $File

        if ($LASTEXITCODE -ne 0) {
            throw "SQL execution failed: $File"
        }
    }

    Invoke-Sql postgres "sql/schema/00_initialize.sql"

    $scripts = @(
        "sql/ingestion/01_load_source.sql"
        "sql/transformations/01_monthly_earnings.sql"
        "sql/views/02_portfolio_profitability.sql"
        "sql/views/03_claims_experience.sql"
        "sql/views/04_underwriting_performance.sql"
        "sql/views/05_retention_and_growth.sql"
        "sql/views/06_power_bi_sources.sql"
        "sql/views/07_power_bi_cohort_sources.sql"
        "sql/investigations/01_portfolio_profitability.sql"
        "sql/investigations/02_claims_experience.sql"
        "sql/investigations/03_underwriting_performance.sql"
        "sql/investigations/04_retention_and_growth.sql"
    )

    foreach ($file in $scripts) {
        Invoke-Sql insurance_analytics $file
    }
}
```

If psql is not available on PATH, replace its command name
with the installed executable's full path.

For example:

    C:/Program Files/PostgreSQL/18/bin/psql.exe

Validation scripts are invoked automatically by their
parent SQL scripts. Do not execute them independently,
because several require transaction-scoped temporary tables.

The monthly earnings transformation also creates the
premium balances view.

The completed database contains 31 analytical views,
including 16 dedicated Power BI source views.

The four investigations export 23 analytical CSV files
under their corresponding private directories.

## 4. Refresh the Power BI project

Open:

[insurance-analytics.pbip](../power-bi/insurance-analytics.pbip)

Configure PostgreSQL data-source credentials in Power BI Desktop.

If the database server differs from the model's configured
server, update the data-source connection before refreshing.

Refresh the complete semantic model.

The model contains six dimensions, ten facts, 47
relationships and 154 DAX measures.

Navigate to DAX Query View and execute both saved
reconciliation queries:

- Query 1: 40 controls.
- Query 2: eight supplementary controls.

Every control should return PASS.

Open the five report pages and verify the default filter
contexts documented in [Power BI model](power-bi-model.md).

Generated Power BI caches and local credentials are not
required in version control.

## 5. Expected analytical results

The following controls use the canonical dataset and
December 31, 2025 valuation.

### Full source history: 2022-2025

| Control | Expected |
|---|---:|
| Source records | 349,503 |
| Monthly earnings records | 582,413 |
| Active coverage days | 16,383,400 |
| Written premium | CAD 145,264,839.38 |
| Earned premium | CAD 114,088,163.96 |
| Closing unearned premium | CAD 31,176,675.42 |
| Reported claims | 3,867 |
| Reported incurred indemnity and LAE | CAD 77,247,842.14 |

### 2025 reporting period

| Control | Expected |
|---|---:|
| Written premium | CAD 60,853,444.36 |
| Earned premium | CAD 52,628,577.87 |
| Underwriting result | CAD -933,625.96 |
| Reported-basis combined ratio | 101.77% |
| Accident-year reported claims | 1,593 |
| Comparable claims | 850 |
| Comparable submissions | 23,195 |
| Comparable bound submissions | 7,733 |
| Comparable new business terms | 2,530 |
| Eligible renewals | 16,711 |
| Renewed policies | 12,334 |
| Resolved renewal retention | 74.02% |
| Annual cancellation rate | 2.58% |
| Opening in-force policies | 17,190 |
| Closing in-force policies | 22,057 |

Ratios are rounded for presentation.

## Clean-room verification

The canonical generation, regression tests, independent
references and complete PostgreSQL pipeline were reproduced
from a clean Git snapshot in an isolated workspace.

The reproduction generated all 12 source CSV files with
identical SHA-256 hashes to the original dataset.

All nine SQL validation scripts and four investigations
completed successfully, producing all 23 investigation
exports.

For isolation, only the database name in the temporary
initialization script was changed. The tracked analytical
implementations were unchanged.

Power BI was validated separately against the original
database containing the same canonical dataset.

The clean-room procedure did not require copying previously
generated datasets, development previews, reference exports
or database backups.

## Rebuilding an existing installation

Use a fresh workspace and a new database for isolated
reproduction tests.

Do not run the initialization or ingestion scripts against
an existing populated database.

A destructive database reset is deliberately not included
in this guide.

Generated source data, reference calculations and
investigation exports remain excluded from Git.
