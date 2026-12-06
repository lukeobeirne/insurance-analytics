CREATE SCHEMA staging;
CREATE SCHEMA insurance;
CREATE SCHEMA analytics;

-- Reference entities

CREATE TABLE insurance.customers (
    customer_id bigint PRIMARY KEY,
    customer_type text NOT NULL
        CHECK (customer_type IN ('individual', 'organization'))
);

CREATE TABLE insurance.products (
    product_id integer PRIMARY KEY,
    product_code text NOT NULL UNIQUE
        CHECK (product_code IN ('HOME', 'CONDO', 'COMM_PROP')),
    product_name text NOT NULL,
    insurance_line text NOT NULL
        CHECK (insurance_line IN ('personal', 'commercial'))
);

CREATE TABLE insurance.regions (
    region_id integer PRIMARY KEY,
    province_code text NOT NULL UNIQUE
        CHECK (province_code IN ('BC', 'AB', 'SK', 'MB', 'ON')),
    province_name text NOT NULL
);

CREATE TABLE insurance.brokers (
    broker_id integer PRIMARY KEY,
    broker_code text NOT NULL UNIQUE,
    broker_name text NOT NULL
);

-- Policies and historical policy terms

CREATE TABLE insurance.policies (
    policy_id bigint PRIMARY KEY,
    customer_id bigint NOT NULL
        REFERENCES insurance.customers(customer_id),
    product_id integer NOT NULL
        REFERENCES insurance.products(product_id)
);

CREATE TABLE insurance.policy_terms (
    policy_term_id bigint PRIMARY KEY,
    policy_id bigint NOT NULL
        REFERENCES insurance.policies(policy_id),
    term_number integer NOT NULL CHECK (term_number > 0),
    broker_id integer NOT NULL
        REFERENCES insurance.brokers(broker_id),
    region_id integer NOT NULL
        REFERENCES insurance.regions(region_id),
    inception_date date NOT NULL,
    scheduled_expiry_date date NOT NULL,
    cancellation_date date,
    cancellation_reason text,
    business_type text NOT NULL
        CHECK (business_type IN ('new', 'renewal')),
    risk_segment text NOT NULL
        CHECK (risk_segment IN ('low', 'standard', 'high')),
    insured_value numeric(18,2) NOT NULL
        CHECK (insured_value > 0),
    deductible numeric(18,2) NOT NULL
        CHECK (deductible >= 0),
    initial_term_premium numeric(18,2) NOT NULL
        CHECK (initial_term_premium > 0),

    UNIQUE (policy_id, term_number),

    CHECK (
        scheduled_expiry_date =
        (inception_date + interval '1 year')::date
    ),

    CHECK (
        cancellation_date IS NULL OR
        (
            cancellation_date > inception_date AND
            cancellation_date < scheduled_expiry_date
        )
    ),

    CHECK (
        (cancellation_date IS NULL) =
        (cancellation_reason IS NULL)
    ),

    CHECK (deductible <= insured_value),

    CHECK (
        (term_number = 1 AND business_type = 'new')
        OR
        (term_number > 1 AND business_type = 'renewal')
    )
);

-- Underwriting acquisition

CREATE TABLE insurance.submissions (
    submission_id bigint PRIMARY KEY,
    product_id integer NOT NULL
        REFERENCES insurance.products(product_id),
    region_id integer NOT NULL
        REFERENCES insurance.regions(region_id),
    broker_id integer NOT NULL
        REFERENCES insurance.brokers(broker_id),
    submission_date date NOT NULL,
    quote_date date,
    quoted_premium numeric(18,2),
    bind_date date,
    decision_date date,
    final_outcome text NOT NULL
        CHECK (
            final_outcome IN (
                'bound', 'declined', 'withdrawn',
                'expired', 'pending'
            )
        ),
    risk_segment text NOT NULL
        CHECK (risk_segment IN ('low', 'standard', 'high')),
    bound_policy_term_id bigint UNIQUE
        REFERENCES insurance.policy_terms(policy_term_id),

    CHECK (
        (quote_date IS NULL) = (quoted_premium IS NULL)
    ),

    CHECK (quoted_premium > 0),
    CHECK (quote_date >= submission_date),
    CHECK (decision_date >= submission_date),
    CHECK (decision_date >= quote_date),
    CHECK (bind_date >= quote_date),

    CHECK (
        (
            final_outcome = 'bound'
            AND quote_date IS NOT NULL
            AND bind_date IS NOT NULL
            AND decision_date IS NOT NULL
            AND decision_date = bind_date
            AND bound_policy_term_id IS NOT NULL
        )
        OR
        (
            final_outcome = 'pending'
            AND bind_date IS NULL
            AND decision_date IS NULL
            AND bound_policy_term_id IS NULL
        )
        OR
        (
            final_outcome IN ('declined', 'withdrawn', 'expired')
            AND decision_date IS NOT NULL
            AND bind_date IS NULL
            AND bound_policy_term_id IS NULL
        )
    )
);

