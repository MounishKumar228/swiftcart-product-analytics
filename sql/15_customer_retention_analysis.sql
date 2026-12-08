use swiftcart_product_analytics;
-- Query 201 — Create monthly user activity table
CREATE TABLE user_monthly_activity AS
SELECT
    user_id,
    CAST(
        DATE_FORMAT(event_time_utc, '%Y-%m-01')
        AS DATE
    ) AS activity_month,
    COUNT(DISTINCT DATE(event_time_utc))
        AS active_days,
    COUNT(*) AS total_events,
    SUM(event_type = 'purchase')
        AS purchase_events,
    MAX(event_type = 'purchase')
        AS has_purchase,
    SUM(
        CASE
            WHEN event_type = 'purchase'
            THEN price
            ELSE 0
        END
    ) AS purchase_value
FROM cleaned_events_full
GROUP BY
    user_id,
    activity_month;
-- Query 202 — Create indexes
ALTER TABLE user_monthly_activity
ADD PRIMARY KEY (
    user_id,
    activity_month
),
ADD INDEX idx_activity_month (
    activity_month
);
-- Query 203 — Validate monthly activity
SELECT
    COUNT(*) AS user_month_records,
    COUNT(DISTINCT user_id)
        AS unique_users,
    COUNT(DISTINCT activity_month)
        AS observed_months,
    SUM(total_events)
        AS total_events,
    SUM(purchase_events)
        AS purchase_events,
    SUM(purchase_value)
        AS purchase_value
FROM user_monthly_activity;
-- Query 204 — Monthly active users and engagement
SELECT
    activity_month,
    COUNT(*) AS monthly_active_users,
    SUM(has_purchase)
        AS purchasing_users,
    ROUND(
        AVG(active_days),
        2
    ) AS avg_active_days_per_user,
    ROUND(
        AVG(total_events),
        2
    ) AS avg_events_per_user,
    ROUND(
        SUM(has_purchase) * 100.0 /
        COUNT(*),
        4
    ) AS user_conversion_rate,
    SUM(purchase_value)
        AS purchase_value
FROM user_monthly_activity
GROUP BY activity_month
ORDER BY activity_month;	
-- Query 205 — Month-over-month user growth
WITH monthly_users AS (
    SELECT
        activity_month,
        COUNT(*) AS mau,
        SUM(has_purchase)
            AS purchasing_users
    FROM user_monthly_activity
    GROUP BY activity_month
),
previous_month AS (
    SELECT
        *,
        LAG(mau) OVER (
            ORDER BY activity_month
        ) AS previous_mau,
        LAG(purchasing_users) OVER (
            ORDER BY activity_month
        ) AS previous_purchasing_users
    FROM monthly_users
)
SELECT
    activity_month,
    mau,
    previous_mau,
    ROUND(
        (mau - previous_mau) * 100.0 /
        NULLIF(previous_mau, 0),
        4
    ) AS mau_growth_pct,
    purchasing_users,
    ROUND(
        (
            purchasing_users -
            previous_purchasing_users
        ) * 100.0 /
        NULLIF(previous_purchasing_users, 0),
        4
    ) AS purchasing_user_growth_pct
FROM previous_month
ORDER BY activity_month;
-- Query 206 — DAU and product stickiness
SELECT
    activity_month,
    COUNT(*) AS monthly_active_users,
    SUM(active_days)
        AS total_user_days,
    DAY(LAST_DAY(activity_month))
        AS days_in_month,
    ROUND(
        SUM(active_days) /
        DAY(LAST_DAY(activity_month)),
        2
    ) AS average_dau,
    ROUND(
        SUM(active_days) * 100.0 /
        (
            COUNT(*) *
            DAY(LAST_DAY(activity_month))
        ),
        4
    ) AS stickiness_pct,
    ROUND(
        AVG(active_days),
        2
    ) AS avg_active_days_per_user
FROM user_monthly_activity
GROUP BY activity_month
ORDER BY activity_month;
-- Query 207 — Monthly customer retention
WITH monthly_users AS (
    SELECT
        activity_month,
        COUNT(*) AS mau
    FROM user_monthly_activity
    GROUP BY activity_month
),
retained_users AS (
    SELECT
        current_month.activity_month,
        COUNT(*) AS retained_users
    FROM user_monthly_activity AS current_month
    INNER JOIN user_monthly_activity AS previous_month
        ON current_month.user_id =
           previous_month.user_id
        AND previous_month.activity_month =
            DATE_SUB(
                current_month.activity_month,
                INTERVAL 1 MONTH
            )
    GROUP BY current_month.activity_month
)
SELECT
    current_month.activity_month,
    previous_month.mau AS previous_mau,
    current_month.mau AS current_mau,
    COALESCE(r.retained_users, 0)
        AS retained_users,
    previous_month.mau -
    COALESCE(r.retained_users, 0)
        AS users_not_returning,
    ROUND(
        COALESCE(r.retained_users, 0) * 100.0 /
        NULLIF(previous_month.mau, 0),
        4
    ) AS monthly_retention_rate,
    ROUND(
        (
            previous_month.mau -
            COALESCE(r.retained_users, 0)
        ) * 100.0 /
        NULLIF(previous_month.mau, 0),
        4
    ) AS monthly_inactivity_rate
