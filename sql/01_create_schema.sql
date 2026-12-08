CREATE DATABASE IF NOT EXISTS swiftcart_product_analytics;
USE swiftcart_product_analytics;

CREATE TABLE IF NOT EXISTS raw_events (
    event_id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
    event_time_raw VARCHAR(40),
    event_type VARCHAR(40),
    product_id BIGINT,
    category_id BIGINT,
    category_code VARCHAR(255),
    brand VARCHAR(255),
    price DECIMAL(12,2),
    user_id BIGINT,
    user_session VARCHAR(100),
    source_file VARCHAR(100),
    ingested_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    INDEX idx_raw_session (user_session),
    INDEX idx_raw_user (user_id),
    INDEX idx_raw_event_type (event_type)
);

SELECT COUNT(*) AS total_records
FROM raw_events;

SELECT
    source_file,
    COUNT(*) AS total_records
FROM raw_events
GROUP BY source_file;

SELECT
    event_type,
    COUNT(*) AS total_events
FROM raw_events
GROUP BY event_type
ORDER BY total_events DESC;

SELECT *
FROM raw_events
LIMIT 10;

SELECT
    MIN(event_time_raw) AS first_event,
    MAX(event_time_raw) AS last_event
FROM raw_events;

SELECT
    COUNT(DISTINCT user_id) AS total_users,
    COUNT(DISTINCT product_id) AS total_products,
    COUNT(DISTINCT user_session) AS total_sessions
FROM raw_events;

CREATE TABLE IF NOT EXISTS cleaned_events (
    event_id BIGINT UNSIGNED NOT NULL PRIMARY KEY,
    event_time_utc DATETIME NOT NULL,
    event_type ENUM('view','cart','remove_from_cart','purchase') NOT NULL,
    product_id BIGINT NOT NULL,
    category_id BIGINT,
    category_code VARCHAR(255),
    brand VARCHAR(255),
    price DECIMAL(12,2) NOT NULL,
    user_id BIGINT NOT NULL,
    user_session VARCHAR(100) NOT NULL,
    source_file VARCHAR(100),
    INDEX idx_clean_session_time (user_session, event_time_utc),
    INDEX idx_clean_user_time (user_id, event_time_utc),
    INDEX idx_clean_type_time (event_type, event_time_utc)
);

-- Tracking-quality checks, before constructing any analytical marts.
SELECT 'total_raw_events' AS metric, COUNT(*) AS value FROM raw_events
UNION ALL SELECT 'null_session', COUNT(*) FROM raw_events WHERE user_session IS NULL OR TRIM(user_session) = ''
UNION ALL SELECT 'null_user_id', COUNT(*) FROM raw_events WHERE user_id IS NULL
UNION ALL SELECT 'invalid_event_type', COUNT(*) FROM raw_events WHERE event_type IS NULL OR event_type NOT IN ('view','cart','remove_from_cart','purchase')
UNION ALL SELECT 'negative_price', COUNT(*) FROM raw_events WHERE price < 0;

-- Timestamp parsing example for source timestamps such as '2019-10-01 00:00:00 UTC'.
-- REVIEW the raw rows and reject invalid timestamps before applying this load.
INSERT IGNORE INTO cleaned_events
(event_id, event_time_utc, event_type, product_id, category_id, category_code, brand, price, user_id, user_session, source_file)
SELECT event_id,
       STR_TO_DATE(LEFT(event_time_raw,19), '%Y-%m-%d %H:%i:%s'),
       event_type, product_id, category_id, NULLIF(TRIM(category_code), ''),
       NULLIF(TRIM(brand), ''), price, user_id, user_session, source_file
FROM raw_events
WHERE event_type IN ('view','cart','remove_from_cart','purchase')
  AND event_time_raw REGEXP '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} UTC$'
  AND STR_TO_DATE(LEFT(event_time_raw,19), '%Y-%m-%d %H:%i:%s') IS NOT NULL
  AND product_id IS NOT NULL AND user_id IS NOT NULL
  AND user_session IS NOT NULL AND TRIM(user_session) <> ''
  AND price IS NOT NULL AND price >= 0;
