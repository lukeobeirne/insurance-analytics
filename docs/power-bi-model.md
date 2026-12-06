# Power BI Semantic Model

## Purpose

Deliver an integrated management report supporting the four insurance analytics investigations.

The PostgreSQL reporting interface exposes validated analytical populations through dedicated analytics.pbi_* views.

Use Power BI Import mode. SQL remains responsible for source transformations and financial reconstruction.

Power Query should primarily handle table import, naming and data types.

DAX should handle filter-context aggregation, ratios, period comparisons and presentation measures.

## Dimensions

| Power BI table | PostgreSQL view | Primary key |
|---|---|---|
| Dim Year | pbi_dim_year | year |
| Dim Month | pbi_dim_month | month_start |
| Dim Product | pbi_dim_product | product_id |
| Dim Region | pbi_dim_region | region_id |
| Dim Broker | pbi_dim_broker | broker_id |
| Dim Risk | pbi_dim_risk | risk_segment |

The model retains 2022 for opening balances and prior-year calculations.

Management reporting focuses on 2023-2025.

The month dimension is a monthly reporting calendar, not a contiguous daily date table.

Do not mark it as a standard daily date table or assume daily time-intelligence functions are appropriate.

## Base reporting facts

| Power BI table | PostgreSQL view | Grain |
|---|---|---|
| Fact Profitability | pbi_fact_profitability | Month, product, province |
| Fact Claims | pbi_fact_claims | Individual reported claim |
| Fact Underwriting Exposure | pbi_fact_underwriting_exposure | Month, product, province, broker, risk, business type |
| Fact Submissions | pbi_fact_submissions | Individual submission |
| Fact Renewals | pbi_fact_renewals | Individual renewal opportunity |
| Fact Policy Movements | pbi_fact_policy_movements | Month, product, province, broker, risk |
| Fact Annual Activity | pbi_fact_annual_activity | Year, product, province, broker, risk |

All source views belong to the analytics schema.

## Relationships

Create active one-to-many relationships with single-direction filtering from dimensions toward facts.

| One-side dimension | Many-side table | Many-side key |
|---|---|---|
| Dim Year | Dim Month | year |
| Dim Year | Fact Annual Activity | year |
| Dim Month | Fact Profitability | month_start |
| Dim Month | Fact Claims | accident_month |
| Dim Month | Fact Underwriting Exposure | month_start |
| Dim Month | Fact Submissions | submission_month |
| Dim Month | Fact Renewals | renewal_month |
| Dim Month | Fact Policy Movements | month_start |

Connect Dim Product and Dim Region to all seven base reporting facts using their matching keys.

Connect Dim Broker and Dim Risk to every base reporting fact except Fact Profitability. Comparable-cohort relationships are specified separately below.

Do not create direct fact-to-fact relationships.

Do not use bidirectional filtering or many-to-many relationships.

Do not create additional direct year relationships to monthly facts because the year dimension already filters those facts through Dim Month.

## Financial reporting

Use Fact Profitability for accounting-period:

- Written premium.
- Earned premium.
- Incurred indemnity and LAE.
- Underwriting expenses.
- Loss ratio.
- Expense ratio.
- Combined ratio.
- Underwriting result.

Calculate ratios from aggregated amounts rather than averaging source ratios.

Underwriting expenses are unavailable below product-province grain.

Broker and risk filters must not be presented as filtering complete financial profitability.

## Claims reporting

Use Fact Underwriting Exposure for matched accident-period exposure, earned premium and reported claim measures.

Use Fact Claims for claim-level details, causes of loss, case reserves, large-loss concentration and processing durations.

These facts describe overlapping claims populations. Do not add their claim counts or incurred amounts together.

Cause-of-loss filters affect claim-level analysis only.

Do not calculate frequency or loss ratio using a cause-filtered numerator and an incorrectly filtered exposure denominator.

Common-valuation claims have unequal development maturity.

Comparable development-age investigation results require separate explicitly labelled reporting populations.

## Underwriting and distribution

Use Fact Submissions for acquisition funnel metrics and bound initial premium.

Use Fact Underwriting Exposure for reported experience by historical broker, risk and business type.

Submission-cohort performance and accident-period experience are different populations.

Do not present their aggregate comparison as a linked acquisition-cohort outcome.

The comparable new business investigation uses a separate first-quarter inception population.

## Retention and growth

Use Fact Renewals for policy retention, customer and insurer nonrenewal, renewal offers and premium changes.

Use the matched prior premium fields when calculating premium-weighted renewal changes.

Use Fact Policy Movements for monthly movement counts and period-end in-force snapshots.

Opening and closing in-force balances must not be summed across months.

Period-end in-force must use the final selected calendar month, not the last month with nonzero activity for an individual segment.

Use Fact Annual Activity for annual cancellation rates.

The annual activity fact responds to year filters but not month filters.

Do not display its cancellation rate as a monthly measure.

Multi-year annual activity totals count term-year observations rather than unique policy terms over the full selected interval.

## Formatting and model conventions

Use descriptive table and measure names.

Hide technical identifiers from report consumers where practical.

Use numeric data types for identifiers and counts.

Use date data types for month keys and business dates.

Use fixed decimal numbers for monetary values.

Use decimal numbers for fractional property-year exposure.

