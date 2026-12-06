# Synthetic Data Methodology

## Purpose

The synthetic dataset supports reproducible investigations into insurance portfolio performance, claims experience, underwriting acquisition, retention and growth.

It represents a fictional insurer rather than actual Canadian insurance market statistics.

Generation parameters are maintained in config/generation.json.

The parameters are illustrative simulation assumptions and have not been calibrated against insurer experience or actuarial studies.

## Reproducibility

- Use a fixed random seed.
- Generate records in deterministic order.
- Use stable identifiers.
- Preserve source records separately from analytical transformations.
- Record configuration and generator versions.
- Produce a generation manifest containing row counts and file hashes.
- Record the Python version used for generation.
- Do not manually edit generated source records.
- Regenerate data through the documented generation process.

## Generation sequence

1. Reference entities: products, provinces and brokers.
2. Underwriting submissions and acquisition outcomes.
3. Customers, policies and initial policy terms.
4. Renewal opportunities and subsequent policy terms.
5. Premium transactions and coverage adjustments.
6. Claims arising from active insured exposure.
7. Claim payments and reserve movements.
8. Monthly allocated underwriting expenses.
9. Source exports and generation manifest.
10. Independent source validation.

Calendar and monthly earnings records are derived during analytical processing.

## Underwriting submissions

Generate submissions across the historical and reporting periods using configured annual volumes.

Assign products, provinces, brokers and risk segments using weighted distributions.

Allow variation in broker conversion performance.

Generate quote and bind outcomes conditionally rather than independently.

A bound submission must have been quoted.

Generate plausible delays between submission, quotation, binding and inception.

Retain unresolved submissions at the final valuation date.

The initial implementation will exclude bound policies with inception after the final valuation date.

This simplifies historical acquisition and policy reconciliation.

Candidates whose proposed inception falls after valuation are retained as pending submissions, without a recorded bind event. This deliberately simplifies the distinction between bound and incepted business at the reporting cutoff.

Broker submission volumes use a simulated lognormal distribution. Premium variation includes a persistent policy-level pricing factor.

Do not force the number of bound policies to match a predetermined total.

## Customers and policies

Create customers as required by successful new business submissions.

Permit customers to hold multiple policies.

Individual customers are associated with personal insurance products.

Organization customers are associated with commercial property products.

Reuse existing customers only where customer type is compatible.

Each successfully incepted new business contract receives a unique policy identifier.

Subsequent renewal terms retain the original policy identifier.

No real names, addresses or personal identifiers are used.

## Policy terms and historical attributes

Each policy term represents one insured property for an annual coverage period.

Generate insured values, deductibles and premiums using product-specific assumptions and controlled variation.

Risk segment, broker and insured value are maintained at policy-term level.

Renewals may introduce changes to the insured value, risk segment and broker.

Regional relocation is excluded from the initial implementation.

All coverage dates use inclusive inception and exclusive termination.

Annual terms follow the anniversary convention documented in the data model.

No policy terms may overlap.

## Premium generation

Annual premium reflects:

- Product-specific base premium.
- Geographic premium multiplier.
- Risk-segment premium multiplier.
- Annual premium index.
- Insured value variation.
- Controlled random variation.

Premiums are illustrative policy prices rather than actuarially indicated premiums.

Use exact decimal monetary amounts.

Generate issuance transactions for each policy term.

Generate at most one signed endorsement adjustment per policy term, subject to the configured endorsement probability.

Propose endorsement dates within the scheduled term and retain only events occurring during observed active coverage.

Endorsement amounts range from 3% to 15% of remaining issuance premium, with a 35% probability of a negative adjustment.

Use a separate deterministic random stream for premium transactions so premium generation does not alter previously generated policy histories.

Endorsements are effective prospectively and apply to the remaining scheduled term.

Coverage changes and their financial consequences are simplified.

## Cancellation and premium earning

Generate cancellation events only within active policy periods.

Cancellation terminates coverage on the cancellation effective date.

Use daily pro-rata premium earning with deterministic cent rounding.

For an issuance or endorsement transaction, cumulative earned premium at elapsed day d is:

    round_half_up(transaction_amount * d / total_effective_days, 2)

The earning for an interval is the difference between cumulative values at its two boundaries.

This ensures that the full transaction amount is allocated exactly.

Return premium equals the negative remaining unearned amount from all applicable prior premium transactions.

A cancellation credit reverses the original remaining earning schedule rather than creating an unrelated new pro-rata allocation.

This prevents rounding differences from producing residual earned premium after cancellation.

All coverage and premium calculations must reconcile.

## Renewal generation

Create renewal opportunities for terms reaching scheduled expiry without early cancellation.

Model mutually exclusive renewal outcomes:

- Renewed.
- Customer nonrenewal.
- Insurer nonrenewal.
- Pending.

Nonrenewal probabilities may vary by risk segment and renewal premium change.

The configured premium change sensitivity is a simulation parameter, not an estimated behavioural relationship.

Generate a subsequent policy term only when renewal is successful.

Resolved renewal decisions are recorded on the renewal due date.

A 15% pending probability applies to eligible renewals due within the final seven calendar days of the valuation period. This creates an illustrative unresolved cohort.

Customer nonrenewals receive a renewal offer.

Insurer nonrenewals do not receive a renewal offer in the initial model.

Do not create future renewal decisions beyond the valuation cutoff.

## Claim frequency

Generate claims conditional on active insured exposure.

Use product-specific annual occurrence rates adjusted for:

- Earned exposure.
- Geography.
- Risk segment.
- Applicable scenario effects.

Use a Poisson count distribution to permit zero, one or multiple claims per policy term.

