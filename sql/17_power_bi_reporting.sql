use swiftcart_product_analytics;
-- Query 211 — Monthly executive KPI view
CREATE OR REPLACE VIEW vw_dashboard_monthly_kpis AS
WITH user_kpis AS (
    SELECT
        activity_month AS month_start,
        COUNT(*) AS active_users,
        SUM(has_purchase) AS purchasing_users,
        SUM(total_events) AS total_events,
        ROUND(
            SUM(active_days) /
            DAY(LAST_DAY(activity_month)), 2
        ) AS average_dau,
        ROUND(
            SUM(active_days) * 100.0 /
            (COUNT(*) * DAY(LAST_DAY(activity_month))), 4
        ) AS stickiness_pct
    FROM user_monthly_activity
    GROUP BY activity_month
),
session_kpis AS (
    SELECT
        CAST(DATE_FORMAT(
            session_start, '%Y-%m-01'
        ) AS DATE) AS month_start,
        COUNT(*) AS total_sessions,
        SUM(has_purchase) AS purchasing_sessions,
        SUM(has_cart) AS cart_sessions,
        SUM(
            has_cart = 1 AND has_purchase = 0
        ) AS cart_without_purchase,
        SUM(session_duration_seconds)
            AS total_session_duration_seconds
    FROM reconstructed_session_summary_full
    GROUP BY month_start
),
order_kpis AS (
    SELECT
        CAST(DATE_FORMAT(
            order_timestamp, '%Y-%m-01'
        ) AS DATE) AS month_start,

        COUNT(*) AS estimated_orders,
        SUM(purchase_event_count) AS purchase_events,
        SUM(order_value) AS purchase_value
    FROM estimated_orders_full
    GROUP BY month_start

)
SELECT
    u.*,
    s.total_sessions,
    s.purchasing_sessions,
    s.cart_sessions,
    s.cart_without_purchase,
    s.total_session_duration_seconds,
    o.estimated_orders,
    o.purchase_events,
    o.purchase_value
FROM user_kpis AS u
LEFT JOIN session_kpis AS s
    ON u.month_start = s.month_start
LEFT JOIN order_kpis AS o
    ON u.month_start = o.month_start;
-- Query 212 — Monthly funnel reporting view
CREATE OR REPLACE VIEW vw_dashboard_funnel AS
WITH session_funnel AS (
    SELECT
        CAST(DATE_FORMAT(
            session_start, '%Y-%m-01'
        ) AS DATE) AS month_start,
        COUNT(*) AS total_sessions,
        SUM(reached_view) AS view_sessions,
        SUM(reached_cart) AS ordered_cart_sessions,
        SUM(reached_purchase) AS ordered_purchase_sessions
    FROM ordered_session_funnel_full
    GROUP BY month_start
),
product_funnel AS (
    SELECT
        CAST(DATE_FORMAT(
            session_start, '%Y-%m-01'
        ) AS DATE) AS month_start,
        COUNT(*) AS viewed_product_pairs,
        SUM(reached_cart) AS carted_product_pairs,
        SUM(reached_purchase) AS purchased_product_pairs
    FROM same_product_funnel_full
    GROUP BY month_start
)
SELECT
    s.*,
    p.viewed_product_pairs,
    p.carted_product_pairs,
    p.purchased_product_pairs
FROM session_funnel AS s
LEFT JOIN product_funnel AS p
    ON s.month_start = p.month_start;
-- Query 213 — Monthly retention reporting view
CREATE OR REPLACE VIEW vw_dashboard_retention AS
WITH monthly_users AS (
    SELECT
        activity_month,
        COUNT(*) AS mau
    FROM user_monthly_activity
    GROUP BY activity_month
),
retained AS (
    SELECT
        c.activity_month,
        COUNT(*) AS retained_users
    FROM user_monthly_activity AS c
    INNER JOIN user_monthly_activity AS p
        ON c.user_id = p.user_id
        AND p.activity_month =
            DATE_SUB(c.activity_month, INTERVAL 1 MONTH)
    GROUP BY c.activity_month
)
SELECT
    c.activity_month AS month_start,
    p.mau AS previous_mau,
    c.mau AS current_mau,
    COALESCE(r.retained_users, 0)
        AS retained_users,
    p.mau - COALESCE(r.retained_users, 0)
        AS inactive_users,
    ROUND(
        COALESCE(r.retained_users, 0) * 100.0 /
        NULLIF(p.mau, 0), 4
    ) AS retention_rate
FROM monthly_users AS c
INNER JOIN monthly_users AS p
    ON p.activity_month =
        DATE_SUB(c.activity_month, INTERVAL 1 MONTH)
LEFT JOIN retained AS r
    ON c.activity_month = r.activity_month;
-- Query 214 — Overall KPI and repeat purchase view
CREATE OR REPLACE VIEW vw_dashboard_overall_kpis AS
WITH active_users AS (
    SELECT
        COUNT(DISTINCT user_id) AS total_active_users
    FROM user_monthly_activity
),
customer_orders AS (
    SELECT
        user_id,
        COUNT(*) AS estimated_orders,
        SUM(order_value) AS purchase_value

    FROM estimated_orders_full
    GROUP BY user_id
),
buyer_kpis AS (

    SELECT
        COUNT(*) AS purchasing_users,
        SUM(estimated_orders = 1)
            AS one_time_buyers,
        SUM(estimated_orders >= 2)
            AS repeat_buyers,
        SUM(estimated_orders)
            AS estimated_orders,
        SUM(purchase_value)
            AS purchase_value
    FROM customer_orders
)
SELECT
    a.total_active_users,
    b.*,
    ROUND(
        b.repeat_buyers * 100.0 /
        NULLIF(b.purchasing_users, 0), 4
    ) AS repeat_purchase_rate,
    ROUND(
        b.estimated_orders /
        NULLIF(b.purchasing_users, 0), 4
    ) AS purchase_frequency,
    ROUND(
        b.purchasing_users * 100.0 /
        NULLIF(a.total_active_users, 0), 4
    ) AS user_conversion_rate
FROM active_users AS a
CROSS JOIN buyer_kpis AS b;
-- Query 215 — Validate the reporting views
SELECT *
FROM vw_dashboard_monthly_kpis
ORDER BY month_start;

SELECT *
FROM vw_dashboard_funnel
ORDER BY month_start;

SELECT *
FROM vw_dashboard_retention
ORDER BY month_start;

SELECT *
FROM vw_dashboard_overall_kpis;

SELECT *
FROM monthly_cohort_retention
ORDER BY cohort_month, cohort_index;