Sort month names by month_number.

Sort year_month by year_month_sort.

Sort risk_label by risk_sort.

Sort offer_change_band by offer_change_band_sort.

Disable automatic date/time tables.

Do not sum identifiers, ratios, insured values or initial premiums across incompatible reporting populations.

## Implemented report pages

The report contains 59 visuals across five pages,
using a consistent 1600 x 900 canvas and visual identity.

| Page | Default years | Available page filters |
|---|---|---|
| Executive Overview | 2023-2025; headline KPIs and segment matrix fixed to 2025 | Fixed briefing |
| Portfolio Profitability | 2025 | Year, product, province |
| Claims Experience | 2023-2025 | Year, product, province |
| Underwriting Performance | 2023-2025 | Year, product, province, broker, risk |
| Retention and Portfolio Growth | 2025 | Year, product, province |

Investigation pages use independent page-level filters.
Cross-visual filtering and highlighting are disabled
to preserve consistent analytical context.

The Executive Overview combines historical trends with
fixed 2025 headline metrics and management commentary.

Claims comparisons distinguish common-valuation accident
experience from fixed-development-age comparisons.

The underwriting page distinguishes acquisition cohorts
from subsequent new-business coverage cohorts.

The retention page preserves calendar-boundary in-force
snapshots and contiguous-period movement calculations.

## Validation

The Power BI interface inherits the independently reconciled SQL analytical layers.

The reporting validation script checks dimension keys, fact populations, relationship coverage and financial control totals.

The implemented semantic model contains six dimensions,
ten facts, 47 relationships and 154 measures.

The integrated structural audit verified:

- Five report pages and 59 visuals.
- 183 direct model field references.
- 416 disabled visual interactions.
- No overlapping or out-of-bounds visual containers.

The saved DAX reconciliation queries contain 48 controls
covering financial results, claims, acquisition, renewal,
portfolio movements, historical comparisons and filter
compatibility.

All 48 controls passed during development and integrated
validation. The supplementary eight controls also passed
after the final refresh.

These tests validate selected reporting contexts rather
than every possible combination of measures and filters.

## Implementation

- [Reporting source views](../sql/views/06_power_bi_sources.sql)
- [Reporting source validation](../sql/validation/08_power_bi_checks.sql)
- [Business definitions](business-definitions.md)
- [Power BI project](../power-bi/insurance-analytics.pbip)
- [Report theme](../power-bi/insurance-analytics-theme.json)
- [Primary DAX reconciliation](../power-bi/insurance-analytics.SemanticModel/DAXQueries/Query%201.dax)
- [Supplementary DAX reconciliation](../power-bi/insurance-analytics.SemanticModel/DAXQueries/Query%202.dax)

The database interface contains synthetic insurance records only.

## Comparable-cohort reporting sources

The additional reporting sources preserve the fixed observation
windows used in IA-002 and IA-003.

| Source view | Grain | Observation basis |
|---|---|---|
| pbi_fact_comparable_claims | Year, product, province | H1 accidents at age 180 days |
| pbi_fact_comparable_acquisition | Submission | January-September submissions at age 90 days |
| pbi_fact_comparable_new_business | Policy term | Q1 inception, first 180 coverage days, claims at age 90 days |

Connect all three facts directly to Dim Year, Dim Product and
Dim Region. Acquisition and new business additionally support
Dim Broker and Dim Risk.

Comparable claims do not support broker or risk filtering.

Do not connect these facts to Dim Month or aggregate their
amounts with the overlapping full-period populations.

Shared SQL cohort views provide the single source of truth for
both the investigations and the reporting interface.

Execute the comparable reporting source script after
06_power_bi_sources.sql and before the IA-002 and IA-003
investigation scripts. Independent reference CSVs must be
available for validation.

- [Comparable reporting sources](../sql/views/07_power_bi_cohort_sources.sql)
- [Comparable source validation](../sql/validation/09_power_bi_cohort_checks.sql)

## DAX measure conventions

Model-native TMDL measures are authoritative. Measures are
organized into business-oriented display folders within their
corresponding facts. Monetary inputs use fixed-decimal
Currency.Type and semantic-model decimal storage; exposure
retains double precision. Monetary results are in CAD.

Ratios use aggregate numerators and matched denominators.
Zero denominators return BLANK. Frequencies explicitly labelled
per 100 are multiplied by 100. Percentage-point changes are
numeric differences multiplied by 100, not relative percentages.

Previous-year measures shift the complete selected month set
back twelve months and preserve non-time dimension filters.
An incomplete historical comparison returns BLANK.

Accounting profitability is unavailable under broker or risk
filters. Comparable claims additionally exclude month filtering.
Other fixed-window cohort measures and annual cancellation
measures also exclude month filtering.

Accident-period exposure measures and individual claim-detail
measures are separate analytical populations. Do not sum their
overlapping claim counts or financial amounts. Cause-of-loss
filters cannot be applied to matched exposure ratios.

Opening and closing in-force measures use the first and last
selected calendar months, with zero for absent segment rows.
Policy movement measures require contiguous calendar months.
Annual active-term totals across years represent term-years.

Report interactions must be restricted to compatible dimensions
and facts. Measure guards are supplementary controls, not a
replacement for report-level filter design.
