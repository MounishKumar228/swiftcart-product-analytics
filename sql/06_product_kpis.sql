use swiftcart_product_analytics;
-- Create a session-level analytical table
-- Query 49 — Create session summary table
USE swiftcart_product_analytics;

CREATE TABLE IF NOT EXISTS session_summary (
    user_id BIGINT NOT NULL,
    user_session VARCHAR(255) NOT NULL,
    session_start DATETIME NOT NULL,
    session_end DATETIME NOT NULL,
    session_duration_seconds BIGINT,
    total_events INT NOT NULL,
    view_events INT NOT NULL,
    cart_events INT NOT NULL,
    remove_events INT NOT NULL,
    purchase_events INT NOT NULL,
    unique_products INT NOT NULL,
    has_view TINYINT NOT NULL,
    has_cart TINYINT NOT NULL,
    has_purchase TINYINT NOT NULL,
    purchase_value DECIMAL(18,2) NOT NULL,
    PRIMARY KEY (user_id, user_session)
);
-- Query 50 — Populate session summary
INSERT INTO session_summary (
    user_id,
    user_session,
    session_start,
    session_end,
    session_duration_seconds,
    total_events,
    view_events,
    cart_events,
    remove_events,
    purchase_events,
    unique_products,
    has_view,
    has_cart,
    has_purchase,
    purchase_value
)
SELECT
    user_id,
    user_session,
    MIN(event_time_utc) AS session_start,
    MAX(event_time_utc) AS session_end,
    TIMESTAMPDIFF(
        SECOND,
        MIN(event_time_utc),
        MAX(event_time_utc)
    ) AS session_duration_seconds,
    COUNT(*) AS total_events,
    SUM(CASE WHEN event_type = 'view'
        THEN 1 ELSE 0 END) AS view_events,
    SUM(CASE WHEN event_type = 'cart'
        THEN 1 ELSE 0 END) AS cart_events,
    SUM(CASE WHEN event_type = 'remove_from_cart'
        THEN 1 ELSE 0 END) AS remove_events,
    SUM(CASE WHEN event_type = 'purchase'
        THEN 1 ELSE 0 END) AS purchase_events,
    COUNT(DISTINCT product_id)
        AS unique_products,
    MAX(CASE WHEN event_type = 'view'
        THEN 1 ELSE 0 END) AS has_view,
    MAX(CASE WHEN event_type = 'cart'
        THEN 1 ELSE 0 END) AS has_cart,
    MAX(CASE WHEN event_type = 'purchase'
        THEN 1 ELSE 0 END) AS has_purchase,
    SUM(CASE WHEN event_type = 'purchase'
        THEN price ELSE 0 END) AS purchase_value
FROM cleaned_events
GROUP BY
    user_id,
    user_session;
-- 6.4. Validate the session summary
-- Query 51 — Verify session count
SELECT
    COUNT(*) AS total_sessions
FROM session_summary;
-- Query 52 — Reconcile event counts and purchase value
SELECT
    COUNT(*) AS total_sessions,
    SUM(total_events) AS total_events,
    SUM(view_events) AS total_views,
    SUM(cart_events) AS total_cart_events,
    SUM(remove_events) AS total_remove_events,
    SUM(purchase_events) AS total_purchase_events,
    SUM(purchase_value) AS total_purchase_value
FROM session_summary;
-- Query 53 — Preview session records
SELECT *
FROM session_summary
LIMIT 20;
-- Query 54 — Validate session durations
SELECT
    MIN(session_duration_seconds)
        AS minimum_duration,
    MAX(session_duration_seconds)
        AS maximum_duration,
    ROUND(AVG(session_duration_seconds), 2)
        AS average_duration,
    SUM(CASE WHEN session_duration_seconds = 0
        THEN 1 ELSE 0 END)
        AS zero_duration_sessions,
    SUM(CASE WHEN session_duration_seconds < 0
        THEN 1 ELSE 0 END)
        AS invalid_duration_sessions
FROM session_summary;
-- 6.5. Calculate core product KPIs
-- Query 55 — Executive product KPIs
SELECT
    COUNT(DISTINCT user_id)
        AS active_users,
    COUNT(*) AS total_sessions,
    COUNT(DISTINCT CASE
        WHEN has_purchase = 1
        THEN user_id
    END) AS purchasing_users,
    SUM(has_purchase)
        AS purchasing_sessions,
    SUM(purchase_events)
        AS purchase_events,
    ROUND(SUM(purchase_value), 2)
        AS total_purchase_value,
    ROUND(
        SUM(has_purchase) * 100.0 /
        NULLIF(COUNT(*), 0),
        2
    ) AS session_conversion_rate,
    ROUND(
        COUNT(DISTINCT CASE
            WHEN has_purchase = 1
            THEN user_id
        END) * 100.0 /
        NULLIF(COUNT(DISTINCT user_id), 0),
        2
    ) AS user_conversion_rate,
    ROUND(
        SUM(purchase_value) /
        NULLIF(SUM(has_purchase), 0),
        2
    ) AS average_order_value_proxy,
    ROUND(
        SUM(purchase_value) /
        NULLIF(COUNT(DISTINCT user_id), 0),
        2
    ) AS purchase_value_per_active_user
