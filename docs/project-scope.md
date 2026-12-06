# Project Scope

## Business context

Insurance Analytics simulates the work of a data analyst supporting WorkLab Insurance, a fictional Canadian property and casualty insurer.

The project builds upon the insurance domain knowledge demonstrated in Insurance WorkLab but uses a separate, larger synthetic dataset designed for analytical investigations.

Management requires a consistent understanding of portfolio profitability, claims experience, underwriting performance and policy retention.

The analyst is responsible for producing reliable information, investigating performance changes and communicating evidence-based recommendations.

## Objectives

- Evaluate insurance portfolio performance.
- Identify deteriorating and improving business segments.
- Investigate the drivers of claims experience.
- Evaluate underwriting and distribution performance.
- Assess whether portfolio growth and retention support profitability.
- Provide actionable management recommendations.
- Demonstrate reproducible analysis and independent validation.

## Stakeholders

| Stakeholder | Information requirements |
|---|---|
| Senior management | Portfolio performance and strategic priorities |
| Finance | Premium, losses, expenses and underwriting results |
| Underwriting | Risk selection, conversion and segment performance |
| Claims | Frequency, severity, development and large losses |
| Pricing | Loss experience and indicators requiring investigation |
| Distribution | Broker performance and business mix |

## Insurance scope

### Products

- Homeowners insurance.
- Condominium insurance.
- Commercial property insurance.

### Geography

- British Columbia.
- Alberta.
- Saskatchewan.
- Manitoba.
- Ontario.

### Reporting periods

- Primary reporting years: 2023, 2024 and 2025.
- Final valuation date: December 31, 2025.
- Supporting historical records where required for opening balances, policy continuity and renewal eligibility.
- Currency: Canadian dollars.

## Financial reporting boundaries

The project uses a simplified direct insurance reporting model before reinsurance.

It will distinguish:

- Written and earned premium.
- Paid losses and outstanding case reserves.
- Reported incurred losses and ultimate losses.
- Claim indemnity and loss adjustment expenses.
- Underwriting expenses and claims expenses.
- Accident periods and accounting periods.
- Underwriting results and overall insurer profitability.

IBNR, reinsurance, investment income, taxation and capital requirements are outside the initial scope.

Metrics affected by these exclusions must be explicitly qualified.

Expense attribution must be supported by documented allocation rules.

## Dataset

The project uses deterministic synthetic data.

Implemented canonical dataset:

| Entity | Records |
|---|---:|
| Products | 3 |
| Regions | 5 |
| Brokers | 50 |
| Customers | 28,123 |
| Policies | 32,792 |
| Policy terms | 57,346 |
| Underwriting submissions | 100,000 |
| Renewal opportunities | 33,068 |
| Premium transactions | 67,594 |
| Claims | 3,867 |
| Claim transactions | 24,495 |
| Expense records | 2,160 |
| Total source records | 349,503 |
| Derived calendar records | 1,826 |
| Derived monthly earnings records | 582,413 |

The dataset contains coherent policy histories, premium
movements, claims experience and renewal outcomes.

Generation assumptions are illustrative and are not
actuarially calibrated.

See [Synthetic Data Methodology](synthetic-data-methodology.md)
for generation assumptions and controlled scenario effects.

## Technology

- PostgreSQL: relational storage and analytical processing.
- SQL: transformations and business analysis.
- Python: synthetic data generation and independent validation.
- Power Query: reporting data preparation.
- Power BI: semantic modelling and visualization.
- DAX: analytical measures.
- Git and GitHub: version control and publication.

## Analytical workflow

1. Define the business question.
2. Establish data requirements.
3. Acquire or generate source data.
4. Validate source data.
5. Transform and model data.
6. Perform descriptive analysis.
7. Investigate performance drivers.
8. Visualize findings.
9. Interpret results.
10. Formulate recommendations.
11. Independently validate quantitative outputs.

## Deliverables

- Shared relational insurance dataset.
- Reproducible data generation process.
- Data model and data dictionary.
- Authoritative business metric definitions.
- SQL transformations and analytical queries.
- Independent computational validation.
- Integrated Power BI report.
- Four management investigation reports.
- Documented findings, recommendations and limitations.
- Professional GitHub presentation.

## Out of scope

- Production application development.
- External market and competitor intelligence.
- Advanced actuarial pricing and reserving.
- Production underwriting decision systems.
- Extensive predictive modelling.
- Cloud infrastructure and deployment.
- Enterprise data governance platforms.

Necessary supporting capabilities may be implemented where they directly serve analytical requirements.

## Professional integrity

All insurer operations and financial results are simulated.

The project is developed with substantial AI assistance. AI-generated outputs must be critically reviewed and validated.

The project does not constitute actual employment experience, actuarial advice or independent professional certification.

## Acceptance criteria

The project is complete when:

- Business questions have been answered.
- Data and metric definitions are documented.
- Important calculations reconcile independently.
- SQL analyses and Power BI measures agree within documented tolerances.
- Findings are supported by evidence.
- Recommendations acknowledge relevant limitations.
- Deliverables are reproducible and professionally presented.
- Relevant automated validation and regression checks pass.
