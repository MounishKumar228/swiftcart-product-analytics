# Project Architecture

## Objective
SwiftCart is a fictional e-commerce product analytics case study designed to demonstrate end-to-end ownership of product measurement, customer journeys, retention and experimentation.

## Dataset
[REES46 cosmetics e-commerce events](https://www.kaggle.com/datasets/mkechinov/ecommerce-events-history-in-cosmetics-shop), October 2019–February 2020. Five monthly CSV files contain 20,692,840 events: view, cart, remove_from_cart and purchase. Fields include event time, product, category, brand, price, user and session identifiers.

## Pipeline
```mermaid
flowchart TD
 A[Monthly CSV files] --> B[Python batch ingestion]
 B --> C[MySQL raw events]
 C --> D[Validation and enrichment]
 D --> E[Cleaned events]
 E --> F[Session reconstruction]
 F --> G[Funnels and estimated orders]
 E --> H[Monthly activity and cohorts]
 G --> I[Reporting views]
 H --> I
 I --> J[Power BI dashboards]
 G --> K[Python simulated experiment]
 J --> L[Product recommendations]
 K --> L
```

## Implementation
1. Ingest CSVs in batches; preserve raw records. The four later monthly files use checksum and ingestion audit controls with restart support.
2. Validate mandatory fields, event types, timestamps and prices. Exclude 4,598 missing-session records and 131 negative-price records. Retain zero prices and potentially repeated events in the primary analysis.
3. Enrich missing brands using unambiguous historical product-brand mappings; recover 98,285 records. Preserve unresolved metadata as missing.
4. Reconcile 20,688,111 cleaned records against raw data (99.9771% retained). Cleaning lineage checks found no mismatches.
5. Use LAG and cumulative SUM within user/session identifiers to split sessions after more than 30 minutes of inactivity. Process 66 user batches; reconstruct 4,810,578 sessions.
6. Build strictly timestamp-ordered session and same-product funnels. Group purchase events by user, reconstructed session and timestamp to estimate orders.
7. Aggregate user-month activity, consecutive-month retention, first-observed cohorts and repeat purchase behaviour.
8. Create aggregated MySQL reporting views and import into Power BI. Use a shared month dimension with single-direction relationships; keep full-period and cohort tables disconnected.
9. Design and analyze a synthetic A/B experiment in Python.

## Reporting objects
- vw_dashboard_monthly_kpis
- vw_dashboard_funnel
- vw_dashboard_retention
- vw_dashboard_overall_kpis
- monthly_cohort_retention

## Dashboard pages
Executive Overview; Conversion & Customer Journey; Customer Retention.

## Limitations
No actual order IDs, checkout/payment events, acquisition channels or experiment assignments are available. Orders and purchase value are proxies. The 30-minute threshold is a modelling choice. Historical brand enrichment is descriptive, not suitable as-is for point-in-time prediction. Count-based ingestion recovery assumes unchanged source files and no external edits.
