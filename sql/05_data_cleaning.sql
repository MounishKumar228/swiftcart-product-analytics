use swiftcart_product_analytics;
-- A. Investigate duplicate events
-- Duplicate distribution by event type
WITH duplicate_groups AS (
    SELECT
        event_type,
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
    event_type,
    COUNT(*) AS duplicate_groups,
    SUM(occurrence_count) AS affected_records,
    SUM(occurrence_count - 1) AS potential_excess_records
FROM duplicate_groups
GROUP BY event_type
ORDER BY potential_excess_records DESC;
-- B. Investigate missing category codes
-- Category mapping availability
SELECT
    category_id,
    COUNT(*) AS total_events,
    COUNT(
        DISTINCT NULLIF(TRIM(category_code), '')
    ) AS available_category_codes
FROM raw_events
WHERE category_id IS NOT NULL
GROUP BY category_id
ORDER BY total_events DESC;
-- Identify conflicting category mappings
SELECT
    category_id,
    COUNT(DISTINCT TRIM(category_code))
        AS distinct_category_codes,
    GROUP_CONCAT(
        DISTINCT TRIM(category_code)
        SEPARATOR ', '
    ) AS category_codes
FROM raw_events
WHERE category_id IS NOT NULL
  AND category_code IS NOT NULL
  AND TRIM(category_code) <> ''
GROUP BY category_id
HAVING COUNT(DISTINCT TRIM(category_code)) > 1;
-- Count recoverable category codes
WITH category_mapping AS (
    SELECT
        category_id,
        MAX(TRIM(category_code)) AS category_code
    FROM raw_events
    WHERE category_id IS NOT NULL
      AND category_code IS NOT NULL
      AND TRIM(category_code) <> ''
    GROUP BY category_id
    HAVING COUNT(DISTINCT TRIM(category_code)) = 1
)
SELECT
    COUNT(*) AS recoverable_category_records
FROM raw_events AS r
INNER JOIN category_mapping AS c
    ON r.category_id = c.category_id
WHERE r.category_code IS NULL
   OR TRIM(r.category_code) = '';
-- C. Investigate missing brands
-- Check conflicting product-brand mappings
SELECT
    product_id,
    COUNT(DISTINCT TRIM(brand)) AS distinct_brands,
    GROUP_CONCAT(
        DISTINCT TRIM(brand)
        SEPARATOR ', '
    ) AS brands
FROM raw_events
WHERE brand IS NOT NULL
  AND TRIM(brand) <> ''
GROUP BY product_id
HAVING COUNT(DISTINCT TRIM(brand)) > 1;
-- Count recoverable brands
WITH product_brand_mapping AS (
    SELECT
        product_id,
        MAX(TRIM(brand)) AS brand
    FROM raw_events
    WHERE brand IS NOT NULL
      AND TRIM(brand) <> ''
    GROUP BY product_id
    HAVING COUNT(DISTINCT TRIM(brand)) = 1
)
SELECT
    COUNT(*) AS recoverable_brand_records
FROM raw_events AS r
INNER JOIN product_brand_mapping AS b
    ON r.product_id = b.product_id
WHERE r.brand IS NULL
   OR TRIM(r.brand) = '';
-- D. Investigate negative and zero prices
-- Price anomalies by event type
SELECT
    event_type,
    SUM(CASE WHEN price < 0
        THEN 1 ELSE 0 END) AS negative_prices,
    SUM(CASE WHEN price = 0
        THEN 1 ELSE 0 END) AS zero_prices,
    MIN(price) AS minimum_price,
    MAX(price) AS maximum_price
FROM raw_events
GROUP BY event_type;
-- Inspect all 20 negative-price records
SELECT
    event_id,
    event_time_raw,
    event_type,
    product_id,
    category_id,
    brand,
    price,
    user_id,
    user_session
FROM raw_events
WHERE price < 0
ORDER BY price;
-- Purchase value impact
SELECT
    COUNT(*) AS negative_purchase_events,
    COALESCE(SUM(price), 0) AS negative_purchase_value
FROM raw_events
WHERE event_type = 'purchase'
  AND price < 0;
-- Investigate missing sessions
-- Query 29 — Missing sessions by event type
SELECT
    event_type,
    COUNT(*) AS missing_session_records
FROM raw_events
WHERE user_session IS NULL
   OR TRIM(user_session) = ''
GROUP BY event_type
ORDER BY missing_session_records DESC;
-- Query 30 — Purchase events without session IDs
SELECT
    COUNT(*) AS purchase_events,
    COALESCE(SUM(price), 0) AS purchase_value
FROM raw_events
WHERE event_type = 'purchase'
  AND (
      user_session IS NULL
      OR TRIM(user_session) = ''
  );
-- F. Resolve multi-user session identifiers
-- Query 31 — Compare session counting methods
SELECT
    COUNT(DISTINCT user_session)
        AS original_session_count,
    COUNT(DISTINCT user_id, user_session)
        AS composite_session_count
FROM raw_events
WHERE user_session IS NOT NULL
  AND TRIM(user_session) <> ''
  AND user_id IS NOT NULL;
-- Step 5.15 — Calculate expected cleaned record count
-- Query 32 — Mutually exclusive rejection categories
WITH classified_events AS (
    SELECT
        event_id,
        CASE
            WHEN event_time_raw IS NULL
              OR event_time_raw NOT REGEXP
                 '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} UTC$'
                THEN 'Invalid timestamp format'
            WHEN event_type IS NULL
              OR event_type NOT IN (
                  'view',
                  'cart',
                  'remove_from_cart',
                  'purchase'
              )
                THEN 'Invalid event type'
            WHEN user_id IS NULL
                THEN 'Missing user ID'
            WHEN product_id IS NULL
                THEN 'Missing product ID'
            WHEN user_session IS NULL
              OR TRIM(user_session) = ''
                THEN 'Missing session ID'
            WHEN price IS NULL
                THEN 'Missing price'
            WHEN price < 0
                THEN 'Negative price'
            ELSE 'Valid record'
        END AS quality_status
    FROM raw_events
)
SELECT
    quality_status,
    COUNT(*) AS total_records
FROM classified_events
GROUP BY quality_status
ORDER BY total_records DESC;
-- Query 34 — Validate timestamp parsing
SELECT
    COUNT(*) AS invalid_parsed_timestamps
FROM raw_events
WHERE STR_TO_DATE(
    LEFT(event_time_raw, 19),
    '%Y-%m-%d %H:%i:%s'
) IS NULL;
-- Query 35 — Create a product-brand mapping table
CREATE TABLE IF NOT EXISTS product_brand_mapping (
    product_id BIGINT PRIMARY KEY,
    brand VARCHAR(255) NOT NULL
);
TRUNCATE TABLE product_brand_mapping;

INSERT INTO product_brand_mapping (
    product_id,
    brand
)
SELECT
    product_id,
    MAX(TRIM(brand)) AS brand
FROM raw_events
WHERE product_id IS NOT NULL
  AND brand IS NOT NULL
  AND TRIM(brand) <> ''
GROUP BY product_id
HAVING COUNT(DISTINCT TRIM(brand)) = 1;
-- Query 36 — Validate the mapping table
SELECT COUNT(*) AS mapped_products
FROM product_brand_mapping;
SELECT *
FROM product_brand_mapping
LIMIT 20;
-- Query 37 — Preview brand imputation
SELECT
    r.event_id,
    r.product_id,
    r.brand AS original_brand,
    b.brand AS mapped_brand,
    COALESCE(
        NULLIF(TRIM(r.brand), ''),
        b.brand
    ) AS cleaned_brand

FROM raw_events AS r
LEFT JOIN product_brand_mapping AS b
    ON r.product_id = b.product_id
WHERE (
    r.brand IS NULL
    OR TRIM(r.brand) = ''
)
AND b.brand IS NOT NULL
LIMIT 20;
-- Query 38 — Populate the cleaned_events table
SELECT COUNT(*) AS existing_cleaned_records
FROM cleaned_events;


INSERT INTO cleaned_events (
    event_id,
    event_time_utc,
    event_type,
    product_id,
    category_id,
    category_code,
    brand,
    price,
    user_id,
    user_session,
    source_file
)
SELECT
    r.event_id,
    STR_TO_DATE(
        LEFT(r.event_time_raw, 19),
        '%Y-%m-%d %H:%i:%s'
    ) AS event_time_utc,
    r.event_type,
    r.product_id,
    r.category_id,
    NULLIF(
        TRIM(r.category_code), ''
    ) AS category_code,
    COALESCE(
        NULLIF(TRIM(r.brand), ''),
        b.brand
    ) AS brand,
    r.price,
    r.user_id,
    TRIM(r.user_session) AS user_session,
    r.source_file
FROM raw_events AS r
LEFT JOIN product_brand_mapping AS b
    ON r.product_id = b.product_id
WHERE r.event_time_raw IS NOT NULL
  AND r.event_time_raw REGEXP
      '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} UTC$'
  AND STR_TO_DATE(
      LEFT(r.event_time_raw, 19),
      '%Y-%m-%d %H:%i:%s'
  ) IS NOT NULL
  AND r.event_type IN (
      'view',
      'cart',
      'remove_from_cart',
      'purchase'
  )
  AND r.product_id IS NOT NULL
  AND r.user_id IS NOT NULL
  AND r.user_session IS NOT NULL
  AND TRIM(r.user_session) <> ''
  AND r.price IS NOT NULL
  AND r.price >= 0;
-- Post-cleaning validation
-- Query 39 — Raw and cleaned record reconciliation
WITH record_counts AS (
    SELECT
        (SELECT COUNT(*) FROM raw_events)
            AS raw_records,
        (SELECT COUNT(*) FROM cleaned_events)
            AS cleaned_records
)
SELECT
    raw_records,
    cleaned_records,
    raw_records - cleaned_records
        AS rejected_records,
    ROUND(
        cleaned_records * 100.0 /
        NULLIF(raw_records, 0),
        4
    ) AS retention_percentage
FROM record_counts;
-- Query 40 — Reconcile event distribution
WITH raw_counts AS (
    SELECT
        event_type,
        COUNT(*) AS total_events
    FROM raw_events
    GROUP BY event_type
),
cleaned_counts AS (
    SELECT
        event_type,
        COUNT(*) AS total_events
    FROM cleaned_events
    GROUP BY event_type
)
SELECT
    r.event_type,
    r.total_events AS raw_events,
ALESCE(c.total_events, 0)
        AS cleaned_events,
    r.total_events -
    COALESCE(c.total_events, 0)
        AS rejected_events
FROM raw_counts AS r
LEFT JOIN cleaned_counts AS c
    ON r.event_type = c.event_type
ORDER BY raw_events DESC;
-- Query 41 — Validate mandatory fields
SELECT
    COUNT(*) AS total_records,
    SUM(CASE WHEN event_time_utc IS NULL
        THEN 1 ELSE 0 END)
        AS missing_timestamp,
    SUM(CASE WHEN event_type IS NULL
        OR event_type NOT IN (
            'view',
            'cart',
            'remove_from_cart',
            'purchase'
        )
        THEN 1 ELSE 0 END)
        AS invalid_event_type,
    SUM(CASE WHEN product_id IS NULL
        THEN 1 ELSE 0 END)
        AS missing_product_id,
    SUM(CASE WHEN user_id IS NULL
        THEN 1 ELSE 0 END)
        AS missing_user_id,
    SUM(CASE WHEN user_session IS NULL
        OR TRIM(user_session) = ''
        THEN 1 ELSE 0 END)
        AS missing_session,
    SUM(CASE WHEN price IS NULL
        THEN 1 ELSE 0 END)
        AS missing_price,
    SUM(CASE WHEN price < 0
        THEN 1 ELSE 0 END)
        AS negative_price
FROM cleaned_events;
-- Query 42 — Measure actual brand recovery
SELECT
    COUNT(*) AS recovered_brand_records
FROM raw_events AS r
INNER JOIN cleaned_events AS c
    ON r.event_id = c.event_id
WHERE (
    r.brand IS NULL
    OR TRIM(r.brand) = ''
)
AND c.brand IS NOT NULL;
-- Query 43 — Final metadata completeness
SELECT
    COUNT(*) AS total_events,
    SUM(CASE WHEN category_code IS NULL
        THEN 1 ELSE 0 END)
        AS missing_category_code,
    SUM(CASE WHEN brand IS NULL
        THEN 1 ELSE 0 END)
        AS missing_brand,
    ROUND(
        COUNT(category_code) * 100.0 /
        COUNT(*), 4
    ) AS category_completeness_pct,
    ROUND(
        COUNT(brand) * 100.0 /
        COUNT(*), 4
    ) AS brand_completeness_pct
FROM cleaned_events;
-- Query 44 — Purchase value reconciliation
WITH purchase_values AS (
    SELECT
        (
            SELECT SUM(price)
            FROM raw_events
            WHERE event_type = 'purchase'
        ) AS raw_purchase_value,
        (
            SELECT SUM(price)
            FROM cleaned_events
            WHERE event_type = 'purchase'
        ) AS cleaned_purchase_value
)
SELECT
    raw_purchase_value,
    cleaned_purchase_value,
    cleaned_purchase_value -
    raw_purchase_value AS value_difference
FROM purchase_values;
-- Query 45 — Validate cleaned dataset coverage
SELECT
    COUNT(*) AS total_events,
    COUNT(DISTINCT user_id)
        AS unique_users,
    COUNT(DISTINCT product_id)
        AS unique_products,
    COUNT(DISTINCT user_id, user_session)
        AS unique_sessions,
    COUNT(DISTINCT category_id)
        AS unique_categories,
    COUNT(DISTINCT brand)
        AS unique_brands,
    MIN(event_time_utc)
        AS first_event,
    MAX(event_time_utc)
        AS last_event
FROM cleaned_events;
-- Create a rejected events view
-- Query 46 — Create an audit view
CREATE OR REPLACE VIEW vw_rejected_events AS
SELECT
    r.*,
    CASE
        WHEN r.event_time_raw IS NULL
          OR r.event_time_raw NOT REGEXP
             '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} UTC$'
            THEN 'Invalid timestamp format'
        WHEN STR_TO_DATE(
            LEFT(r.event_time_raw, 19),
            '%Y-%m-%d %H:%i:%s'
        ) IS NULL
            THEN 'Invalid timestamp'
        WHEN r.event_type IS NULL
          OR r.event_type NOT IN (
              'view',
              'cart',
              'remove_from_cart',
              'purchase'
          )
            THEN 'Invalid event type'
        WHEN r.user_id IS NULL
            THEN 'Missing user ID'
        WHEN r.product_id IS NULL
            THEN 'Missing product ID'
        WHEN r.user_session IS NULL
          OR TRIM(r.user_session) = ''
            THEN 'Missing session ID'
        WHEN r.price IS NULL
            THEN 'Missing price'
        WHEN r.price < 0
            THEN 'Negative price'
        ELSE 'Unexpected exclusion'
    END AS rejection_reason
FROM raw_events AS r
LEFT JOIN cleaned_events AS c
    ON r.event_id = c.event_id
WHERE c.event_id IS NULL;
-- Query 47 — Validate rejected records
SELECT
    rejection_reason,
    COUNT(*) AS rejected_records
FROM vw_rejected_events
GROUP BY rejection_reason;
-- Query 48 — Final pipeline reconciliation
WITH reconciliation AS (
    SELECT
        (SELECT COUNT(*) FROM raw_events)
            AS raw_count,
        (SELECT COUNT(*) FROM cleaned_events)
            AS cleaned_count,
        (SELECT COUNT(*) FROM vw_rejected_events)
            AS rejected_count
)
SELECT
    raw_count,
    cleaned_count,
    rejected_count,
    raw_count - cleaned_count - rejected_count
        AS unreconciled_records,
    CASE
        WHEN raw_count = cleaned_count + rejected_count
            THEN 'PASS'
        ELSE 'FAIL'
    END AS validation_status
FROM reconciliation;