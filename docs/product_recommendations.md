# Product Recommendations

## Executive summary
The historical clickstream shows weakening product-to-cart conversion, high cart non-purchase and limited repeat purchasing. Prioritize measurement quality and test product improvements before rollout.

| Priority | Finding | Proposed action | Success metric |
|---|---|---|---|
| P0 | 24.93% of removal events are potentially redundant under cleaned-field deduplication | Audit event IDs, retries and removal instrumentation | Verified duplicate rate and event completeness |
| P0 | Approximately 38–40% of purchasing sessions fall outside the strict funnel | Investigate alternative journeys and missing instrumentation | Journey coverage and tracking accuracy |
| P1 | View-to-cart rate fell from 21.07% to 14.87% | Test CTA prominence and product discovery improvements | View-to-cart conversion; purchase conversion guardrail |
| P1 | 88.28% of cart sessions contain no purchase | Investigate cart usability and purchase friction | Cart non-purchase and purchase conversion |
| P2 | 77.51% of buyers have one estimated order | Test second-purchase reminders or incentives | Repeat purchase rate; margin guardrail if available |
| P2 | Consecutive-month retention is 13.71–15.62% | Test relevant re-engagement campaigns | Next-month retention |

## Supporting findings
- November recorded the highest purchase value (1,531,508.97) and session conversion (3.69%). February conversion fell to 3.02%, an 18.35% relative decline from November.
- January had the highest monthly active users (410,018), illustrating that traffic volume alone does not explain purchase performance.
- Of 4,501,110 viewed sessions, 744,550 progressed to an ordered cart and 95,808 completed the strict funnel.
- Stickiness increased from 4.49% to 5.03% across the observation window.
- Purchase-value sensitivity to potential identical cleaned records was only 0.0561%; this does not establish that removal-event counts are reliable.

## Decision
First improve tracking reliability, then run a real randomized CTA experiment. The simulated experiment demonstrates methodology, not causal evidence of a real product improvement. Proposed actions have not been deployed, and no business impact is claimed. Checkout friction, pricing and UX issues are hypotheses, not established causes.