-- Premium financial movements

CREATE TABLE insurance.premium_transactions (
    premium_transaction_id bigint PRIMARY KEY,
    policy_term_id bigint NOT NULL
        REFERENCES insurance.policy_terms(policy_term_id),
    transaction_type text NOT NULL
        CHECK (
            transaction_type IN (
                'issuance', 'endorsement', 'cancellation'
            )
        ),
    booking_date date NOT NULL,
    effective_from date NOT NULL,
    effective_to date NOT NULL,
    written_premium_amount numeric(18,2) NOT NULL,

    CHECK (effective_to > effective_from),
    CHECK (booking_date = effective_from),

    CHECK (
        (
            transaction_type = 'issuance'
            AND written_premium_amount > 0
        )
        OR
        (
            transaction_type = 'endorsement'
            AND written_premium_amount <> 0
        )
        OR
        (
            transaction_type = 'cancellation'
            AND written_premium_amount <= 0
        )
    )
);

CREATE UNIQUE INDEX uq_premium_issuance
    ON insurance.premium_transactions(policy_term_id)
    WHERE transaction_type = 'issuance';

CREATE UNIQUE INDEX uq_premium_cancellation
    ON insurance.premium_transactions(policy_term_id)
    WHERE transaction_type = 'cancellation';

-- Claims and financial movements

CREATE TABLE insurance.claims (
    claim_id bigint PRIMARY KEY,
    policy_term_id bigint NOT NULL
        REFERENCES insurance.policy_terms(policy_term_id),
    accident_date date NOT NULL,
    report_date date NOT NULL,
    closure_date date,
    cause_of_loss text NOT NULL,

    CHECK (report_date >= accident_date),
    CHECK (closure_date >= report_date)
);

CREATE TABLE insurance.claim_transactions (
    claim_transaction_id bigint PRIMARY KEY,
    claim_id bigint NOT NULL
        REFERENCES insurance.claims(claim_id),
    transaction_date date NOT NULL,
    transaction_type text NOT NULL
        CHECK (
            transaction_type IN (
                'indemnity_payment',
                'indemnity_reserve_change',
                'lae_payment',
                'lae_reserve_change'
            )
        ),
    amount numeric(18,2) NOT NULL,

    CHECK (
        transaction_type IN (
            'indemnity_reserve_change',
            'lae_reserve_change'
        )
        OR amount >= 0
    )
);

-- Allocated underwriting expenses

CREATE TABLE insurance.expenses (
    expense_id bigint PRIMARY KEY,
    month_start date NOT NULL,
    product_id integer NOT NULL
        REFERENCES insurance.products(product_id),
    region_id integer NOT NULL
        REFERENCES insurance.regions(region_id),
    expense_category text NOT NULL
        CHECK (
            expense_category IN (
                'commission', 'underwriting', 'administration'
            )
        ),
    amount numeric(18,2) NOT NULL
        CHECK (amount >= 0),

    CHECK (EXTRACT(DAY FROM month_start) = 1),

    UNIQUE (
        month_start,
        product_id,
        region_id,
        expense_category
    )
);

-- Renewal opportunities and outcomes

CREATE TABLE insurance.renewal_outcomes (
    renewal_id bigint PRIMARY KEY,
    prior_policy_term_id bigint NOT NULL UNIQUE
        REFERENCES insurance.policy_terms(policy_term_id),
    renewal_due_date date NOT NULL,
    renewal_outcome text NOT NULL
        CHECK (
            renewal_outcome IN (
                'renewed',
                'customer_nonrenewal',
                'insurer_nonrenewal',
                'pending'
            )
        ),
    decision_date date,
    renewal_offer_premium numeric(18,2),
    renewed_policy_term_id bigint UNIQUE
        REFERENCES insurance.policy_terms(policy_term_id),

    CHECK (renewal_offer_premium > 0),

    CHECK (
        renewed_policy_term_id IS NULL
        OR renewed_policy_term_id <> prior_policy_term_id
    ),

    CHECK (
        (
            renewal_outcome = 'renewed'
            AND renewed_policy_term_id IS NOT NULL
            AND decision_date IS NOT NULL
            AND renewal_offer_premium IS NOT NULL
        )
        OR
        (
            renewal_outcome = 'pending'
            AND renewed_policy_term_id IS NULL
            AND decision_date IS NULL
        )
        OR
        (
            renewal_outcome IN (
                'customer_nonrenewal', 'insurer_nonrenewal'
            )
            AND renewed_policy_term_id IS NULL
            AND decision_date IS NOT NULL
        )
    )
);

