use swiftcart_product_analytics;
-- Query 63 — Investigate session duration distribution
SELECT
    CASE
        WHEN session_duration_seconds = 0
            THEN '01. Zero duration'
        WHEN session_duration_seconds <= 300
            THEN '02. Up to 5 minutes'
        WHEN session_duration_seconds <= 1800
            THEN '03. 5-30 minutes'
        WHEN session_duration_seconds <= 3600
            THEN '04. 30-60 minutes'
        WHEN session_duration_seconds <= 86400
            THEN '05. 1-24 hours'
        ELSE '06. More than 24 hours'
    END AS duration_bucket,
    COUNT(*) AS total_sessions,
    ROUND(
        COUNT(*) * 100.0 /
        (SELECT COUNT(*) FROM session_summary),
        2
    ) AS session_percentage
FROM session_summary
GROUP BY duration_bucket
ORDER BY duration_bucket;
-- Query 64 — Calculate gaps between consecutive events
WITH previous_events AS (
    SELECT
        event_id,
        user_id,
        user_session,
        event_time_utc,
        LAG(event_time_utc) OVER (
            PARTITION BY user_id, user_session
            ORDER BY event_time_utc, event_id
        ) AS previous_event_time
    FROM cleaned_events
)
SELECT
    event_id,
    user_id,
    user_session,
    event_time_utc,
    previous_event_time,
    TIMESTAMPDIFF(
        SECOND,
        previous_event_time,
        event_time_utc
    ) AS inactivity_seconds
FROM previous_events
LIMIT 20;
-- Query 65 — Compare inactivity thresholds
WITH previous_events AS (
    SELECT
        event_time_utc,
        LAG(event_time_utc) OVER (
            PARTITION BY user_id, user_session
            ORDER BY event_time_utc, event_id
        ) AS previous_event_time
    FROM cleaned_events
),
event_gaps AS (
    SELECT
        TIMESTAMPDIFF(
            SECOND,
            previous_event_time,
            event_time_utc
        ) AS inactivity_seconds
    FROM previous_events
)
SELECT
    SUM(CASE
        WHEN inactivity_seconds IS NULL
        THEN 1 ELSE 0
    END) AS original_sessions,
    SUM(CASE
        WHEN inactivity_seconds IS NULL
          OR inactivity_seconds > 900
        THEN 1 ELSE 0
    END) AS sessions_15_min,
    SUM(CASE
        WHEN inactivity_seconds IS NULL
          OR inactivity_seconds > 1800
        THEN 1 ELSE 0
    END) AS sessions_30_min,
    SUM(CASE
        WHEN inactivity_seconds IS NULL
          OR inactivity_seconds > 3600
        THEN 1 ELSE 0
    END) AS sessions_60_min
FROM event_gaps;
-- Query 66 — Create reconstructed event table
CREATE TABLE sessionized_events AS
WITH previous_events AS (
    SELECT
        c.*,
        LAG(event_time_utc) OVER (
            PARTITION BY user_id, user_session
            ORDER BY event_time_utc, event_id
        ) AS previous_event_time
    FROM cleaned_events AS c
),
session_flags AS (
    SELECT
        p.*,
        TIMESTAMPDIFF(
            SECOND,
            previous_event_time,
            event_time_utc
        ) AS inactivity_seconds,
        CASE
            WHEN previous_event_time IS NULL
                THEN 1
            WHEN TIMESTAMPDIFF(
                SECOND,
                previous_event_time,
                event_time_utc
            ) > 1800
                THEN 1
            ELSE 0
        END AS new_session_flag
    FROM previous_events AS p
)
SELECT
    s.*,
    SUM(new_session_flag) OVER (
        PARTITION BY user_id, user_session
        ORDER BY event_time_utc, event_id
        ROWS BETWEEN UNBOUNDED PRECEDING
                 AND CURRENT ROW
    ) AS session_number
FROM session_flags AS s;
-- Query 67 — Create indexes
ALTER TABLE sessionized_events
ADD PRIMARY KEY (event_id),
ADD INDEX idx_session_sequence (
    user_id,
    user_session,
    session_number,
    event_time_utc
);
-- Query 68 — Validate session reconstruction
SELECT
    COUNT(*) AS total_events,
    COUNT(DISTINCT user_id)
        AS active_users,
    COUNT(DISTINCT user_id, user_session)
        AS original_sessions,
    COUNT(DISTINCT
        user_id,
        user_session,
        session_number
    ) AS reconstructed_sessions,
    SUM(new_session_flag)
        AS total_session_starts,
    SUM(CASE
        WHEN event_type = 'purchase'
        THEN 1 ELSE 0
    END) AS purchase_events,
    SUM(CASE
        WHEN event_type = 'purchase'
        THEN price ELSE 0
    END) AS purchase_value
