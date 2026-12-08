use swiftcart_product_analytics;
-- Query 78 — Create a same-product funnel index
ALTER TABLE sessionized_events
ADD INDEX idx_product_funnel (
    user_id,
    user_session,
    session_number,
    product_id,
    event_type,
    event_time_utc
);
-- Query 79 — Create the same-product funnel table
CREATE TABLE same_product_funnel AS
WITH first_views AS (
    SELECT
        user_id,
        user_session,
        session_number,
        product_id,
        MIN(event_time_utc) AS first_view_time
    FROM sessionized_events
    WHERE event_type = 'view'
    GROUP BY
        user_id,
        user_session,
        session_number,
        product_id
),
qualifying_carts AS (
    SELECT
        v.user_id,
        v.user_session,
        v.session_number,
        v.product_id,
        MIN(e.event_time_utc) AS first_cart_time
    FROM first_views AS v
    INNER JOIN sessionized_events AS e
        ON v.user_id = e.user_id
        AND v.user_session = e.user_session
        AND v.session_number = e.session_number
        AND v.product_id = e.product_id
    WHERE e.event_type = 'cart'
      AND e.event_time_utc > v.first_view_time
    GROUP BY
        v.user_id,
        v.user_session,
        v.session_number,
        v.product_id
),
qualifying_purchases AS (
    SELECT
        c.user_id,
        c.user_session,
        c.session_number,
        c.product_id,
        MIN(e.event_time_utc) AS first_purchase_time
    FROM qualifying_carts AS c
    INNER JOIN sessionized_events AS e
        ON c.user_id = e.user_id
        AND c.user_session = e.user_session
        AND c.session_number = e.session_number
        AND c.product_id = e.product_id
    WHERE e.event_type = 'purchase'
      AND e.event_time_utc > c.first_cart_time
    GROUP BY
        c.user_id,
        c.user_session,
        c.session_number,
        c.product_id
)
SELECT
    v.user_id,
    v.user_session,
    v.session_number,
    v.product_id,
    v.first_view_time,
    c.first_cart_time,
    p.first_purchase_time,
    1 AS reached_view,
    CASE
        WHEN c.first_cart_time IS NOT NULL
        THEN 1 ELSE 0
    END AS reached_cart,
    CASE
        WHEN p.first_purchase_time IS NOT NULL
        THEN 1 ELSE 0
    END AS reached_purchase
FROM first_views AS v
LEFT JOIN qualifying_carts AS c
    ON v.user_id = c.user_id
    AND v.user_session = c.user_session
    AND v.session_number = c.session_number
    AND v.product_id = c.product_id
LEFT JOIN qualifying_purchases AS p
    ON v.user_id = p.user_id
    AND v.user_session = p.user_session
    AND v.session_number = p.session_number
    AND v.product_id = p.product_id;
-- Query 80 — Add the primary key
ALTER TABLE same_product_funnel
ADD PRIMARY KEY (
    user_id,
    user_session,
    session_number,
    product_id
);
-- Query 81 — Validate same-product funnel
SELECT
    COUNT(*) AS viewed_product_session_pairs,
    SUM(reached_cart)
        AS carted_product_session_pairs,
    SUM(reached_purchase)
        AS purchased_product_session_pairs,
    SUM(CASE
        WHEN reached_cart > reached_view
          OR reached_purchase > reached_cart
        THEN 1 ELSE 0
    END) AS invalid_funnel_records
FROM same_product_funnel;
-- Query 82 — Calculate same-product conversion rates
SELECT
    SUM(reached_view) AS viewed_pairs,
    SUM(reached_cart) AS carted_pairs,
    SUM(reached_purchase) AS purchased_pairs,
    ROUND(
        SUM(reached_cart) * 100.0 /
        NULLIF(SUM(reached_view), 0),
        2
    ) AS view_to_cart_rate,
    ROUND(
        SUM(reached_purchase) * 100.0 /
        NULLIF(SUM(reached_cart), 0),
        2
    ) AS cart_to_purchase_rate,
    ROUND(
        SUM(reached_purchase) * 100.0 /
        NULLIF(SUM(reached_view), 0),
        2
    ) AS view_to_purchase_rate
FROM same_product_funnel;
-- Query 83 — Compare session-level and same-product funnels
WITH product_funnel_sessions AS (
    SELECT
        user_id,
        user_session,
        session_number,
        MAX(reached_view) AS reached_view,
        MAX(reached_cart) AS reached_cart,
        MAX(reached_purchase) AS reached_purchase
    FROM same_product_funnel
    GROUP BY
        user_id,
        user_session,
        session_number
)
SELECT
    'Session-level funnel' AS funnel_type,
    SUM(reached_view) AS view_sessions,
    SUM(reached_cart) AS cart_sessions,
    SUM(reached_purchase) AS purchase_sessions
FROM ordered_session_funnel
UNION ALL
SELECT
    'Same-product funnel',
    SUM(reached_view),
    SUM(reached_cart),
    SUM(reached_purchase)
