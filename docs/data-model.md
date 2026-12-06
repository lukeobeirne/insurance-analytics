# Insurance Data Model

## Architecture

The model represents the insurance lifecycle from underwriting submission through policy issuance, premium recognition, claims experience and renewal.

Source records remain separate from derived analytical records.

PostgreSQL will contain three logical schemas:

- staging: imported source records.
- insurance: validated relational insurance tables.
- analytics: derived analytical tables and views.

Power BI will consume analytical views through a dimensional semantic model.

## Entity register

| Entity | Grain | Primary key | Principal foreign keys |
|---|---|---|---|
| customers | One synthetic customer | customer_id | None |
| products | One insurance product | product_id | None |
| regions | One province | region_id | None |
| brokers | One broker | broker_id | None |
| policies | One continuing policy contract | policy_id | customer_id, product_id |
| policy_terms | One insurance policy period | policy_term_id | policy_id, broker_id, region_id |
| submissions | One new business underwriting submission | submission_id | product_id, region_id, broker_id, bound_policy_term_id |
| premium_transactions | One written premium movement | premium_transaction_id | policy_term_id |
| claims | One reported insurance claim | claim_id | policy_term_id |
| claim_transactions | One financial claim movement | claim_transaction_id | claim_id |
| expenses | One monthly expense category by product and province | expense_id | product_id, region_id |
| renewal_outcomes | One renewal opportunity | renewal_id | prior_policy_term_id, renewed_policy_term_id |
| calendar | One calendar date | calendar_date | None |
| monthly_earnings | One policy term per earning month | policy_term_id, month_start | policy_term_id, calendar_date |

Monthly earnings and calendar records are derived rather than independently generated source transactions.

## Entity relationships

- One customer may hold multiple policies.
- Each policy belongs to one product.
- One policy may have multiple consecutive policy terms.
- Each policy term has one broker and one insured province.
- One policy term may have multiple premium transactions.
- One policy term may have multiple claims.
- One claim may have multiple financial transactions.
- One bound new business submission creates one initial policy term.
- One expiring policy term may produce one renewal opportunity.
- One successful renewal creates one subsequent policy term.

## Relationship diagram

