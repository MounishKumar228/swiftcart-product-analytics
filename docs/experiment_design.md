# Simulated A/B Experiment

## Business problem
Historical ordered view-to-cart conversion declined to 14.87% in February. A proposed intervention is a more prominent add-to-cart CTA.

## Design
- Control: existing CTA concept; treatment: proposed CTA concept.
- Randomization unit: user (simulated).
- Primary metric: proportion of assigned users adding to cart.
- Guardrail: proportion of assigned users purchasing.
- Planning baseline: 14.87%; target: 16.37%; minimum detectable effect: 1.50 percentage points.
- Planned sample: 9,189 per group, 18,378 total.
- Analysis: two-proportion Z-test, 95% confidence interval, 5% significance threshold and sample ratio check.

The historical baseline is session-based, whereas the simulated outcome is user-based. A real experiment must estimate a comparable user-level baseline and recalculate sample size before launch.

## Results
| Metric | Control | Treatment |
|---|---:|---:|
| Assigned users | 9,189 | 9,189 |
| Cart users | 1,340 | 1,549 |
| Purchasing users | 170 | 215 |
| Cart conversion | 14.5827% | 16.8571% |
| Purchase conversion | 1.8500% | 2.3398% |

Reported primary results: absolute lift 2.2745 pp; relative lift 15.5970%; Z-statistic 4.2356; p-value 0.000023; 95% CI [1.2222, 3.3265] pp. Guardrail lift 0.4897 pp; p-value 0.020459. All script validation checks passed; sample ratio p-value 1.0 (balanced by construction).

## Decision
Recommend a real controlled experiment and further guardrail validation. The synthetic result is not evidence that the CTA causes an improvement in production. The guardrail was not independently powered or adjusted for multiple testing. Before a real launch, predefine eligibility, exposure, duration, stopping rules, guardrail thresholds and comparable baseline metrics.

## Reproducibility
Refer to the Python experiment script and saved outputs in the repository. Exact simulation seed and sample-size implementation should be verified against the original script before publishing.