FROM session_summary;
-- 6.6. Investigate the order reconstruction assumption
-- Query 56 — Purchase timestamp distribution
WITH purchase_sessions AS (
    SELECT
        user_id,
        user_session,
        COUNT(*) AS purchase_events,
        COUNT(DISTINCT event_time_utc)
            AS distinct_purchase_timestamps
    FROM cleaned_events
    WHERE event_type = 'purchase'
    GROUP BY
        user_id,
        user_session
)
SELECT
    distinct_purchase_timestamps,
    COUNT(*) AS total_sessions,
    SUM(purchase_events) AS purchase_events
FROM purchase_sessions
GROUP BY distinct_purchase_timestamps
ORDER BY distinct_purchase_timestamps;
-- Query 57 — Compare possible order reconstruction methods
SELECT
    COUNT(*) AS purchase_events,
    COUNT(DISTINCT user_id, user_session)
        AS session_based_order_proxy,
    COUNT(DISTINCT
        user_id,
        user_session,
        event_time_utc
    ) AS timestamp_based_order_proxy
FROM cleaned_events
WHERE event_type = 'purchase';
-- 	Query 58 — Investigate multiple purchase timestamps
SELECT
    user_id,
    user_session,
    COUNT(*) AS purchase_events,
    COUNT(DISTINCT event_time_utc)
        AS purchase_timestamps,
    MIN(event_time_utc)
        AS first_purchase,
    MAX(event_time_utc)
        AS last_purchase,
    TIMESTAMPDIFF(
        SECOND,
        MIN(event_time_utc),
        MAX(event_time_utc)
    ) AS purchase_time_gap_seconds,
    SUM(price) AS purchase_value
FROM cleaned_events
WHERE event_type = 'purchase'
GROUP BY
    user_id,
    user_session
HAVING COUNT(DISTINCT event_time_utc) > 1
ORDER BY purchase_time_gap_seconds DESC
LIMIT 20;
-- 6.7. Initial customer behaviour analysis
-- Query 59 — Session engagement metrics
SELECT
    COUNT(*) AS total_sessions,
    ROUND(AVG(total_events), 2)
        AS average_events_per_session,
    ROUND(AVG(view_events), 2)
        AS average_views_per_session,
    ROUND(AVG(cart_events), 2)
        AS average_cart_events_per_session,
    ROUND(AVG(unique_products), 2)
        AS average_products_per_session,
    ROUND(
        AVG(session_duration_seconds) / 60,
        2
    ) AS average_session_duration_minutes
FROM session_summary;
-- Query 60 — Purchasing vs non-purchasing sessions
SELECT
    CASE
        WHEN has_purchase = 1
            THEN 'Purchasing session'
        ELSE 'Non-purchasing session'
    END AS session_type,
    COUNT(*) AS total_sessions,
    ROUND(AVG(total_events), 2)
        AS avg_events,
    ROUND(AVG(view_events), 2)
        AS avg_views,
    ROUND(AVG(cart_events), 2)
        AS avg_cart_events,
    ROUND(AVG(remove_events), 2)
        AS avg_remove_events,
    ROUND(AVG(unique_products), 2)
        AS avg_unique_products,
    ROUND(
        AVG(session_duration_seconds) / 60,
        2
    ) AS avg_duration_minutes
FROM session_summary
GROUP BY has_purchase;
-- 6.8. Preliminary funnel coverage
-- Query 61 — Event presence by session
SELECT
    COUNT(*) AS total_sessions,
    SUM(has_view)
        AS sessions_with_view,
    SUM(has_cart)
        AS sessions_with_cart,
    SUM(has_purchase)
        AS sessions_with_purchase,
    SUM(CASE
        WHEN has_view = 1
         AND has_cart = 1
        THEN 1 ELSE 0
    END) AS sessions_with_view_and_cart,
    SUM(CASE
        WHEN has_cart = 1
         AND has_purchase = 1
        THEN 1 ELSE 0
    END) AS sessions_with_cart_and_purchase,
    SUM(CASE
        WHEN has_view = 1
         AND has_cart = 1
         AND has_purchase = 1
        THEN 1 ELSE 0
    END) AS sessions_with_all_three_events
FROM session_summary;
-- Query 62 — Customer journey combinations
SELECT
    has_view,
    has_cart,
    has_purchase,
    COUNT(*) AS total_sessions,
    ROUND(
        COUNT(*) * 100.0 /
        (SELECT COUNT(*) FROM session_summary),
        2
    ) AS session_percentage
FROM session_summary
GROUP BY
    has_view,
    has_cart,
    has_purchase
ORDER BY total_sessions DESC;