Split observed active coverage into calendar-year intervals before generating claim counts. This ensures that annual scenario effects and leap-year exposure denominators apply correctly.

Within each interval, sample accident dates uniformly over active coverage days. Seasonal claim occurrence is not explicitly modelled in the initial implementation.

Use a separate deterministic random stream for claims generation.

Claim accident dates must occur during active coverage.

The number of generated claims is an outcome of the assumptions, not a forced row-count target.

Unreported claims at the valuation date must not enter the observed claims dataset.

## Claim severity

Generate right-skewed gross claim amounts using a lognormal distribution.

Parameterize the distribution using the configured arithmetic mean and dispersion.

Apply annual severity inflation, risk variation and applicable scenario multipliers.

Include occasional large losses.

Apply the simplified policy deductible and insured value limit to determine indemnity.

Some reported claims may have zero indemnity.

Generate loss adjustment expenses separately from indemnity.

Gross severity parameters precede deductibles, limits and large-loss adjustments.

## Claim development

Generate reporting delays and settlement durations using triangular distributions.

Reporting delays range from zero to the configured maximum, with a mode of zero days.

Settlement durations range from one day to the configured maximum, with a mode of 30 days.

LAE is calculated as the greater of CAD 150 and the configured percentage of simulated indemnity. This introduces handling costs for zero-indemnity claims.

Create initial case reserves when claims are reported.

Generate subsequent payments and signed reserve movements.

Claims with settlement durations of at least 30 days have a 45% probability of an intermediate payment. The intermediate payment represents 20% to 60% of the simulated settlement amount.

Initial case reserve estimates vary around simulated settlement amounts using the configured reserve variation. Indemnity reserves are capped at the simplified insured value limit.

At intermediate payment, revise the outstanding case reserve to the remaining simulated settlement amount. At closure, pay any remaining balance and release outstanding reserves.

The simplified development model does not represent actuarially calibrated payment or reserving patterns.

Initial reserves may differ from eventual settlement amounts.

Outstanding reserves must remain non-negative.

Closed claims must have no outstanding case reserves.

Retain open claims at the final valuation date.

Exclude future transactions and future closure dates from observed source data.

Ultimate simulated outcomes may support internal generation but must not leak into historical analytical records.

## Underwriting expenses

Generate monthly underwriting expenses by product and province.

Use:

- Commission accrued as a percentage of earned premium.
- Underwriting costs based on earned exposure.
- Administration costs based on earned exposure.

The resulting expense records represent simplified synthetic accruals.

The source expense generation process calculates earned premium and property-year exposure directly from policy terms and original premium transactions.

Earnings stop at cancellation, scheduled expiry or the valuation boundary. Cancellation credits are not independently prorated.

Aggregate premium and exposure to month, product and province before calculating expenses. Round each expense category to cents after aggregation.

Generate a complete month-product-province-category population, including explicit zero expense records where no relevant business exists.

Commission is earned-premium based rather than a simulation of actual commission cash payments.

Analytical transformations must independently reconcile those inputs.

Do not allocate these expenses to individual brokers or risk segments.

## Controlled business patterns

The configuration introduces three explicit segment-specific effects.

| Scenario | Segment | Period | Effect |
|---|---|---|---|
| S01 | Alberta commercial property | 2024-2025 | Increased claim frequency |
| S02 | Ontario homeowners water damage | 2025 | Increased claim severity |
| S03 | British Columbia condominium | 2024-2025 | Increased customer nonrenewal probability |

Additional variation arises from portfolio growth, premium inflation, severity inflation, broker performance, random losses and changing portfolio composition.

Scenario effects modify underlying generation assumptions rather than directly setting financial outcomes.

Investigations must quantify observed results rather than merely restate generation parameters.

The known synthetic scenarios do not establish that equivalent causal relationships exist in actual insurance markets.

## Source exports

Export source entities as UTF-8 CSV files.

Use stable column ordering and ISO date formatting.

Represent monetary amounts with two decimal places.

Represent missing optional values explicitly as empty CSV fields, interpreted as null during ingestion.

Maintain a manifest containing:

- Generation seed.
- Configuration hash.
- Python version.
- File names.
- Record counts.
- File hashes.
- Reporting and valuation boundaries.

Generated raw datasets are excluded from Git because they can be reproduced.

## Data quality

The canonical dataset must satisfy business and referential integrity rules.

Do not deliberately corrupt the canonical dataset to demonstrate data cleaning.

Create separate controlled test fixtures containing invalid or inconsistent records.

Validation must demonstrate that these records are detected.

Distinguish legitimate business variation from actual data quality errors.

## Limitations

- No actual insurer or customer information is used.
- Parameters are not actuarially calibrated.
- Historical experience begins in 2022.
- Multi-property and coverage-level allocation are excluded.
- Premium and claims accounting are simplified.
- Reinsurance and IBNR are excluded.
- Expense attribution is simplified.
- Claims reopening and recovery transactions are excluded.
- Known scenario mechanisms limit conclusions about real-world causation.

The dataset is designed for analytical practice, not insurance pricing, reserving or commercial decision-making.

## Reproduction

Run from the repository root:

    python -m src.generation.dataset

This generates all 12 source tables and a manifest under data/raw.

To explicitly regenerate an existing dataset:

    python -m src.generation.dataset --replace

The complete dataset is produced from the shared configuration and generator modules. The generator does not depend on previously exported preview files.

The raw source dataset excludes the derived calendar and monthly earnings tables.

The source manifest records configuration and generator hashes, the Python version, reporting boundaries, file hashes and row counts.

Generated source files are excluded from version control.
