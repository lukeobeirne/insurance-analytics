# Retention and Portfolio Growth Analytical Layer

## Purpose

Support IA-004 and the integrated Power BI report through consistent renewal, cancellation and in-force portfolio measures.

## Renewal performance

View: analytics.v_renewal_performance

Grain: one eligible renewal opportunity.

Renewals are attributed to renewal due date and the historical prior-term product, province, broker and risk segment.

Cancelled terms are not eligible for scheduled renewal.

Eligible opportunities comprise renewed, customer nonrenewal, insurer nonrenewal and pending outcomes.

Resolved opportunities exclude pending outcomes.

Policy retention equals renewed opportunities divided by resolved opportunities.

Resolved offer acceptance equals renewed opportunities divided by resolved opportunities receiving a renewal offer.

Pending opportunities must be disclosed separately.

Policy retention does not measure distinct customer retention, because customers may hold multiple policies.

## Renewal premium changes

Compare renewal offer premium with prior initial term premium.

For accepted renewals, compare renewed initial premium with prior initial term premium.

Portfolio-level accepted premium change is calculated as:

    Sum of accepted premium changes
    / Sum of prior initial premiums for renewed terms

The numerator and denominator must refer to the same population.

This is a premium-weighted change measure.

An unweighted average of individual percentage changes is a different statistic.

Initial premium changes do not establish pure rate changes because insured values and risk characteristics may change.

Endorsements are not included in initial-term premium comparisons.

## Monthly policy movements

View: analytics.v_monthly_policy_movements

Grain: month, product, province, broker and risk segment.

The opening balance represents policies active immediately before the beginning of the reporting month.

The closing balance represents policies active at the end of the reporting month.

Policy-term inception increases the balance.

Early cancellation and scheduled expiration decrease the balance.

The movement identity is:

    Opening in-force
    + New business terms
    + Renewal terms
    - Cancelled terms
    - Expired terms
    = Closing in-force

Renewals replace expiring terms rather than automatically increasing policy count.

Broker and risk changes may transfer exposure between segments when terms renew.

In-force snapshots are additive across non-overlapping portfolio dimensions but not across time.

Use the relevant period-end snapshot for annual or quarterly reporting.

## Annual cancellation activity

View: analytics.v_annual_policy_activity

Grain: year, product, province, broker and risk segment.

The denominator counts distinct policy terms with at least one active coverage day during the year.

The numerator counts early cancellations among those active terms.

Cancellation rate equals cancelled active terms divided by active terms.

Cancellations effective January 1 for terms with no active coverage during that year are separately disclosed.

These boundary events remain included in monthly policy movement reconciliation but are excluded from the matched annual cancellation-rate numerator.

Annual active-term counts must not be reconstructed by summing monthly active-term counts.

The measure is a term-based cancellation rate, not a customer churn rate.

## Portfolio growth

Net in-force growth equals closing in-force minus opening in-force.

Percentage growth divides that change by opening in-force.

Where opening in-force is zero, percentage growth is undefined.

Written premium growth, earned premium growth and in-force growth describe different aspects of portfolio expansion.

Analyse these measures together rather than treating premium growth as equivalent to policy growth.

## Validation

The Python reference reads original renewal, policy and policy-term records.

It independently reconstructs every renewal opportunity, monthly movement segment and annual activity population.

SQL validation compares every output record against the corresponding Python reference.

Additional checks verify renewal identities, policy movement bridges, month-to-month continuity, cancellation denominators and distinct in-force policy snapshots.

## Reproduction

From the repository root:

    python -m src.validation.retention_reference

Execute through psql:

    sql/views/05_retention_and_growth.sql

Supply valuation_date from config/generation.json.

The valuation must occur at month-end. The current dataset ends on December 31, 2025.

Reference exports remain under private and are excluded from Git.