FROM sessionized_events;
-- Step 6.15 — Create reconstructed session summary
-- Query 69 — Build the new analytical session table
CREATE TABLE reconstructed_session_summary AS
SELECT
    user_id,
    user_session,
    session_number,
    MIN(event_time_utc) AS session_start,
    MAX(event_time_utc) AS session_end,
    TIMESTAMPDIFF(
        SECOND,
        MIN(event_time_utc),
        MAX(event_time_utc)
    ) AS session_duration_seconds,
    COUNT(*) AS total_events,
    SUM(event_type = 'view')
        AS view_events,
    SUM(event_type = 'cart')
        AS cart_events,
    SUM(event_type = 'remove_from_cart')
        AS remove_events,
    SUM(event_type = 'purchase')
        AS purchase_events,
    COUNT(DISTINCT product_id)
        AS unique_products,
    MAX(event_type = 'view')
        AS has_view,
    MAX(event_type = 'cart')
        AS has_cart,
    MAX(event_type = 'purchase')
        AS has_purchase,
    SUM(CASE
        WHEN event_type = 'purchase'
        THEN price ELSE 0
    END) AS purchase_value
FROM sessionized_events
GROUP BY
    user_id,
    user_session,
    session_number;

ALTER TABLE reconstructed_session_summary
ADD PRIMARY KEY (
    user_id,
    user_session,
    session_number
);
-- Query 70 — Compare original and reconstructed sessions
SELECT
    'Original sessions' AS session_definition,
    COUNT(*) AS total_sessions,
    SUM(has_purchase) AS purchasing_sessions,
    ROUND(
        SUM(has_purchase) * 100.0 /
        COUNT(*), 2
    ) AS conversion_rate,
    ROUND(
        AVG(session_duration_seconds) / 60,
        2
    ) AS avg_duration_minutes,
    MAX(session_duration_seconds)
        AS max_duration_seconds,
    ROUND(AVG(total_events), 2)
        AS avg_events,
    SUM(purchase_value)
        AS purchase_value
FROM session_summary
UNION ALL
SELECT
    'Reconstructed sessions',
    COUNT(*),
    SUM(has_purchase),
    ROUND(
        SUM(has_purchase) * 100.0 /
        COUNT(*), 2
    ),
    ROUND(
        AVG(session_duration_seconds) / 60,
        2
    ),
    MAX(session_duration_seconds),
    ROUND(AVG(total_events), 2),
    SUM(purchase_value)
FROM reconstructed_session_summary;
-- Query 71 — Recalculate customer engagement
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
FROM reconstructed_session_summary
GROUP BY has_purchase;
-- Step 6.16 — Build the order proxy table
-- Query 72 — Create estimated orders
CREATE TABLE estimated_orders AS
SELECT
    user_id,
    user_session,
    session_number,
    event_time_utc AS order_timestamp,
    COUNT(*) AS purchase_event_count,
    COUNT(DISTINCT product_id)
        AS distinct_products,
    SUM(price) AS order_value
FROM sessionized_events
WHERE event_type = 'purchase'
GROUP BY
    user_id,
    user_session,
    session_number,
    event_time_utc;
    
ALTER TABLE estimated_orders
ADD PRIMARY KEY (
    user_id,
    user_session,
    session_number,
    order_timestamp
);
-- Query 73 — Validate estimated orders
SELECT
    COUNT(*) AS estimated_orders,
    COUNT(DISTINCT user_id)
        AS purchasing_users,
    SUM(purchase_event_count)
        AS purchase_events,
    SUM(order_value)
        AS total_purchase_value,
    ROUND(AVG(order_value), 2)
        AS estimated_aov,
    ROUND(AVG(purchase_event_count), 2)
        AS avg_purchase_events_per_order,
    ROUND(AVG(distinct_products), 2)
        AS avg_distinct_products_per_order