FROM product_funnel_sessions;
-- Step 6.24 — Timestamp-tie sensitivity analysis
-- Query 84 — Compare strict and permissive funnels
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
      AND e.event_time_utc >= v.first_view_time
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
        MIN(e.event_time_utc) AS first_purchase_time
    FROM qualifying_carts AS c
    INNER JOIN sessionized_events AS e
        ON c.user_id = e.user_id
        AND c.user_session = e.user_session
        AND c.session_number = e.session_number
    WHERE e.event_type = 'purchase'
      AND e.event_time_utc >= c.first_cart_time
    GROUP BY
        c.user_id,
        c.user_session,
        c.session_number
)
SELECT
    'Strict funnel' AS funnel_type,
    SUM(reached_view) AS view_sessions,
    SUM(reached_cart) AS cart_sessions,
    SUM(reached_purchase) AS purchase_sessions
FROM ordered_session_funnel
UNION ALL
SELECT
    'Permissive funnel',
    (SELECT COUNT(*) FROM first_views),
    (SELECT COUNT(*) FROM qualifying_carts),
    (SELECT COUNT(*) FROM qualifying_purchases);
-- Step 6.25 — Duplicate sensitivity analysis
-- Query 85 — Compare original and deduplicated event counts
WITH ranked_events AS (
    SELECT
        event_type,
        price,
        ROW_NUMBER() OVER (
            PARTITION BY
                event_time_utc,
                event_type,
                product_id,
                category_id,
                category_code,
                brand,
                price,
                user_id,
                user_session
            ORDER BY event_id
        ) AS row_num
    FROM cleaned_events
)
SELECT
    event_type,
    COUNT(*) AS original_events,
    SUM(row_num = 1)
        AS deduplicated_events,
    SUM(row_num > 1)
        AS potential_excess_events,
    ROUND(
        SUM(row_num > 1) * 100.0 /
        COUNT(*), 4
    ) AS excess_percentage
FROM ranked_events
GROUP BY event_type
ORDER BY original_events DESC;
-- Query 86 — Measure purchase value sensitivity
WITH ranked_purchases AS (
    SELECT
        price,
        ROW_NUMBER() OVER (
            PARTITION BY
                event_time_utc,
                event_type,
                product_id,
                category_id,
                category_code,
                brand,
                price,
                user_id,
                user_session
            ORDER BY event_id
        ) AS row_num
    FROM cleaned_events
    WHERE event_type = 'purchase'
)
SELECT
    COUNT(*) AS original_purchase_events,
    SUM(row_num = 1)
        AS deduplicated_purchase_events,
    SUM(row_num > 1)
        AS potential_excess_purchase_events,
    SUM(price)
        AS original_purchase_value,
    SUM(CASE
        WHEN row_num = 1
        THEN price ELSE 0
    END) AS deduplicated_purchase_value,
    SUM(CASE
        WHEN row_num > 1
        THEN price ELSE 0
    END) AS purchase_value_difference,
    ROUND(
        SUM(CASE
            WHEN row_num > 1
            THEN price ELSE 0
        END) * 100.0 /
        NULLIF(SUM(price), 0),
        4
    ) AS purchase_value_difference_pct
FROM ranked_purchases;
-- Step 6.26 — Time-to-conversion analysis
-- Query 87 — Average time between funnel stages
SELECT
    COUNT(*) AS completed_funnel_sessions,
    ROUND(
        AVG(
            TIMESTAMPDIFF(
                SECOND,
                first_view_time,
                first_cart_time
            )
        ) / 60, 2
    ) AS avg_view_to_cart_minutes,
    ROUND(
        AVG(
            TIMESTAMPDIFF(
                SECOND,
                first_cart_time,
                first_purchase_time
            )
        ) / 60, 2
    ) AS avg_cart_to_purchase_minutes,
    ROUND(
        AVG(
            TIMESTAMPDIFF(
                SECOND,
                first_view_time,
                first_purchase_time
            )
        ) / 60, 2
    ) AS avg_view_to_purchase_minutes
FROM ordered_session_funnel
WHERE reached_purchase = 1;
-- Query 88 — Conversion time distribution
WITH conversion_times AS (
    SELECT
        TIMESTAMPDIFF(
            SECOND,
            first_view_time,
            first_purchase_time
        ) AS conversion_seconds
    FROM ordered_session_funnel
    WHERE reached_purchase = 1
),
classified_sessions AS (
    SELECT
        CASE
            WHEN conversion_seconds <= 60
                THEN '01. Within 1 minute'
            WHEN conversion_seconds <= 300
                THEN '02. 1-5 minutes'
            WHEN conversion_seconds <= 600
                THEN '03. 5-10 minutes'
            WHEN conversion_seconds <= 1800
                THEN '04. 10-30 minutes'
            WHEN conversion_seconds <= 3600
                THEN '05. 30-60 minutes'
            ELSE '06. More than 60 minutes'
        END AS conversion_bucket
    FROM conversion_times
)
SELECT
    conversion_bucket,
    COUNT(*) AS converted_sessions,
    ROUND(
        COUNT(*) * 100.0 /
        SUM(COUNT(*)) OVER (),
        2
    ) AS session_percentage
FROM classified_sessions
GROUP BY conversion_bucket
ORDER BY conversion_bucket;