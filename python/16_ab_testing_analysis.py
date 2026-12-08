import numpy as np
import pandas as pd
import matplotlib.pyplot as plt
from pathlib import Path
from scipy.stats import chisquare
from statsmodels.stats.proportion import (
    proportions_ztest,
    proportion_effectsize,
    confint_proportions_2indep
)
from statsmodels.stats.power import NormalIndPower

# ==========================================
# 1. EXPERIMENT CONFIGURATION
# ==========================================
BASELINE_RATE = 0.14865
MINIMUM_DETECTABLE_EFFECT = 0.015
TARGET_RATE = (
    BASELINE_RATE + MINIMUM_DETECTABLE_EFFECT
)
ALPHA = 0.05
POWER = 0.80
RANDOM_SEED = 42
rng = np.random.default_rng(RANDOM_SEED)
OUTPUT_DIR = Path("ab_test_outputs")
OUTPUT_DIR.mkdir(exist_ok=True)

# ==========================================
# 2. SAMPLE SIZE CALCULATION
# ==========================================
effect_size = proportion_effectsize(
    TARGET_RATE,
    BASELINE_RATE
)
required_sample_size = NormalIndPower().solve_power(
    effect_size=effect_size,
    alpha=ALPHA,
    power=POWER,
    ratio=1,
    alternative="two-sided"
)
sample_size = int(np.ceil(required_sample_size))
print("\n========== EXPERIMENT DESIGN ==========")
print(f"Baseline conversion: {BASELINE_RATE:.2%}")
print(f"Target conversion: {TARGET_RATE:.2%}")
print(f"Required users per group: {sample_size:,}")
print(f"Total required users: {sample_size * 2:,}")

# ==========================================
# 3. SIMULATE USER ASSIGNMENTS AND OUTCOMES
# ==========================================
groups = np.array(
    ["Control"] * sample_size
    + ["Treatment"] * sample_size
)
rng.shuffle(groups)
experiment = pd.DataFrame({
    "user_id": np.arange(1, len(groups) + 1),
    "variant": groups
})
cart_probability = np.where(
    experiment["variant"] == "Control",
    BASELINE_RATE,
    TARGET_RATE
)
experiment["added_to_cart"] = rng.binomial(
    1,
    cart_probability
)
# Assumed purchase probability after cart.
# Same probability for both variants.
experiment["purchased"] = (
    experiment["added_to_cart"]
    * rng.binomial(1, 0.13, len(experiment))
)
experiment["data_type"] = "Simulated"

# ==========================================
# 4. DATA QUALITY VALIDATION
# ==========================================
assert experiment["user_id"].is_unique
assert experiment["variant"].isin(
    ["Control", "Treatment"]
).all()
assert (
    experiment["purchased"]
    <= experiment["added_to_cart"]
).all()
assert experiment.isnull().sum().sum() == 0
print("\n========== DATA VALIDATION ==========")
print("All validation checks passed.")

# ==========================================
# 5. EXPERIMENT SUMMARY
# ==========================================
summary = experiment.groupby(
    "variant"
).agg(
    users=("user_id", "count"),
    cart_users=("added_to_cart", "sum"),
    purchasing_users=("purchased", "sum")
).reset_index()
summary["cart_conversion_rate"] = (
    summary["cart_users"]
    / summary["users"]
)
summary["purchase_conversion_rate"] = (
    summary["purchasing_users"]
    / summary["users"]
)
print("\n========== GROUP SUMMARY ==========")
print(summary.to_string(index=False))

# ==========================================
# 6. SAMPLE RATIO MISMATCH CHECK
# ==========================================
observed = summary["users"].to_numpy()
expected = np.repeat(
    len(experiment) / 2,
    2
)
srm_statistic, srm_p_value = chisquare(
    observed,
    expected
)
print("\n========== SAMPLE RATIO CHECK ==========")
print(f"SRM p-value: {srm_p_value:.6f}")