FROM estimated_orders;
-- Step 6.17 — Build the ordered conversion funnel
-- Query 74 — Create ordered session funnel table
CREATE TABLE ordered_session_funnel AS
WITH first_views AS (
    SELECT
        user_id,
        user_session,
        session_number,
        MIN(event_time_utc) AS first_view_time
    FROM sessionized_events
    WHERE event_type = 'view'
    GROUP BY
        user_id,
        user_session,
        session_number
),
qualifying_carts AS (
    SELECT
        v.user_id,
        v.user_session,
        v.session_number,
        MIN(e.event_time_utc) AS first_cart_time
    FROM first_views AS v
    INNER JOIN sessionized_events AS e
        ON v.user_id = e.user_id
        AND v.user_session = e.user_session
        AND v.session_number = e.session_number
    WHERE e.event_type = 'cart'
      AND e.event_time_utc > v.first_view_time
    GROUP BY
        v.user_id,
        v.user_session,
        v.session_number
),
qualifying_purchases AS (
    SELECT
        c.user_id,
        c.user_session,
        c.session_number,
        MIN(e.event_time_utc)
            AS first_purchase_time
    FROM qualifying_carts AS c
    INNER JOIN sessionized_events AS e
        ON c.user_id = e.user_id
        AND c.user_session = e.user_session
        AND c.session_number = e.session_number
    WHERE e.event_type = 'purchase'
      AND e.event_time_utc > c.first_cart_time
    GROUP BY
        c.user_id,
        c.user_session,
        c.session_number
)
SELECT
    s.user_id,
    s.user_session,
    s.session_number,
    v.first_view_time,
    c.first_cart_time,
    p.first_purchase_time,
    CASE WHEN v.first_view_time IS NOT NULL
        THEN 1 ELSE 0
    END AS reached_view,
    CASE WHEN c.first_cart_time IS NOT NULL
        THEN 1 ELSE 0
    END AS reached_cart,
    CASE WHEN p.first_purchase_time IS NOT NULL
        THEN 1 ELSE 0
    END AS reached_purchase
FROM reconstructed_session_summary AS s
LEFT JOIN first_views AS v
    ON s.user_id = v.user_id
    AND s.user_session = v.user_session
    AND s.session_number = v.session_number
LEFT JOIN qualifying_carts AS c
    ON s.user_id = c.user_id
    AND s.user_session = c.user_session
    AND s.session_number = c.session_number
LEFT JOIN qualifying_purchases AS p
    ON s.user_id = p.user_id
    AND s.user_session = p.user_session
    AND s.session_number = p.session_number;
-- Query 75 — Validate ordered funnel
SELECT
    COUNT(*) AS total_sessions,
    SUM(reached_view)
        AS view_sessions,
    SUM(reached_cart)
        AS ordered_cart_sessions,
    SUM(reached_purchase)
        AS ordered_purchase_sessions,
    SUM(CASE
        WHEN reached_cart > reached_view
          OR reached_purchase > reached_cart
        THEN 1 ELSE 0
    END) AS invalid_funnel_records
FROM ordered_session_funnel;
-- Query 76 — Calculate ordered funnel conversion and drop-offs
WITH funnel_counts AS (
    SELECT
        COUNT(*) AS total_sessions,
        SUM(reached_view) AS view_sessions,
        SUM(reached_cart) AS cart_sessions,
        SUM(reached_purchase) AS purchase_sessions

    FROM ordered_session_funnel
)
SELECT
    total_sessions,
    view_sessions,
    cart_sessions,
    purchase_sessions,
    ROUND(
        view_sessions * 100.0 /
        NULLIF(total_sessions, 0), 2
    ) AS session_to_view_rate,
    ROUND(
        cart_sessions * 100.0 /
        NULLIF(view_sessions, 0), 2
    ) AS view_to_cart_rate,
    ROUND(
        purchase_sessions * 100.0 /
        NULLIF(cart_sessions, 0), 2
    ) AS cart_to_purchase_rate,
    ROUND(
        purchase_sessions * 100.0 /
        NULLIF(view_sessions, 0), 2
    ) AS view_to_purchase_rate,
    view_sessions - cart_sessions
        AS view_to_cart_dropoff,
    cart_sessions - purchase_sessions
        AS cart_to_purchase_dropoff
FROM funnel_counts;
-- Query 77 — Measure reconstructed cart-session non-purchase rate
SELECT
    SUM(has_cart) AS cart_sessions,
    SUM(CASE
        WHEN has_cart = 1
         AND has_purchase = 1
        THEN 1 ELSE 0
    END) AS cart_with_purchase,
    SUM(CASE
        WHEN has_cart = 1
         AND has_purchase = 0
        THEN 1 ELSE 0
    END) AS cart_without_purchase,
    ROUND(
        SUM(CASE
            WHEN has_cart = 1
             AND has_purchase = 0
            THEN 1 ELSE 0
        END) * 100.0 /
        NULLIF(SUM(has_cart), 0),
        2
    ) AS cart_non_purchase_rate
FROM reconstructed_session_summary;
-- 