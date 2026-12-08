-- Query 1 — Select the database
USE swiftcart_product_analytics;
-- Basic data profiling
-- Query 2 — Verify total records
SELECT COUNT(*) AS total_records
FROM raw_events;
-- Query 3 — Preview the dataset
SELECT *
FROM raw_events
LIMIT 10;
-- Query 4 — Dataset overview
SELECT
    COUNT(*) AS total_events,
    COUNT(DISTINCT user_id) AS unique_users,
    COUNT(DISTINCT product_id) AS unique_products,
    COUNT(DISTINCT user_session) AS unique_sessions,
    COUNT(DISTINCT category_id) AS unique_categories,
    COUNT(DISTINCT brand) AS unique_brands,
    MIN(event_time_raw) AS first_event,
    MAX(event_time_raw) AS last_event
FROM raw_events;
-- Query 5 — Event distribution
SELECT
    event_type,
    COUNT(*) AS total_events,
    ROUND(
        COUNT(*) * 100.0 /
        (SELECT COUNT(*) FROM raw_events),
        2
    ) AS event_percentage
FROM raw_events
GROUP BY event_type
ORDER BY total_events DESC;
-- Missing values analysis
-- Query 6 — Check missing values in every business column
SELECT
    COUNT(*) AS total_records,
    SUM(CASE WHEN event_time_raw IS NULL
        OR TRIM(event_time_raw) = ''
        THEN 1 ELSE 0 END) AS missing_event_time,
    SUM(CASE WHEN event_type IS NULL
        OR TRIM(event_type) = ''
        THEN 1 ELSE 0 END) AS missing_event_type,
    SUM(CASE WHEN product_id IS NULL
        THEN 1 ELSE 0 END) AS missing_product_id,
    SUM(CASE WHEN category_id IS NULL
        THEN 1 ELSE 0 END) AS missing_category_id,
    SUM(CASE WHEN category_code IS NULL
        OR TRIM(category_code) = ''
        THEN 1 ELSE 0 END) AS missing_category_code,
    SUM(CASE WHEN brand IS NULL
        OR TRIM(brand) = ''
        THEN 1 ELSE 0 END) AS missing_brand,
    SUM(CASE WHEN price IS NULL
        THEN 1 ELSE 0 END) AS missing_price,
    SUM(CASE WHEN user_id IS NULL
        THEN 1 ELSE 0 END) AS missing_user_id,
    SUM(CASE WHEN user_session IS NULL
        OR TRIM(user_session) = ''
        THEN 1 ELSE 0 END) AS missing_user_session
FROM raw_events;
-- Query 7 — Missing value percentages
SELECT
    ROUND(
        SUM(CASE WHEN category_code IS NULL
            OR TRIM(category_code) = ''
            THEN 1 ELSE 0 END) * 100.0 / COUNT(*),
        2
    ) AS missing_category_pct,
    ROUND(
        SUM(CASE WHEN brand IS NULL
            OR TRIM(brand) = ''
            THEN 1 ELSE 0 END) * 100.0 / COUNT(*),
        2
    ) AS missing_brand_pct,
    ROUND(
        SUM(CASE WHEN user_session IS NULL
            OR TRIM(user_session) = ''
            THEN 1 ELSE 0 END) * 100.0 / COUNT(*),
        2
    ) AS missing_session_pct
FROM raw_events;
-- Duplicate event detection
-- Query 8 — Identify potentially duplicate events
SELECT
    event_time_raw,
    event_type,
    product_id,
    category_id,
    category_code,
    brand,
    price,
    user_id,
    user_session,
    COUNT(*) AS occurrence_count
FROM raw_events
GROUP BY
    event_time_raw,
    event_type,
    product_id,
    category_id,
    category_code,
    brand,
    price,
    user_id,
    user_session
HAVING COUNT(*) > 1
ORDER BY occurrence_count DESC
LIMIT 20;
-- Query 9 — Count potentially duplicate records
WITH duplicate_groups AS (
    SELECT
        COUNT(*) AS occurrence_count
    FROM raw_events
    GROUP BY
        event_time_raw,
        event_type,
        product_id,
        category_id,
        category_code,
        brand,
        price,
        user_id,
        user_session
    HAVING COUNT(*) > 1
)

SELECT
    COUNT(*) AS duplicate_groups,
    COALESCE(SUM(occurrence_count), 0)
        AS records_in_duplicate_groups,
    COALESCE(SUM(occurrence_count - 1), 0)
        AS potential_excess_records
FROM duplicate_groups;
-- Validate event types
-- Query 10 — Check invalid event types
SELECT
    event_type,
    COUNT(*) AS total_records
FROM raw_events
WHERE event_type IS NULL
   OR event_type NOT IN (
       'view',
       'cart',
       'remove_from_cart',
       'purchase'
   )
