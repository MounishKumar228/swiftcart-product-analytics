# SwiftCart | End-to-End E-commerce Product Analytics

**Python · MySQL · Power BI · DAX · Statistical Experimentation**

## Project overview

SwiftCart is a fictional e-commerce product analytics case study that transforms 20.69 million historical clickstream events into actionable product insights. The project covers data ingestion, quality assurance, customer session reconstruction, conversion measurement, retention, experimentation and business reporting.

The objective is to demonstrate end-to-end ownership of an analytics problem in a consumer internet business, from raw event data to evidence-based product recommendations.

## Business questions

- How are traffic, conversion, estimated orders and purchase value changing?
- Where do users drop out of the product-to-purchase journey?
- How frequently do customers return and make repeat purchases?
- Which product improvements should be investigated or tested first?
- How can event quality and experimentation support reliable decisions?

## Dataset

Source: [REES46 E-commerce Events History in Cosmetics Shop (Kaggle)](https://www.kaggle.com/datasets/mkechinov/ecommerce-events-history-in-cosmetics-shop).

- Observation period: October 2019–February 2020 (UTC).
- Five monthly CSV files; 20,692,840 raw events.
- Event types: `view`, `cart`, `remove_from_cart`, `purchase`.
- Fields: `event_time`, `event_type`, `product_id`, `category_id`, `category_code`, `brand`, `price`, `user_id`, `user_session`.

This is historical cosmetics e-commerce data, not proprietary SwiftCart or Zepto operational data.

## Architecture

```mermaid
flowchart TD
    A[Monthly CSV files] --> B[Python batch ingestion]
    B --> C[MySQL raw events]
    C --> D[Cleaning and validation]
    D --> E[Session reconstruction]
    E --> F[KPIs and ordered funnels]
    D --> G[Customer activity and cohorts]
    F --> H[Aggregated reporting views]
    G --> H
    H --> I[Power BI dashboards]
    F --> J[Python simulated A/B experiment]
    I --> K[Product recommendations]
    J --> K
```

## Technical implementation

| Stage | Implementation |
|---|---|
| Ingestion | Python batch loading; checksum, audit logging and restart support for the four later monthly files |
| Data quality | Mandatory-field validation, timestamp parsing, price checks, rejection auditing and source reconciliation |
| Enrichment | Unambiguous historical product-brand mappings recovered 98,285 missing brand records |
| Sessionization | SQL `LAG` and cumulative `SUM`; split original user/session groups after more than 30 minutes of inactivity; 66 user batches |
| Funnel analysis | Strict timestamp-ordered view → cart → purchase journeys; same-product funnel comparison |
| Retention | User-month activity, consecutive-month retention, first-observed cohorts and DAU/MAU |
| Experimentation | Simulated user-level CTA test, sample-size planning, two-proportion Z-test, confidence intervals and guardrails |
| Reporting | Aggregated MySQL views, shared month dimension, DAX measures and three Power BI pages |

Cleaning retained 20,688,111 records (99.9771%), excluding 4,598 missing-session records and 131 negative-price records. Lineage validation found no mismatches. Potential identical events were retained in the primary analysis because genuine repeated actions cannot be reliably distinguished from duplicate logging.

## Key performance indicators

| Metric | Full-period result |
|---|---:|
| Raw events | 20,692,840 |
| Cleaned events | 20,688,111 |
| Unique active users | 1,639,151 |
| Reconstructed sessions | 4,810,578 |
| Purchasing users | 110,518 |
| Estimated orders | 159,382 |
| Purchase value | 6,351,830.29 |
| Estimated AOV | 39.85 |
| Session conversion | 3.28% |
| User conversion | 6.74% |
| Ordered view-to-cart conversion | 16.54% |
| Ordered cart-to-purchase conversion | 12.87% |
| Complete ordered funnel rate | 1.99% |
| Cart non-purchase rate | 88.28% |
| Repeat purchase rate | 22.49% |
| Estimated orders per buyer | 1.44 |

## Power BI dashboard

### 1. Executive Overview

Tracks purchase value, estimated orders, AOV, session conversion and monthly active users.

![Executive Overview](screenshots/executive_overview.png)

November recorded the highest purchase value (1.53 million) and session conversion (3.69%). January had the highest MAU (410,018), but did not achieve the strongest conversion performance. By February, session conversion had declined 18.35% relative to November's peak.

### 2. Conversion & Customer Journey

![Conversion and Customer Journey](screenshots/conversion_funnel.png)

| Ordered funnel stage | Sessions |
|---|---:|
| Total | 4,810,578 |
| Viewed product | 4,501,110 |
| Added to cart after view | 744,550 |
| Purchased after cart | 95,808 |

- 83.46% of viewed sessions did not progress to an ordered cart event.
- View-to-cart conversion declined from 21.07% in October to 14.87% in February.
- Approximately 38–40% of purchasing sessions fell outside the strict funnel, motivating an audit of instrumentation and alternative purchase paths.
- Cart non-purchase remained high; this does not establish checkout or payment failure.

### 3. Customer Retention

![Customer Retention](screenshots/customer_retention.png)

- 24,850 buyers placed at least two estimated orders; 85,668 placed one.
- Consecutive-month retention ranged from 13.71% to 15.62%.
- First-month cohort retention declined from 13.71% for October to 9.16% for December, recovering to 10.10% for January.
- DAU/MAU increased from 4.49% to 5.03%.

Cohorts use first observed activity rather than confirmed signup. Unobserved future months remain blank.

## Simulated A/B experiment

**Hypothesis:** A more prominent add-to-cart CTA could improve cart conversion without harming purchase conversion.

| Metric | Control | Treatment |
|---|---:|---:|
| Simulated users | 9,189 | 9,189 |
| Cart users | 1,340 | 1,549 |
| Cart conversion | 14.58% | 16.86% |
| Purchase conversion | 1.85% | 2.34% |

Reported simulation results: +2.27 percentage points absolute lift, +15.60% relative lift, p-value 0.000023 and 95% confidence interval [1.22, 3.33] percentage points. The sample ratio was balanced by construction.

**Decision:** Recommend a real controlled experiment, not production rollout. The simulation does not establish a causal product improvement. The historical planning baseline was session-based while the simulated metric was user-based; a real experiment requires a comparable user-level baseline and recalculated sample size. The purchase guardrail was not independently powered.

## Product recommendations

| Priority | Proposed action | Success metric |
|---|---|---|
| P0 | Audit event instrumentation; 24.93% of removal events were potentially redundant | Verified duplicate rate and journey coverage |
| P1 | Test CTA prominence and product discovery improvements | View-to-cart conversion and purchase guardrail |
| P1 | Investigate cart and purchasing friction | Cart non-purchase and purchase conversion |
| P2 | Test second-purchase reminders or incentives | Repeat purchase rate |
| P2 | Test relevant re-engagement campaigns | Next-month retention |

These are proposed actions, not deployed interventions or measured business impact.

## Repository structure

```text
swiftcart-product-analytics/
├── sql/                  # Database setup, ETL, analytics and reporting
├── python/               # Ingestion and simulated experiment scripts
├── dashboard/            # Power BI PBIX report
├── screenshots/          # Dashboard previews
├── experiment_outputs/   # Saved simulation results
├── docs/
│   ├── project_architecture.md
│   ├── metric_definitions.md
│   ├── product_recommendations.md
│   └── experiment_design.md
├── requirements.txt
├── .gitignore
└── README.md
```

## Reproduce the project

1. Download the five monthly CSV files from the linked Kaggle dataset and extract them locally.
2. Install Python dependencies with `python -m pip install -r requirements.txt` and configure a MySQL 8 instance.
3. Create the `swiftcart_product_analytics` database using the schema scripts. Configure local database credentials and CSV paths in the ingestion scripts; never commit secrets.
4. Run the ingestion and numbered SQL scripts in their dependency order. Complete the October workflow before the full-period ingestion, cleaning, sessionization and analytics stages. Validate row counts and audit results before advancing.
5. Run the Python simulated experiment script and inspect its saved results.
6. Open the PBIX file in Power BI Desktop. Configure the local MySQL connection and refresh the reporting objects. The report imports aggregated data rather than raw clickstream records.

The raw datasets and database dumps are intentionally excluded. Local paths, credentials, connector installation and available disk space may require adjustment.

## Documentation

- [Project architecture](docs/project_architecture.md)
- [Metric definitions](docs/metric_definitions.md)
- [Product recommendations](docs/product_recommendations.md)
- [Experiment design](docs/experiment_design.md)

## Limitations

- Estimated orders group purchase events by user, reconstructed session and timestamp; actual order IDs are unavailable.
- Purchase value is a proxy, not verified revenue. Currency is not asserted.
- The inactivity threshold is a modelling assumption; strict timestamp ordering may omit legitimate same-second actions.
- Checkout, payment, acquisition-channel and delivery data are unavailable.
- Retention and repeat purchase are limited to the observation window; inactivity does not establish permanent churn.
- Monthly distinct-user counts are non-additive. Overall distinct-user and repeat-buyer cards represent the full period.
- The A/B experiment is synthetic; no real treatment was deployed.

## Author

**Mounish Kumar D** — Product & Data Analytics Portfolio

[GitHub](https://github.com/MounishKumar228) · [LinkedIn](https://www.linkedin.com/in/mounish-kumar-d-685b47301/)
