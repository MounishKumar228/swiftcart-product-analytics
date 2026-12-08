# Metric Definitions

Observation period: October 2019–February 2020 (UTC).

| Metric | Definition | Full-period result |
|---|---|---:|
| Active users | Distinct users with valid events | 1,639,151 |
| Sessions | Distinct reconstructed user/session/session-number keys | 4,810,578 |
| Purchasing users | Distinct users with purchase events | 110,518 |
| Purchasing sessions | Sessions containing a purchase | 157,595 |
| Estimated orders | Distinct user/session/session-number/purchase timestamp groups | 159,382 |
| Purchase value | Sum of valid purchase-event prices | 6,351,830.29 |
| Estimated AOV | Purchase value / estimated orders | 39.85 |
| Session conversion | Purchasing sessions / sessions | 3.28% |
| User conversion | Purchasing users / active users | 6.74% |
| View-to-cart rate | Ordered cart sessions / view sessions | 16.54% |
| Cart-to-purchase rate | Ordered purchase sessions / ordered cart sessions | 12.87% |
| Complete funnel rate | Ordered purchase sessions / all sessions | 1.99% |
| Cart non-purchase rate | Sessions with cart but no purchase / sessions with cart | 88.28% |
| Repeat purchase rate | Buyers with at least two estimated orders / purchasing users | 22.49% |
| Purchase frequency | Estimated orders / purchasing users | 1.44 |
| Monthly retention | Users active in both adjacent months / previous-month active users | 13.71–15.62% |
| Cohort retention | Active members at month index / original first-observed cohort size | Varies by cohort |
| Stickiness | Average daily active users / monthly active users | 4.49–5.03% |

## Measurement rules
- Ordered funnel requires view, then cart, then purchase at strictly increasing timestamps within a reconstructed session. Same-product funnel additionally requires matching product IDs.
- Session metrics are attributed to session start month; order value and activity metrics use actual event month.
- Distinct monthly users cannot be summed to obtain full-period unique users.
- Cohort M0 means first observed activity, not confirmed signup. Future unobserved cells remain blank.
- Cart non-purchase is not verified checkout abandonment. Zero-duration sessions are not necessarily bounces.
- Purchase value is not verified revenue; currency is not asserted. Estimated orders may merge or split real orders.
- Repeat purchase is measured only within the observed period, not lifetime behaviour.