~~~mermaid
erDiagram
    CUSTOMERS ||--o{ POLICIES : holds
    PRODUCTS ||--o{ POLICIES : classifies
    POLICIES ||--|{ POLICY_TERMS : contains
    BROKERS ||--o{ POLICY_TERMS : distributes
    REGIONS ||--o{ POLICY_TERMS : locates
    PRODUCTS ||--o{ SUBMISSIONS : classifies
    BROKERS ||--o{ SUBMISSIONS : submits
    REGIONS ||--o{ SUBMISSIONS : locates
    POLICY_TERMS o|--o| SUBMISSIONS : originates
    POLICY_TERMS ||--o{ PREMIUM_TRANSACTIONS : generates
    POLICY_TERMS ||--o{ MONTHLY_EARNINGS : earns
    POLICY_TERMS ||--o{ CLAIMS : covers
    CLAIMS ||--o{ CLAIM_TRANSACTIONS : records
    POLICY_TERMS ||--o| RENEWAL_OUTCOMES : expires
    POLICY_TERMS o|--o| RENEWAL_OUTCOMES : renews
    PRODUCTS ||--o{ EXPENSES : attributes
    REGIONS ||--o{ EXPENSES : attributes
~~~

Calendar relationships are omitted from the diagram for readability.

## Customer and policy entities

### customers

Required attributes:

- customer_id
- customer_type: individual or organization

Use synthetic identifiers without names, addresses or personal contact information.

### products

Required attributes:

- product_id
- product_code
- product_name
- insurance_line

Product codes:

- HOME: homeowners insurance.
- CONDO: condominium insurance.
- COMM_PROP: commercial property insurance.

### regions

Required attributes:

- region_id
- province_code
- province_name

Permitted province codes: BC, AB, SK, MB and ON.

### brokers

Required attributes:

- broker_id
- broker_code
- broker_name

Broker names must be fictional.

### policies

Required attributes:

- policy_id
- customer_id
- product_id

The policy identifies a continuing insurance contract rather than an individual coverage period.

A policy cannot change product or customer within this simplified model.

### policy_terms

Required attributes:

- policy_term_id
- policy_id
- term_number
- broker_id
- region_id
- inception_date
- scheduled_expiry_date
- cancellation_date
- cancellation_reason
- business_type
- risk_segment
- insured_value
- deductible
- initial_term_premium

Cancellation attributes are nullable for non-cancelled terms.

Business type distinguishes new and renewal business.

Policy terms use inclusive inception dates and exclusive expiry dates.

Effective termination is the earlier of scheduled expiry and cancellation, where applicable.

Terms are normally annual, ending on the following anniversary. February 29 inception uses February 28 in the following non-leap year.

Policy terms belonging to the same policy must not overlap.

Renewed terms must start on the preceding term's scheduled expiry date.

Risk characteristics, deductible, broker and insured province are historical term-level attributes.

Each policy term represents one insured property. Multi-location policies and coverage-level financial allocation are excluded.

## Underwriting submissions

### submissions

Required attributes:

- submission_id
- product_id
- region_id
- broker_id
- submission_date
- quote_date
- quoted_premium
- bind_date
- decision_date
- final_outcome
- risk_segment
- bound_policy_term_id

Quote, bind and decision attributes are nullable where the relevant event has not occurred.

Outcome categories:

- bound
- declined
- withdrawn
- expired
- pending

Each submission represents one new business underwriting opportunity.

Multiple quote revisions are outside scope. Quote metrics use the presence of a first quote.

A bound submission must have a quote date, bind date and unique linked new business policy term.

Unbound submissions must not reference a policy term.

The linked policy term must agree with the submission's product, broker, province and risk segment at issuance.

Submission date cannot follow quote, decision or bind dates.

Binding cannot precede quoting or follow policy inception.

Pending submissions are retained to support cohort maturity analysis.

## Premium transactions

### premium_transactions

Required attributes:

- premium_transaction_id
- policy_term_id
- transaction_type
- booking_date
- effective_from
- effective_to
- written_premium_amount

Transaction types:

- issuance
- endorsement
- cancellation

Issuance transactions record initial full-term premium.

Endorsements record signed premium adjustments for the applicable remaining coverage period.

Cancellation transactions record return premium for the unexpired portion of coverage.

Monetary movements may be positive or negative. Issuance is positive; cancellation adjustments cannot be positive.

Transaction effective periods use inclusive start and exclusive end dates.

The simplified model books adjustments on their effective dates and excludes retrospective premium adjustments.

Cancellation return premium is derived from the remaining unearned premium of applicable prior transactions.

Premium transactions must collectively reconcile to final written premium.

Premium taxes, payment schedules and accounts receivable are excluded.

## Monthly earned premium and exposure

### monthly_earnings

Required attributes:

- policy_term_id
- month_start
- active_days
- earned_exposure
- earned_premium

This is a derived analytical table.

Earned premium is calculated by allocating signed premium transactions over their respective effective periods.

Cancellation credits reverse the remaining original earning schedule exactly, including cent-rounding effects, so no premium remains earned after cancellation.

Exposure is calculated independently from active coverage dates.

A policy term contributes at most one row per reporting month.

Premium allocations may temporarily extend beyond the reporting cutoff in the underlying schedule, but only recognized periods are included in published results.

Source premium amounts must reconcile to recognized and remaining unearned premium.

## Claims

### claims

Required attributes:

- claim_id
- policy_term_id
- accident_date
- report_date
- closure_date
- cause_of_loss

Closure date is nullable for open claims.

Each claim represents one reported loss event under one policy term.

Accident dates must fall within active policy coverage.

Report date cannot precede accident date.

Closure date cannot precede report date.

Historical claim status is determined from report and closure dates.

Reopened claims and multi-policy claim events are initially excluded.

### claim_transactions

Required attributes:

- claim_transaction_id
- claim_id
- transaction_date
- transaction_type
- amount

Transaction types:

- indemnity_payment
- indemnity_reserve_change
- lae_payment
- lae_reserve_change

Payments represent cash movements.

Reserve transactions represent signed changes in outstanding case reserves, not absolute reserve balances.

Payments are non-negative in the initial model.

Reserve increases are positive and reserve releases are negative.

Cumulative outstanding reserves must not become negative.

Closed claims must have zero outstanding indemnity and LAE case reserves.

Financial transactions cannot precede the report date or occur after final closure.

Claims development is reconstructed using historical transactions and valuation dates.

Subrogation, salvage, reinsurance and IBNR are excluded.

## Expenses

### expenses

Required attributes:

- expense_id
- month_start
- product_id
- region_id
- expense_category
- amount

Expense categories:

- commission
- underwriting
- administration

Expense records represent allocated underwriting expenses.

The combination of month, product, province and category must be unique.

Claim adjustment expenses are recorded separately in claim transactions.

No underwriting expense allocation is made to individual brokers, policies or risk segments.

Consequently, full underwriting profitability metrics are restricted to supported financial dimensions.

## Renewals

### renewal_outcomes

Required attributes:

- renewal_id
- prior_policy_term_id
- renewal_due_date
- renewal_outcome
- decision_date
- renewal_offer_premium
- renewed_policy_term_id

Nullable attributes are permitted where no offer, completed decision or renewed term exists.

Outcome categories:

- renewed
- customer_nonrenewal
- insurer_nonrenewal
- pending

A renewal opportunity represents a policy term reaching scheduled expiry without early cancellation.

Renewal due date equals the prior term's scheduled expiry date.

Each prior term may have at most one renewal opportunity.

Successful renewals must reference a unique subsequent term belonging to the same policy.

Other outcomes must not reference a renewed policy term.

Pending outcomes must not be treated as completed nonrenewals.

Historical retention analysis uses outcomes known at the relevant valuation date.

## Calendar

### calendar

Required attributes:

- calendar_date
- calendar_year
- calendar_quarter
- calendar_month
- month_start
- month_end
- year_start
- year_end

The calendar covers all required historical, reporting and scheduled policy dates.

Date coverage must extend through the latest referenced scheduled expiry date.

Power BI will use role-specific date relationships for distinct business events.

## Temporal boundaries

- Historical source records begin in 2022.
- Primary reporting years are 2023 through 2025.
- Final valuation date is December 31, 2025.
- Source financial transactions must not occur after final valuation.
- Future scheduled expiries may be retained.
- Future claims, decisions and financial movements must not appear in historical results.

Historical opening balances will be reconstructed from source transactions recorded before 2023.

## Data types

- Identifiers: integer or bigint.
- Dates: date.
- Monetary amounts: exact decimal, normally numeric(18,2).
- Earned exposure: decimal with sufficient calculation precision.
- Codes and categories: constrained text.
- Optional fields: explicit null values.

Binary floating-point values must not be used as the authoritative representation of financial amounts.

## Analytical modelling

Separate fact tables will support:

- Written premium transactions.
- Monthly earned premium and exposure.
- Claims and claim financial movements.
- Underwriting submissions.
- Renewal opportunities.
- Underwriting expenses.

Shared dimensions will support product, geography, broker and date analysis where applicable.

Financial facts will be aggregated to compatible grains before joining.

Direct joins between transaction-level premium and claim facts are prohibited.

Measures must not repeat expense totals under unsupported broker or risk-segment filters.

## Scope limitations

This model deliberately simplifies a production insurance data architecture.

It excludes:

- Multiple insured properties within a policy term.
- Coverage-level financial allocation.
- Multi-currency accounting.
- Claims reopening.
- Reinsurance and IBNR.
- Retrospective premium adjustments.
- Complex policy billing and collection processes.

These exclusions must be considered when interpreting analytical findings.
