# Insurance Analytics

An end-to-end insurance analytics project simulating
management decision support for WorkLab Insurance,
a fictional Canadian property and casualty insurer.

The project investigates portfolio profitability,
claims experience, underwriting performance, policy
retention and portfolio growth using a shared relational
dataset and independently validated analytical measures.

## Report preview

[View the complete five-page report (PDF)](docs/insurance-analytics.pdf)

![Executive Overview](docs/images/01-executive-overview.png)

Explore the remaining report pages:

- [Portfolio Profitability](docs/images/02-portfolio-profitability.png)
- [Claims Experience](docs/images/03-claims-experience.png)
- [Underwriting Performance](docs/images/04-underwriting-performance.png)
- [Retention and Portfolio Growth](docs/images/05-retention-and-growth.png)

## Business context

The portfolio covers homeowners, condominium and
commercial property insurance across five Canadian
provinces.

- Reporting years: 2023-2025.
- Supporting historical data: 2022.
- Final valuation: December 31, 2025.
- Currency: CAD.
- Financial basis: gross direct insurance before reinsurance.

## Key findings

| Indicator | 2025 result |
|---|---:|
| Written premium | $60.85 million |
| Earned premium | $52.63 million |
| Reported-basis combined ratio | 101.77% |
| Reported-basis underwriting result | -$933,625.96 |
| Resolved renewal retention | 74.02% |
| Year-end in-force policies | 22,057 |
| In-force portfolio growth | 28.31% |

Portfolio growth was accompanied by deteriorating
reported-basis underwriting profitability in 2025.

Commercial property in Alberta and Ontario warrants
particular management attention. Comparable claims
cohorts reveal adverse changes that are less apparent
in common-valuation accident-year comparisons.

These results support investigation priorities rather
than definitive pricing or actuarial conclusions.

## Analytical investigations

| Investigation | Management report |
|---|---|
| Portfolio profitability | [IA-001](investigations/IA-001-portfolio-profitability/management-report.md) |
| Claims experience | [IA-002](investigations/IA-002-claims-experience/management-report.md) |
| Underwriting performance | [IA-003](investigations/IA-003-underwriting-performance/management-report.md) |
| Retention and portfolio growth | [IA-004](investigations/IA-004-retention-and-growth/management-report.md) |

Each investigation defines a business problem,
constructs reproducible analytical populations,
validates quantitative results and provides
management recommendations with limitations.

## Power BI report

The integrated report contains five pages:

1. Executive Overview.
2. Portfolio Profitability.
3. Claims Experience.
4. Underwriting Performance.
5. Retention and Portfolio Growth.

The Executive Overview is a fixed management briefing.
Investigation pages support compatible page-level filters.

The report is maintained as a version-controlled
Power BI Project (PBIP), with PBIR report definitions
and TMDL semantic-model definitions.

[Power BI project](power-bi/insurance-analytics.pbip)

## Architecture

```mermaid
flowchart TD
    A[Deterministic Python generation] --> B[Canonical CSV source data]
    B --> C[PostgreSQL staging]
    C --> D[Validated relational insurance schema]
    D --> E[SQL analytical transformations]
    E --> F[Reporting views]
    F --> G[Power BI semantic model]
    G --> H[Management report pages]
    B --> I[Independent Python reference calculations]
    I --> J[SQL reconciliation controls]
    E --> J
```

## Technology

- Python: synthetic data generation and independent validation.
- PostgreSQL and SQL: relational storage and analytical processing.
- Power Query: reporting imports and data types.
- DAX: aggregation, ratios and period comparisons.
- Power BI: dimensional modelling and management reporting.
- Git: version control.

## Validation

The reporting implementation contains:

- 31 PostgreSQL analytical views, including 16 Power BI source views.
- 16 semantic-model tables.
- 47 relationships.
- 154 DAX measures.
- Five report pages with 59 visuals.
- 48 saved DAX reconciliation controls.

Validation includes independent Python and SQL
reconciliation, source integrity checks, financial
balance checks, cohort observation boundaries,
weighted ratios, segment aggregation and representative
report filter contexts.

## Reproduction

The repository contains the generator, relational schema,
analytical SQL, independent validation implementations,
management reports and Power BI project definitions.

Generated datasets and temporary validation exports
are excluded from version control.

Follow the [reproduction guide](docs/reproduction.md)
to regenerate the dataset, execute the complete SQL pipeline
and refresh the Power BI report.

The Python and PostgreSQL workflow has been independently
reproduced from a clean Git snapshot.

## Limitations and professional integrity

All insurance operations, customers and financial
results are synthetic.

The project excludes IBNR, reinsurance, investment
income, taxation and capital requirements. Reported
profitability and claims measures must not be interpreted
as ultimate profitability or actuarial estimates.

This is a simulated analytical project, not actual
insurance employment experience.

The project was developed with substantial AI assistance,
with local execution, quantitative reconciliation and
report validation throughout development.

## Project documentation

- [Project scope](docs/project-scope.md)
- [Analytical investigation plan](docs/investigation-plan.md)
- [Insurance data model](docs/data-model.md)
- [Business definitions](docs/business-definitions.md)
- [Database data dictionary](docs/data-dictionary.csv)
- [Synthetic data methodology](docs/synthetic-data-methodology.md)
- [Source data ingestion](docs/ingestion.md)
- [Analytical transformations](docs/analytical-transformations.md)
- [Portfolio profitability analytical layer](docs/portfolio-profitability.md)
- [Claims experience analytical layer](docs/claims-experience.md)
- [Underwriting and distribution analytical layer](docs/underwriting-performance.md)
- [Retention and portfolio growth analytical layer](docs/retention-and-growth.md)
- [Power BI semantic model](docs/power-bi-model.md)