-- Derived analytical entities

CREATE TABLE analytics.calendar (
    calendar_date date PRIMARY KEY,
    calendar_year integer NOT NULL,
    calendar_quarter integer NOT NULL
        CHECK (calendar_quarter BETWEEN 1 AND 4),
    calendar_month integer NOT NULL
        CHECK (calendar_month BETWEEN 1 AND 12),
    month_start date NOT NULL,
    month_end date NOT NULL,
    year_start date NOT NULL,
    year_end date NOT NULL,

    CHECK (calendar_year = EXTRACT(YEAR FROM calendar_date)),
    CHECK (calendar_quarter = EXTRACT(QUARTER FROM calendar_date)),
    CHECK (calendar_month = EXTRACT(MONTH FROM calendar_date)),
    CHECK (calendar_date BETWEEN month_start AND month_end),
    CHECK (calendar_date BETWEEN year_start AND year_end),
    CHECK (EXTRACT(DAY FROM month_start) = 1),
    CHECK (EXTRACT(MONTH FROM year_start) = 1),
    CHECK (EXTRACT(DAY FROM year_start) = 1),

    CHECK (
        month_end =
        (month_start + interval '1 month - 1 day')::date
    ),

    CHECK (
        year_end =
        (year_start + interval '1 year - 1 day')::date
    )
);

CREATE TABLE analytics.monthly_earnings (
    policy_term_id bigint NOT NULL
        REFERENCES insurance.policy_terms(policy_term_id),
    month_start date NOT NULL
        REFERENCES analytics.calendar(calendar_date),
    active_days integer NOT NULL
        CHECK (active_days BETWEEN 0 AND 31),
    earned_exposure numeric(18,12) NOT NULL
        CHECK (earned_exposure >= 0 AND earned_exposure <= 1),
    earned_premium numeric(18,2) NOT NULL,

    PRIMARY KEY (policy_term_id, month_start),

    CHECK (EXTRACT(DAY FROM month_start) = 1)
);

-- Indexes supporting common joins and reporting populations

CREATE INDEX idx_policies_customer
    ON insurance.policies(customer_id);

CREATE INDEX idx_policies_product
    ON insurance.policies(product_id);

CREATE INDEX idx_terms_inception
    ON insurance.policy_terms(inception_date);

CREATE INDEX idx_terms_segment
    ON insurance.policy_terms(region_id, broker_id, risk_segment);

CREATE INDEX idx_submissions_date
    ON insurance.submissions(submission_date);

CREATE INDEX idx_premium_term
    ON insurance.premium_transactions(policy_term_id);

CREATE INDEX idx_premium_booking
    ON insurance.premium_transactions(booking_date);

CREATE INDEX idx_claims_term
    ON insurance.claims(policy_term_id);

CREATE INDEX idx_claims_accident
    ON insurance.claims(accident_date);

CREATE INDEX idx_claim_transactions_history
    ON insurance.claim_transactions(
        claim_id, transaction_date, claim_transaction_id
    );

CREATE INDEX idx_claim_transactions_date
    ON insurance.claim_transactions(transaction_date);

CREATE INDEX idx_renewals_due
    ON insurance.renewal_outcomes(renewal_due_date);

CREATE INDEX idx_earnings_month
    ON analytics.monthly_earnings(month_start);

-- Important financial and temporal semantics

COMMENT ON TABLE insurance.policy_terms IS
    'Historical annual policy periods; one insured property per term.';

COMMENT ON COLUMN insurance.policy_terms.scheduled_expiry_date IS
    'Exclusive scheduled coverage end date.';

COMMENT ON COLUMN insurance.policy_terms.cancellation_date IS
    'Exclusive early coverage termination date.';

COMMENT ON COLUMN insurance.premium_transactions.written_premium_amount IS
    'Signed written premium movement in CAD, excluding premium taxes.';

COMMENT ON COLUMN insurance.claim_transactions.amount IS
    'Payment amount or signed change in outstanding case reserves.';

COMMENT ON TABLE insurance.expenses IS
    'Monthly underwriting expenses allocated by product and province.';

COMMENT ON TABLE analytics.monthly_earnings IS
    'Derived monthly earned premium and property-year exposure.';