FROM monthly_users AS current_month
INNER JOIN monthly_users AS previous_month
    ON previous_month.activity_month =
        DATE_SUB(
            current_month.activity_month,
            INTERVAL 1 MONTH
        )
LEFT JOIN retained_users AS r
    ON current_month.activity_month =
       r.activity_month
ORDER BY current_month.activity_month;
-- Query 208 — Create monthly cohort retention table
CREATE TABLE monthly_cohort_retention AS
WITH first_activity AS (
    SELECT
        user_id,
        MIN(activity_month)
            AS cohort_month
    FROM user_monthly_activity
    GROUP BY user_id
),
cohort_sizes AS (
    SELECT
        cohort_month,
        COUNT(*) AS cohort_size
    FROM first_activity
    GROUP BY cohort_month
),
cohort_activity AS (
    SELECT
        f.cohort_month,
        a.activity_month,
        TIMESTAMPDIFF(
            MONTH,
            f.cohort_month,
            a.activity_month
        ) AS cohort_index,
        COUNT(*) AS active_users
    FROM first_activity AS f
    INNER JOIN user_monthly_activity AS a
        ON f.user_id = a.user_id
    GROUP BY
        f.cohort_month,
        a.activity_month,
        cohort_index
),
month_offsets AS (
    SELECT 0 AS cohort_index
    UNION ALL SELECT 1
    UNION ALL SELECT 2
    UNION ALL SELECT 3
    UNION ALL SELECT 4
),
cohort_grid AS (
    SELECT
        c.cohort_month,
        c.cohort_size,
        m.cohort_index,
        DATE_ADD(
            c.cohort_month,
            INTERVAL m.cohort_index MONTH
        ) AS activity_month
    FROM cohort_sizes AS c
    CROSS JOIN month_offsets AS m
)
SELECT
    g.cohort_month,
    g.cohort_size,
    g.activity_month,
    g.cohort_index,
    COALESCE(a.active_users, 0)
        AS active_users,
    ROUND(
        COALESCE(a.active_users, 0) * 100.0 /
        NULLIF(g.cohort_size, 0),
        4
    ) AS retention_rate
FROM cohort_grid AS g
LEFT JOIN cohort_activity AS a
    ON g.cohort_month = a.cohort_month
    AND g.cohort_index = a.cohort_index
WHERE g.activity_month <= '2020-02-01';
-- Query 209 — Monthly cohort retention matrix
SELECT
    cohort_month,
    MAX(cohort_size)
        AS cohort_size,
    MAX(
        CASE WHEN cohort_index = 0
        THEN retention_rate END
    ) AS month_0,
    MAX(
        CASE WHEN cohort_index = 1
        THEN retention_rate END
    ) AS month_1,
    MAX(
        CASE WHEN cohort_index = 2
        THEN retention_rate END
    ) AS month_2,
    MAX(
        CASE WHEN cohort_index = 3
        THEN retention_rate END
    ) AS month_3,
    MAX(
        CASE WHEN cohort_index = 4
        THEN retention_rate END
    ) AS month_4
FROM monthly_cohort_retention
GROUP BY cohort_month
ORDER BY cohort_month;
-- Query 210 — Repeat purchase rate
WITH customer_orders AS (
    SELECT
        user_id,
        COUNT(
            DISTINCT user_session,
            event_time_utc
        ) AS estimated_orders,
        SUM(price)
            AS purchase_value
    FROM cleaned_events_full
    WHERE event_type = 'purchase'
    GROUP BY user_id
)
SELECT
    COUNT(*) AS purchasing_users,
    SUM(estimated_orders = 1)
        AS one_time_buyers,
    SUM(estimated_orders >= 2)
        AS repeat_buyers,
    ROUND(
        SUM(estimated_orders >= 2) * 100.0 /
        COUNT(*),
        4
    ) AS repeat_purchase_rate,
    SUM(estimated_orders)
        AS total_estimated_orders,
    ROUND(
        AVG(estimated_orders),
        4
    ) AS purchase_frequency,
    ROUND(
        AVG(purchase_value),
        2
    ) AS avg_purchase_value_per_buyer,
    SUM(purchase_value)
        AS total_purchase_value
FROM customer_orders;