# ==========================================
# 7. PRIMARY METRIC STATISTICAL TEST
# ==========================================
control = summary.loc[
    summary["variant"] == "Control"
].iloc[0]
treatment = summary.loc[
    summary["variant"] == "Treatment"
].iloc[0]
control_rate = control["cart_conversion_rate"]
treatment_rate = treatment["cart_conversion_rate"]
absolute_lift = treatment_rate - control_rate
relative_lift = absolute_lift / control_rate
successes = np.array([
    treatment["cart_users"],
    control["cart_users"]
])
observations = np.array([
    treatment["users"],
    control["users"]
])
z_statistic, p_value = proportions_ztest(
    successes,
    observations,
    alternative="two-sided"
)
ci_lower, ci_upper = confint_proportions_2indep(
    count1=int(treatment["cart_users"]),
    nobs1=int(treatment["users"]),
    count2=int(control["cart_users"]),
    nobs2=int(control["users"]),
    method="newcomb",
    compare="diff",
    alpha=ALPHA
)
print("\n========== PRIMARY METRIC RESULTS ==========")
print(f"Control conversion: {control_rate:.4%}")
print(f"Treatment conversion: {treatment_rate:.4%}")
print(f"Absolute lift: {absolute_lift * 100:.4f} pp")
print(f"Relative lift: {relative_lift:.4%}")
print(f"Z-statistic: {z_statistic:.4f}")
print(f"P-value: {p_value:.6f}")
print(
    f"95% confidence interval: "
    f"[{ci_lower * 100:.4f}, "
    f"{ci_upper * 100:.4f}] pp"
)

# ==========================================
# 8. PURCHASE CONVERSION GUARDRAIL
# ==========================================
purchase_successes = np.array([
    treatment["purchasing_users"],
    control["purchasing_users"]
])
purchase_z, purchase_p_value = proportions_ztest(
    purchase_successes,
    observations,
    alternative="two-sided"
)
purchase_lift = (
    treatment["purchase_conversion_rate"]
    - control["purchase_conversion_rate"]
)
print("\n========== GUARDRAIL METRIC ==========")
print(
    "Control purchase conversion: "
    f"{control['purchase_conversion_rate']:.4%}"
)
print(
    "Treatment purchase conversion: "
    f"{treatment['purchase_conversion_rate']:.4%}"
)
print(f"Purchase lift: {purchase_lift * 100:.4f} pp")
print(f"Purchase p-value: {purchase_p_value:.6f}")

# ==========================================
# 9. PRODUCT DECISION
# ==========================================
if srm_p_value < ALPHA:
    decision = (
        "Investigate sample ratio mismatch."
    )
elif p_value < ALPHA and absolute_lift > 0:
    if purchase_lift < 0 and purchase_p_value < ALPHA:
        decision = (
            "Do not recommend rollout. "
            "Purchase conversion deteriorated."
        )
    else:
        decision = (
            "Positive simulated primary result. "
            "Recommend a real controlled experiment "
            "and further guardrail validation."
        )
elif p_value < ALPHA and absolute_lift < 0:
    decision = (
        "Treatment underperformed. "
        "Retain control in this simulation."
    )
else:
    decision = (
        "Inconclusive result. "
        "No statistically significant difference."
    )
print("\n========== PRODUCT DECISION ==========")
print(decision)

# ==========================================
# 10. EXPORT RESULTS
# ==========================================
experiment.to_csv(
    OUTPUT_DIR / "simulated_experiment_data.csv",
    index=False
)
summary.to_csv(
    OUTPUT_DIR / "ab_test_summary.csv",
    index=False
)
results = pd.DataFrame([{
    "experiment_name": "Add-to-cart CTA optimization",
    "data_type": "Simulated",
    "sample_size_per_group": sample_size,
    "control_conversion": control_rate,
    "treatment_conversion": treatment_rate,
    "absolute_lift_pp": absolute_lift * 100,
    "relative_lift_pct": relative_lift * 100,
    "z_statistic": z_statistic,
    "p_value": p_value,
    "ci_lower_pp": ci_lower * 100,
    "ci_upper_pp": ci_upper * 100,
    "purchase_lift_pp": purchase_lift * 100,
    "purchase_p_value": purchase_p_value,
    "srm_p_value": srm_p_value,
    "decision": decision
}])
results.to_csv(
    OUTPUT_DIR / "ab_test_results.csv",
    index=False
)

# ==========================================
# 11. VISUALIZATION
# ==========================================

fig, ax = plt.subplots(figsize=(8, 5))
bars = ax.bar(
    summary["variant"],
    summary["cart_conversion_rate"] * 100,
    color=["#64748B", "#7C3AED"],
    width=0.5
)
ax.bar_label(
    bars,
    fmt="%.2f%%",
    padding=5
)
ax.set_title(
    "Simulated A/B Test: Add-to-Cart Conversion"
)
ax.set_ylabel("Conversion Rate (%)")
ax.set_ylim(
    0,
    summary["cart_conversion_rate"].max() * 120
)
plt.tight_layout()
plt.savefig(
    OUTPUT_DIR / "ab_test_conversion.png",
    dpi=300,
    bbox_inches="tight"
)
plt.show()
print("\nAll outputs saved successfully.")