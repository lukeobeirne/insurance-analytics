# Analytical Investigation Plan

## Investigation register

| ID | Investigation | Primary stakeholder |
|---|---|---|
| IA-001 | Portfolio Performance and Profitability | Senior management and finance |
| IA-002 | Claims Experience and Loss Drivers | Claims and pricing |
| IA-003 | Underwriting and Distribution Performance | Underwriting and distribution |
| IA-004 | Policy Retention and Portfolio Growth | Underwriting and management |

All investigations use a shared dataset and consistent business definitions.

## IA-001: Portfolio Performance and Profitability

### Business problem

Management needs to understand whether the insurance portfolio is producing satisfactory underwriting results and which segments require attention.

### Business questions

- Is underwriting performance improving or deteriorating?
- Which products and regions contribute most to underwriting results?
- Which segments contribute disproportionately to losses?
- Are premium increases keeping pace with loss experience?
- How do portfolio composition and expenses affect performance?
- Which segments require further investigation?

### Analytical requirements

- Written premium.
- Earned premium.
- Earned exposure.
- Reported incurred losses.
- Loss adjustment expenses.
- Underwriting expenses.
- Reported-basis loss ratio.
- Expense ratio.
- Reported-basis combined ratio.
- Reported-basis underwriting result.
- Year-over-year performance changes.
- Segment contributions and portfolio mix effects.

### Analytical outputs

- Annual and monthly performance summaries.
- Product and regional profitability comparisons.
- Premium and loss trend analysis.
- Underperforming segment identification.
- Financial performance reconciliation.

### Management decisions supported

- Prioritization of underwriting reviews.
- Identification of areas requiring pricing investigation.
- Allocation of analytical and management attention.

## IA-002: Claims Experience and Loss Drivers

### Business problem

Claims and pricing stakeholders need to understand the underlying drivers of changing loss experience.

### Business questions

- Are changing losses driven by frequency, severity or exposure?
- Which products and regions exhibit deteriorating claims experience?
- How materially do large losses affect results?
- Are reporting and settlement patterns changing?
- How does claims maturity affect period comparisons?

### Analytical requirements

- Claim counts.
- Earned exposure.
- Claim frequency.
- Claim severity.
- Pure premium.
- Paid indemnity losses.
- Outstanding indemnity case reserves.
- Reported incurred indemnity losses.
- Large-loss contribution.
- Frequency and severity decomposition.
- Observed claims development.
- Reporting and settlement durations.

### Analytical outputs

- Claims experience by product, region and accident period.
- Frequency and severity comparisons.
- Large-loss sensitivity analysis.
- Observed reported and paid development summaries.
- Investigation of reporting and settlement patterns.

### Management decisions supported

- Claims investigation priorities.
- Identification of potential pricing inadequacy.
- Identification of emerging loss patterns.

Claims experience comparisons must use compatible exposure populations and acknowledge differences in claims maturity.

Observed development is not an actuarial reserve adequacy assessment.

## IA-003: Underwriting and Distribution Performance

### Business problem

Underwriting management needs to evaluate business acquisition, conversion and portfolio composition across products, regions and brokers.

### Business questions

- Which segments produce the most submissions and bound business?
- Where does underwriting conversion deteriorate?
- How does conversion vary across brokers and products?
- Is new business composition changing?
- Are high-volume segments associated with adverse loss experience?
- Which areas require underwriting or distribution review?

### Analytical requirements

- Submission counts.
- Quote counts.
- Bound submission counts.
- Submission-to-quote conversion.
- Quote-to-bind conversion.
- Submission-to-bind conversion.
- New business premium.
- New business policy counts.
- Broker-level business composition.
- Risk and geographic segmentation.
- Subsequent claims experience where comparable.

### Analytical outputs

- Underwriting conversion funnel.
- Broker performance comparisons.
- New business composition trends.
- Risk segment analysis.
- Acquisition performance and subsequent loss experience comparisons.

### Management decisions supported

- Broker relationship reviews.
- Investigation of conversion barriers.
- Review of underwriting appetite and business mix.

Conversion rates must use defined submission cohorts and distinguish unresolved submissions from completed outcomes.

Broker comparisons must account for portfolio composition, exposure and sample size.

## IA-004: Policy Retention and Portfolio Growth

### Business problem

Management needs to determine whether the insurer is retaining business and growing in financially sustainable segments.

### Business questions

- Is policy retention improving or deteriorating?
- Which products, regions and brokers have low retention?
- How much growth comes from new versus retained business?
- Are premium and exposure growth moving together?
- Are retained segments producing satisfactory loss experience?
- Are changes in portfolio composition beneficial or adverse?

### Analytical requirements

- Eligible renewal opportunities.
- Renewed policy terms.
- Retention rates.
- Cancellation counts and rates.
- New business policy counts.
- In-force policy counts.
- Policy growth.
- Premium growth.
- Exposure growth.
- Renewal premium changes.
- Retained portfolio loss experience.

### Analytical outputs

- Renewal and retention analysis.
- Cancellation analysis.
- New and renewal business comparisons.
- Portfolio growth decomposition.
- Segment-level retention and loss experience comparisons.

### Management decisions supported

- Retention strategy reviews.
- Identification of segments requiring investigation.
- Evaluation of portfolio growth quality.

Renewal and cancellation populations must be defined separately.

Prior loss experience and subsequent outcomes must not be combined in ways that introduce future information into historical decisions.

## Integrated Power BI report

The integrated report contains five pages:

1. Executive Overview.
2. Portfolio Profitability.
3. Claims Experience.
4. Underwriting Performance.
5. Retention and Portfolio Growth.

All pages use consistent metric definitions and documented
filter behavior. See the [Power BI model documentation](power-bi-model.md)
for the implemented reporting architecture and filter conventions.

## Investigation completion requirements

Each investigation must include:

- Business problem and stakeholder.
- Defined analytical population.
- Metric definitions and reporting basis.
- Reproducible SQL analysis.
- Validated quantitative results.
- Appropriate visualizations.
- Business interpretation.
- Evidence-supported recommendations.
- Limitations and additional information requirements.

## Interpretation standards

- Distinguish observations, hypotheses and recommendations.
- Do not infer causation from association alone.
- Investigate relevant changes in exposure and business mix.
- Compare compatible reporting periods and populations.
- Consider credibility and sample size.
- Quantify business impact where supported.
- Identify material limitations and uncertainty.
- Avoid unsupported precision.