GROUP BY event_type;
-- Price validation
-- Query 11 — Price statistics
SELECT
    MIN(price) AS minimum_price,
    MAX(price) AS maximum_price,
    ROUND(AVG(price), 2) AS average_price,
    SUM(CASE WHEN price < 0
        THEN 1 ELSE 0 END) AS negative_prices,
    SUM(CASE WHEN price = 0
        THEN 1 ELSE 0 END) AS zero_prices,
    SUM(CASE WHEN price IS NULL
        THEN 1 ELSE 0 END) AS missing_prices
FROM raw_events;
-- Query 12 — Investigate negative and zero prices
SELECT
    event_type,
    COUNT(*) AS total_records,
    MIN(price) AS minimum_price,
    MAX(price) AS maximum_price
FROM raw_events
WHERE price <= 0
GROUP BY event_type;
-- Query 13 — Inspect the affected records
SELECT *
FROM raw_events
WHERE price <= 0
ORDER BY price
LIMIT 20;
-- 	Timestamp validation
-- Query 14 — Preview timestamp conversion
SELECT
    event_time_raw,
    STR_TO_DATE(
        LEFT(event_time_raw, 19),
        '%Y-%m-%d %H:%i:%s'
    ) AS event_time_utc
FROM raw_events
LIMIT 10;
-- Query 15 — Check timestamp format
SELECT
    COUNT(*) AS invalid_timestamp_format
FROM raw_events
WHERE event_time_raw IS NULL
   OR event_time_raw NOT REGEXP
   '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} UTC$';
-- Query 16 — Check source file date coverage
SELECT
    source_file,
    MIN(event_time_raw) AS first_event,
    MAX(event_time_raw) AS last_event,
    COUNT(*) AS total_events
FROM raw_events
GROUP BY source_file;
-- Customer and session integrity
-- Query 17 — Check whether a session belongs to multiple users
SELECT
    user_session,
    COUNT(DISTINCT user_id) AS unique_users,
    COUNT(*) AS total_events
FROM raw_events
WHERE user_session IS NOT NULL
  AND TRIM(user_session) <> ''
GROUP BY user_session
HAVING COUNT(DISTINCT user_id) > 1
ORDER BY unique_users DESC
LIMIT 20;
-- Query 18 — Count affected sessions
WITH invalid_sessions AS (
    SELECT user_session
    FROM raw_events
    WHERE user_session IS NOT NULL
      AND TRIM(user_session) <> ''
    GROUP BY user_session
    HAVING COUNT(DISTINCT user_id) > 1
)
SELECT COUNT(*) AS multi_user_sessions
FROM invalid_sessions;
-- Query 19 — Events per session
WITH session_events AS (
    SELECT
        user_id,
        user_session,
        COUNT(*) AS total_events
    FROM raw_events
    WHERE user_session IS NOT NULL
      AND TRIM(user_session) <> ''
      AND user_id IS NOT NULL
    GROUP BY user_id, user_session
)
SELECT
    COUNT(*) AS total_sessions,
    MIN(total_events) AS minimum_events,
    MAX(total_events) AS maximum_events,
    ROUND(AVG(total_events), 2)
        AS average_events_per_session
FROM session_events;
-- Data quality report
SELECT
    'Total raw records' AS quality_metric,
    COUNT(*) AS affected_records
FROM raw_events
UNION ALL
SELECT
    'Missing user ID',
    COUNT(*)
FROM raw_events
WHERE user_id IS NULL
UNION ALL
SELECT
    'Missing session ID',
    COUNT(*)
FROM raw_events
WHERE user_session IS NULL
   OR TRIM(user_session) = ''
UNION ALL
SELECT
    'Missing product ID',
    COUNT(*)
FROM raw_events
WHERE product_id IS NULL
UNION ALL
SELECT
    'Missing category code',
    COUNT(*)
FROM raw_events
WHERE category_code IS NULL
   OR TRIM(category_code) = ''
UNION ALL
SELECT
    'Missing brand',
    COUNT(*)
FROM raw_events
WHERE brand IS NULL
   OR TRIM(brand) = ''
UNION ALL
SELECT
    'Invalid event type',
    COUNT(*)
FROM raw_events
WHERE event_type IS NULL
   OR event_type NOT IN (
       'view',
       'cart',
       'remove_from_cart',
       'purchase'
   )
UNION ALL
SELECT
    'Invalid timestamp format',
    COUNT(*)
FROM raw_events
WHERE event_time_raw IS NULL
   OR event_time_raw NOT REGEXP
   '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} UTC$'
UNION ALL
SELECT
    'Negative price',
    COUNT(*)
FROM raw_events
WHERE price < 0
UNION ALL
SELECT
    'Zero price',
    COUNT(*)
FROM raw_events
WHERE price = 0
UNION ALL
SELECT
    'Missing price',
    COUNT(*)
FROM raw_events
WHERE price IS NULL;