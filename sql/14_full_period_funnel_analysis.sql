use swiftcart_product_analytics;
-- Query 178 — Check analytical indexes
SHOW INDEX FROM sessionized_events_full;
-- Query 179 — Create the funnel analysis index
ALTER TABLE sessionized_events_full
ADD INDEX idx_full_ordered_funnel (
    user_id,
    user_session,
    session_number,
    event_type,
    event_time_utc
);
-- Query 180 — Create the full ordered session funnel
CREATE TABLE ordered_session_funnel_full AS
WITH first_views AS (
    SELECT
        user_id,
        user_session,
        session_number,
        MIN(event_time_utc)
            AS first_view_time
    FROM sessionized_events_full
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
        MIN(e.event_time_utc)
            AS first_cart_time
    FROM first_views AS v
    INNER JOIN sessionized_events_full AS e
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
    INNER JOIN sessionized_events_full AS e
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
    s.session_start,
    v.first_view_time,
    c.first_cart_time,
    p.first_purchase_time,
    CASE
        WHEN v.first_view_time IS NOT NULL
        THEN 1 ELSE 0
    END AS reached_view,
    CASE
        WHEN c.first_cart_time IS NOT NULL
        THEN 1 ELSE 0
    END AS reached_cart,
    CASE
        WHEN p.first_purchase_time IS NOT NULL
        THEN 1 ELSE 0
    END AS reached_purchase
FROM reconstructed_session_summary_full AS s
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
-- Query 181 — Add primary key and reporting index
ALTER TABLE ordered_session_funnel_full
ADD PRIMARY KEY (
    user_id,
    user_session,
    session_number
),
ADD INDEX idx_full_funnel_month (
    session_start
);
-- Query 182 — Validate the ordered funnel
SELECT
    COUNT(*) AS total_sessions,
    SUM(reached_view)
        AS view_sessions,
    SUM(reached_cart)
        AS ordered_cart_sessions,
    SUM(reached_purchase)
        AS ordered_purchase_sessions,
    SUM(
        CASE
            WHEN reached_cart > reached_view
              OR reached_purchase > reached_cart
            THEN 1 ELSE 0
        END
    ) AS invalid_funnel_records,
    SUM(
        CASE
            WHEN reached_cart = 1
             AND (
                 first_view_time IS NULL
                 OR first_cart_time IS NULL
                 OR first_cart_time <= first_view_time
             )
            THEN 1
            WHEN reached_purchase = 1
             AND (
                 first_purchase_time IS NULL
                 OR first_purchase_time <= first_cart_time
             )
            THEN 1
            ELSE 0
        END
    ) AS invalid_event_sequences
FROM ordered_session_funnel_full;
-- 9.2. Full-period funnel conversion and drop-off
-- Query 183 — Calculate overall funnel conversion
WITH funnel_counts AS (
    SELECT
        COUNT(*) AS total_sessions,
        SUM(reached_view) AS view_sessions,
        SUM(reached_cart) AS cart_sessions,
        SUM(reached_purchase) AS purchase_sessions
    FROM ordered_session_funnel_full
)
SELECT
    total_sessions,
    view_sessions,
    cart_sessions,
    purchase_sessions,
    ROUND(
        view_sessions * 100.0 /
        NULLIF(total_sessions, 0),
        4
    ) AS session_to_view_rate,
    ROUND(
        cart_sessions * 100.0 /
        NULLIF(view_sessions, 0),
        4
    ) AS view_to_cart_rate,
    ROUND(
        purchase_sessions * 100.0 /
        NULLIF(cart_sessions, 0),
        4
    ) AS cart_to_purchase_rate,
    ROUND(
        purchase_sessions * 100.0 /
        NULLIF(view_sessions, 0),
        4
    ) AS view_to_purchase_rate,
    view_sessions - cart_sessions
        AS view_to_cart_dropoff,

    cart_sessions - purchase_sessions
        AS cart_to_purchase_dropoff
FROM funnel_counts;
-- Query 184 — Monthly ordered funnel counts
SELECT
    DATE_FORMAT(
        session_start,
        '%Y-%m'
    ) AS session_month,
    COUNT(*) AS total_sessions,
    SUM(reached_view)
        AS view_sessions,
    SUM(reached_cart)
        AS ordered_cart_sessions,
    SUM(reached_purchase)
        AS ordered_purchase_sessions
FROM ordered_session_funnel_full
GROUP BY session_month
ORDER BY session_month;
-- Query 185 — Monthly funnel conversion rates
SELECT
    DATE_FORMAT(
        session_start,
        '%Y-%m'
    ) AS session_month,
    ROUND(
        SUM(reached_view) * 100.0 /
        COUNT(*),
        4
    ) AS session_to_view_rate,
    ROUND(
        SUM(reached_cart) * 100.0 /
        NULLIF(SUM(reached_view), 0),
        4
    ) AS view_to_cart_rate,
    ROUND(
        SUM(reached_purchase) * 100.0 /
        NULLIF(SUM(reached_cart), 0),
        4
    ) AS cart_to_purchase_rate,
    ROUND(
        SUM(reached_purchase) * 100.0 /
        NULLIF(SUM(reached_view), 0),
        4
    ) AS view_to_purchase_rate,
    ROUND(
        SUM(reached_purchase) * 100.0 /
        COUNT(*),
        4
    ) AS complete_funnel_rate
FROM ordered_session_funnel_full
GROUP BY session_month
ORDER BY session_month;
-- Query 186 — Monthly funnel drop-off analysis
SELECT
    DATE_FORMAT(
        session_start,
        '%Y-%m'
    ) AS session_month,
    COUNT(*) - SUM(reached_view)
        AS session_to_view_dropoff,
    SUM(reached_view) - SUM(reached_cart)
        AS view_to_cart_dropoff,
    SUM(reached_cart) - SUM(reached_purchase)
        AS cart_to_purchase_dropoff,
    ROUND(
        (
            SUM(reached_view) -
            SUM(reached_cart)
        ) * 100.0 /
        NULLIF(SUM(reached_view), 0),
        4
    ) AS view_to_cart_dropoff_rate,
    ROUND(
        (
            SUM(reached_cart) -
            SUM(reached_purchase)
        ) * 100.0 /
        NULLIF(SUM(reached_cart), 0),
        4
    ) AS cart_to_purchase_dropoff_rate
FROM ordered_session_funnel_full
GROUP BY session_month
ORDER BY session_month;
-- 9.3. Monthly conversion root cause analysis
-- Query 187 — Month-over-month funnel conversion changes
WITH monthly_funnel AS (
    SELECT
        DATE_FORMAT(
            session_start,
            '%Y-%m'
        ) AS session_month,
        COUNT(*) AS total_sessions,
        SUM(reached_view) * 100.0 /
            COUNT(*)
            AS session_to_view_rate,
        SUM(reached_cart) * 100.0 /
            NULLIF(SUM(reached_view), 0)
            AS view_to_cart_rate,
        SUM(reached_purchase) * 100.0 /
            NULLIF(SUM(reached_cart), 0)
            AS cart_to_purchase_rate,
        SUM(reached_purchase) * 100.0 /
            COUNT(*)
            AS complete_funnel_rate
    FROM ordered_session_funnel_full
    GROUP BY session_month
),
previous_month AS (
    SELECT
        *,
        LAG(session_to_view_rate) OVER (
            ORDER BY session_month
        ) AS previous_view_rate,
        LAG(view_to_cart_rate) OVER (
            ORDER BY session_month
        ) AS previous_cart_rate,
        LAG(cart_to_purchase_rate) OVER (
            ORDER BY session_month
        ) AS previous_purchase_rate,
        LAG(complete_funnel_rate) OVER (
            ORDER BY session_month
        ) AS previous_complete_rate
    FROM monthly_funnel
)
SELECT
    session_month,
    ROUND(session_to_view_rate, 4)
        AS session_to_view_rate,
    ROUND(
        session_to_view_rate -
        previous_view_rate,
        4
    ) AS view_rate_change_pp,
    ROUND(view_to_cart_rate, 4)
        AS view_to_cart_rate,
    ROUND(
        view_to_cart_rate -
        previous_cart_rate,
        4
    ) AS cart_rate_change_pp,
    ROUND(cart_to_purchase_rate, 4)
        AS cart_to_purchase_rate,
    ROUND(
        cart_to_purchase_rate -
        previous_purchase_rate,
        4
    ) AS purchase_rate_change_pp,
    ROUND(complete_funnel_rate, 4)
        AS complete_funnel_rate,
    ROUND(
        complete_funnel_rate -
        previous_complete_rate,
        4
    ) AS complete_rate_change_pp
FROM previous_month
ORDER BY session_month;
-- Query 188 — Monthly cart non-purchase analysis
SELECT
    DATE_FORMAT(
        session_start,
        '%Y-%m'
    ) AS session_month,
    SUM(has_cart)
        AS cart_sessions,
    SUM(
        has_cart = 1
        AND has_purchase = 1
    ) AS cart_with_purchase,
    SUM(
        has_cart = 1
        AND has_purchase = 0
    ) AS cart_without_purchase,
    ROUND(
        SUM(
            has_cart = 1
            AND has_purchase = 0
        ) * 100.0 /
        NULLIF(SUM(has_cart), 0),
        4
    ) AS cart_non_purchase_rate
FROM reconstructed_session_summary_full
GROUP BY session_month
ORDER BY session_month;
-- Query 189 — Purchasing sessions outside the strict funnel
SELECT
    DATE_FORMAT(
        s.session_start,
        '%Y-%m'
    ) AS session_month,
    SUM(s.has_purchase)
        AS total_purchasing_sessions,
    SUM(f.reached_purchase)
        AS strict_funnel_purchasing_sessions,
    SUM(
        s.has_purchase = 1
        AND f.reached_purchase = 0
    ) AS purchases_outside_strict_funnel,
    ROUND(
        SUM(
            s.has_purchase = 1
            AND f.reached_purchase = 0
        ) * 100.0 /
        NULLIF(SUM(s.has_purchase), 0),
        4
    ) AS outside_funnel_percentage
FROM reconstructed_session_summary_full AS s
INNER JOIN ordered_session_funnel_full AS f
    ON s.user_id = f.user_id
   AND s.user_session = f.user_session
   AND s.session_number = f.session_number
GROUP BY session_month
ORDER BY session_month;
-- 9.4. Full-period same-product funnel
-- Query 190 — Create same-product funnel index
ALTER TABLE sessionized_events_full
ADD INDEX idx_full_product_funnel (
    user_id,
    user_session,
    session_number,
    product_id,
    event_type,
    event_time_utc
);
-- Query 191 — Create full same-product funnel table
CREATE TABLE same_product_funnel_full AS
WITH first_views AS (
    SELECT
        user_id,
        user_session,
        session_number,
        product_id,
        MIN(event_time_utc)
            AS first_view_time
    FROM sessionized_events_full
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
        MIN(e.event_time_utc)
            AS first_cart_time
    FROM first_views AS v
    INNER JOIN sessionized_events_full AS e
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
        MIN(e.event_time_utc)
            AS first_purchase_time
    FROM qualifying_carts AS c
    INNER JOIN sessionized_events_full AS e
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
    s.session_start,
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
INNER JOIN reconstructed_session_summary_full AS s
    ON v.user_id = s.user_id
   AND v.user_session = s.user_session
   AND v.session_number = s.session_number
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
-- Query 192 — Add same-product funnel indexes
ALTER TABLE same_product_funnel_full
ADD PRIMARY KEY (
    user_id,
    user_session,
    session_number,
    product_id
),
ADD INDEX idx_full_product_funnel_month (
    session_start
),
ADD INDEX idx_full_product_analysis (
    product_id
);
-- Query 193 — Validate the same-product funnel
SELECT
    COUNT(*) AS viewed_product_session_pairs,
    SUM(reached_cart)
        AS carted_product_session_pairs,
    SUM(reached_purchase)
        AS purchased_product_session_pairs,
    SUM(
        reached_cart > reached_view
        OR reached_purchase > reached_cart
    ) AS invalid_funnel_records
FROM same_product_funnel_full;
-- Query 194 — Monthly same-product conversion rates
SELECT
    DATE_FORMAT(
        session_start,
        '%Y-%m'
    ) AS session_month,
    COUNT(*) AS viewed_pairs,
    SUM(reached_cart)
        AS carted_pairs,
    SUM(reached_purchase)
        AS purchased_pairs,
    ROUND(
        SUM(reached_cart) * 100.0 /
        COUNT(*),
        4
    ) AS view_to_cart_rate,
    ROUND(
        SUM(reached_purchase) * 100.0 /
        NULLIF(SUM(reached_cart), 0),
        4
    ) AS cart_to_purchase_rate,
    ROUND(
        SUM(reached_purchase) * 100.0 /
        COUNT(*),
        4
    ) AS view_to_purchase_rate
FROM same_product_funnel_full
GROUP BY session_month
ORDER BY session_month;
-- Query 195 — Compare session-level and same-product funnels
WITH product_session_funnel AS (
    SELECT
        user_id,
        user_session,
        session_number,
        MAX(reached_view)
            AS reached_view,
        MAX(reached_cart)
            AS reached_cart,
        MAX(reached_purchase)
            AS reached_purchase
    FROM same_product_funnel_full
    GROUP BY
        user_id,
        user_session,
        session_number
)
SELECT
    DATE_FORMAT(
        f.session_start,
        '%Y-%m'
    ) AS session_month,
    SUM(f.reached_view)
        AS view_sessions,
    SUM(f.reached_cart)
        AS session_level_cart_sessions,
    SUM(COALESCE(p.reached_cart, 0))
        AS same_product_cart_sessions,
    SUM(f.reached_purchase)
        AS session_level_purchase_sessions,
    SUM(COALESCE(p.reached_purchase, 0))
        AS same_product_purchase_sessions,
    SUM(f.reached_purchase) -
    SUM(COALESCE(p.reached_purchase, 0))
        AS purchase_session_difference,
    ROUND(
        (
            SUM(f.reached_purchase) -
            SUM(COALESCE(p.reached_purchase, 0))
        ) * 100.0 /
        NULLIF(SUM(f.reached_purchase), 0),
        4
    ) AS outside_same_product_funnel_pct
FROM ordered_session_funnel_full AS f
LEFT JOIN product_session_funnel AS p
    ON f.user_id = p.user_id
   AND f.user_session = p.user_session
   AND f.session_number = p.session_number
GROUP BY session_month
ORDER BY session_month;
-- 9.5. Timestamp precision sensitivity
-- Query 196 — Compare strict and permissive funnels
WITH first_views AS (
    SELECT
        user_id,
        user_session,
        session_number,
        first_view_time
    FROM ordered_session_funnel_full
    WHERE reached_view = 1
),
qualifying_carts AS (
    SELECT
        v.user_id,
        v.user_session,
        v.session_number,
        MIN(e.event_time_utc)
            AS first_cart_time
    FROM first_views AS v
    INNER JOIN sessionized_events_full AS e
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
        MIN(e.event_time_utc)
            AS first_purchase_time
    FROM qualifying_carts AS c
    INNER JOIN sessionized_events_full AS e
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
    'Strict funnel' AS funnel_definition,
    SUM(reached_view) AS view_sessions,
    SUM(reached_cart) AS cart_sessions,
    SUM(reached_purchase) AS purchase_sessions
FROM ordered_session_funnel_full
UNION ALL
SELECT
    'Permissive funnel',
    (SELECT COUNT(*) FROM first_views),
    (SELECT COUNT(*) FROM qualifying_carts),
    (SELECT COUNT(*) FROM qualifying_purchases);
-- 9.6. Customer conversion time analysis
-- Query 197 — Monthly conversion time
SELECT
    DATE_FORMAT(
        session_start,
        '%Y-%m'
    ) AS session_month,
    COUNT(*) AS completed_funnel_sessions,
    ROUND(
        AVG(
            TIMESTAMPDIFF(
                SECOND,
                first_view_time,
                first_cart_time
            )
        ) / 60,
        2
    ) AS avg_view_to_cart_minutes,
    ROUND(
        AVG(
            TIMESTAMPDIFF(
                SECOND,
                first_cart_time,
                first_purchase_time
            )
        ) / 60,
        2
    ) AS avg_cart_to_purchase_minutes,
    ROUND(
        AVG(
            TIMESTAMPDIFF(
                SECOND,
                first_view_time,
                first_purchase_time
            )
        ) / 60,
        2
    ) AS avg_view_to_purchase_minutes
FROM ordered_session_funnel_full
WHERE reached_purchase = 1
GROUP BY session_month
ORDER BY session_month;
-- Query 198 — Full-period conversion time distribution
WITH conversion_times AS (
    SELECT
        TIMESTAMPDIFF(
            SECOND,
            first_view_time,
            first_purchase_time
        ) AS conversion_seconds
    FROM ordered_session_funnel_full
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
        4
    ) AS session_percentage
FROM classified_sessions
GROUP BY conversion_bucket
ORDER BY conversion_bucket;
-- 9.7. Duplicate-event sensitivity analysis
-- Query 199 — Full-period potential duplicate events
WITH ranked_events AS (
    SELECT
        event_type,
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
    FROM cleaned_events_full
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
        COUNT(*),
        4
    ) AS potential_excess_percentage
FROM ranked_events
GROUP BY event_type
ORDER BY original_events DESC;
-- Query 200 — Purchase value sensitivity to potential duplicates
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
    FROM cleaned_events_full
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
    SUM(
        CASE
            WHEN row_num = 1
            THEN price ELSE 0
        END
    ) AS deduplicated_purchase_value,
    SUM(
        CASE
            WHEN row_num > 1
            THEN price ELSE 0
        END
    ) AS purchase_value_difference,
    ROUND(
        SUM(
            CASE
                WHEN row_num > 1
                THEN price ELSE 0
            END
        ) * 100.0 /
        NULLIF(SUM(price), 0),
        4
    ) AS purchase_value_difference_pct
FROM ranked_purchases;