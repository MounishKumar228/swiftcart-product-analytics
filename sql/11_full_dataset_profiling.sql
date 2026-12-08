use swiftcart_product_analytics;
-- Query 104 — Refresh MySQL table statistics
ANALYZE TABLE raw_events;
-- Query 105 — Check updated storage statistics
SET SESSION information_schema_stats_expiry = 0;
SELECT
    table_name,
    table_rows,
    ROUND(
        data_length / 1024 / 1024,
        2
    ) AS data_size_mb,
    ROUND(
        index_length / 1024 / 1024,
        2
    ) AS index_size_mb,
    ROUND(
        (data_length + index_length)
        / 1024 / 1024,
        2
    ) AS total_size_mb
FROM information_schema.tables
WHERE table_schema = 'swiftcart_product_analytics'
ORDER BY total_size_mb DESC;
-- Query 106 — Verify storage engines
SELECT
    table_name,
    engine
FROM information_schema.tables
WHERE table_schema = 'swiftcart_product_analytics'
AND table_name IN (
    'raw_events',
    'cleaned_events',
    'ingestion_audit'
);
-- Step 7.18 — Full dataset data-quality assessment
-- Query 107 — Monthly missing-value analysis
SELECT
    source_file,
    COUNT(*) AS total_records,
    SUM(CASE
        WHEN user_id IS NULL
        THEN 1 ELSE 0
    END) AS missing_user_id,
    SUM(CASE
        WHEN user_session IS NULL
          OR TRIM(user_session) = ''
        THEN 1 ELSE 0
    END) AS missing_session_id,
    SUM(CASE
        WHEN product_id IS NULL
        THEN 1 ELSE 0
    END) AS missing_product_id,
    SUM(CASE
        WHEN category_id IS NULL
        THEN 1 ELSE 0
    END) AS missing_category_id,
    SUM(CASE
        WHEN category_code IS NULL
          OR TRIM(category_code) = ''
        THEN 1 ELSE 0
    END) AS missing_category_code,
    SUM(CASE
        WHEN brand IS NULL
          OR TRIM(brand) = ''
        THEN 1 ELSE 0
    END) AS missing_brand,
    SUM(CASE
        WHEN price IS NULL
        THEN 1 ELSE 0
    END) AS missing_price
FROM raw_events
GROUP BY source_file
ORDER BY MIN(event_time_raw);
-- Query 108 — Monthly invalid-value analysis
SELECT
    source_file,
    COUNT(*) AS total_records,
    SUM(CASE
        WHEN event_type IS NULL
          OR event_type NOT IN (
              'view',
              'cart',
              'remove_from_cart',
              'purchase'
          )
        THEN 1 ELSE 0
    END) AS invalid_event_types,
    SUM(CASE
        WHEN event_time_raw IS NULL
          OR event_time_raw NOT REGEXP
          '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} UTC$'
        THEN 1 ELSE 0
    END) AS invalid_timestamp_formats,
    SUM(CASE
        WHEN price < 0
        THEN 1 ELSE 0
    END) AS negative_prices,
    SUM(CASE
        WHEN price = 0
        THEN 1 ELSE 0
    END) AS zero_prices,
    MIN(price) AS minimum_price,
    MAX(price) AS maximum_price,
    ROUND(AVG(price), 2) AS average_price
FROM raw_events
GROUP BY source_file
ORDER BY MIN(event_time_raw);
-- Query 109 — Validate parsed timestamps
SELECT
    source_file,
    SUM(CASE
        WHEN STR_TO_DATE(
            LEFT(event_time_raw, 19),
            '%Y-%m-%d %H:%i:%s'
        ) IS NULL
        THEN 1 ELSE 0
    END) AS invalid_parsed_timestamps
FROM raw_events
GROUP BY source_file
ORDER BY MIN(event_time_raw);
-- Query 110 — Validate source-file month alignment
WITH file_months AS (
    SELECT
        source_file,
        LEFT(event_time_raw, 7)
            AS actual_month,
        CASE source_file
            WHEN '2019-Oct.csv'
                THEN '2019-10'
            WHEN '2019-Nov.csv'
                THEN '2019-11'
            WHEN '2019-Dec.csv'
                THEN '2019-12'
            WHEN '2020-Jan.csv'
                THEN '2020-01'
            WHEN '2020-Feb.csv'
                THEN '2020-02'
        END AS expected_month
    FROM raw_events
)
SELECT
    source_file,
    COUNT(*) AS total_records,
    SUM(CASE
        WHEN expected_month IS NULL
          OR actual_month IS NULL
          OR actual_month <> expected_month
        THEN 1 ELSE 0
    END) AS month_mismatch_records
FROM file_months
GROUP BY source_file
ORDER BY MIN(expected_month);
-- Step 7.19 — Investigate price and session anomalies
-- Query 111 — Negative prices by month and event type
SELECT
    LEFT(event_time_raw, 7)
        AS event_month,
    event_type,
    COUNT(*) AS negative_price_records,
    MIN(price) AS minimum_price,
    SUM(price) AS total_negative_value
FROM raw_events
WHERE price < 0
GROUP BY
    event_month,
    event_type
ORDER BY
    event_month,
    event_type;
-- Query 112 — Zero prices by event type
SELECT
    event_type,
    COUNT(*) AS total_events,
    SUM(CASE
        WHEN price = 0
        THEN 1 ELSE 0
    END) AS zero_price_events,
    ROUND(
        SUM(CASE
            WHEN price = 0
            THEN 1 ELSE 0
        END) * 100.0 /
        NULLIF(COUNT(*), 0),
        4
    ) AS zero_price_percentage
FROM raw_events
GROUP BY event_type
ORDER BY total_events DESC;
-- Query 113 — Missing sessions by month and event type
SELECT
    LEFT(event_time_raw, 7)
        AS event_month,
    event_type,
    COUNT(*) AS missing_session_records,
    SUM(CASE
        WHEN event_type = 'purchase'
        THEN COALESCE(price, 0)
        ELSE 0
    END) AS affected_purchase_value
FROM raw_events
WHERE user_session IS NULL
   OR TRIM(user_session) = ''
GROUP BY
    event_month,
    event_type
ORDER BY
    event_month,
    event_type;
-- Query 114 — Investigate shared session identifiers
WITH shared_sessions AS (
    SELECT
        TRIM(user_session) AS session_id,
        COUNT(DISTINCT user_id)
            AS associated_users
    FROM raw_events
    WHERE user_session IS NOT NULL
      AND TRIM(user_session) <> ''
      AND user_id IS NOT NULL
    GROUP BY TRIM(user_session)
    HAVING COUNT(DISTINCT user_id) > 1
)
SELECT
    COUNT(*) AS shared_session_identifiers,
    COALESCE(
        SUM(associated_users),
        0
    ) AS associated_user_session_pairs,
    COALESCE(
        SUM(associated_users - 1),
        0
    ) AS additional_composite_sessions,
    MAX(associated_users)
        AS maximum_users_per_session_id
FROM shared_sessions;
-- Step 7.20 — Rebuild product mapping rules
-- Query 115 — Identify conflicting product-brand mappings
WITH product_brand_counts AS (
    SELECT
        product_id,
        COUNT(DISTINCT TRIM(brand))
            AS distinct_brands
    FROM raw_events
    WHERE product_id IS NOT NULL
      AND brand IS NOT NULL
      AND TRIM(brand) <> ''
    GROUP BY product_id
)
SELECT
    COUNT(*) AS products_with_known_brands,
    SUM(CASE
        WHEN distinct_brands = 1
        THEN 1 ELSE 0
    END) AS unambiguous_products,
    SUM(CASE
        WHEN distinct_brands > 1
        THEN 1 ELSE 0
    END) AS conflicting_products,
    MAX(distinct_brands)
        AS maximum_brands_per_product
FROM product_brand_counts;
-- Query 116 — Preview conflicting brand mappings
SELECT
    product_id,
    COUNT(DISTINCT TRIM(brand))
        AS distinct_brands,
    GROUP_CONCAT(
        DISTINCT TRIM(brand)
        ORDER BY TRIM(brand)
        SEPARATOR ', '
    ) AS associated_brands,
    COUNT(*) AS total_records
FROM raw_events
WHERE product_id IS NOT NULL
  AND brand IS NOT NULL
  AND TRIM(brand) <> ''
GROUP BY product_id
HAVING COUNT(DISTINCT TRIM(brand)) > 1
ORDER BY distinct_brands DESC
LIMIT 20;
-- Query 117 — Calculate recoverable missing brands
WITH valid_brand_mapping AS (
    SELECT
        product_id,
        MAX(TRIM(brand)) AS mapped_brand
    FROM raw_events
    WHERE product_id IS NOT NULL
      AND brand IS NOT NULL
      AND TRIM(brand) <> ''
    GROUP BY product_id
    HAVING COUNT(DISTINCT TRIM(brand)) = 1
)
SELECT
    r.source_file,
    COUNT(*) AS missing_brand_records,
    SUM(CASE
        WHEN b.mapped_brand IS NOT NULL
        THEN 1 ELSE 0
    END) AS recoverable_brand_records,
    SUM(CASE
        WHEN b.mapped_brand IS NULL
        THEN 1 ELSE 0
    END) AS unrecoverable_brand_records
FROM raw_events AS r
LEFT JOIN valid_brand_mapping AS b
    ON r.product_id = b.product_id
WHERE r.brand IS NULL
   OR TRIM(r.brand) = ''
GROUP BY r.source_file
ORDER BY MIN(r.event_time_raw);
-- Query 118 — Investigate category-code mappings
WITH category_mapping_counts AS (
    SELECT
        category_id,
        COUNT(DISTINCT TRIM(category_code))
            AS distinct_category_codes
    FROM raw_events
    WHERE category_id IS NOT NULL
      AND category_code IS NOT NULL
      AND TRIM(category_code) <> ''
    GROUP BY category_id
)
SELECT
    COUNT(*) AS categories_with_known_codes,
    SUM(CASE
        WHEN distinct_category_codes = 1
        THEN 1 ELSE 0
    END) AS unambiguous_categories,
    SUM(CASE
        WHEN distinct_category_codes > 1
        THEN 1 ELSE 0
    END) AS conflicting_categories,
    MAX(distinct_category_codes)
        AS maximum_codes_per_category
FROM category_mapping_counts;
-- Query 119 — Calculate recoverable category codes
WITH valid_category_mapping AS (
    SELECT
        category_id,
        MAX(TRIM(category_code))
            AS mapped_category_code
    FROM raw_events
    WHERE category_id IS NOT NULL
      AND category_code IS NOT NULL
      AND TRIM(category_code) <> ''
    GROUP BY category_id
    HAVING COUNT(
        DISTINCT TRIM(category_code)
    ) = 1
)
SELECT
    r.source_file,
    COUNT(*) AS missing_category_records,
    SUM(CASE
        WHEN c.mapped_category_code IS NOT NULL
        THEN 1 ELSE 0
    END) AS recoverable_category_records,
    SUM(CASE
        WHEN c.mapped_category_code IS NULL
        THEN 1 ELSE 0
    END) AS unrecoverable_category_records
FROM raw_events AS r
LEFT JOIN valid_category_mapping AS c
    ON r.category_id = c.category_id
WHERE r.category_code IS NULL
   OR TRIM(r.category_code) = ''
GROUP BY r.source_file
ORDER BY MIN(r.event_time_raw);
-- Step 7.21 — Estimate cleaned dataset size
-- Query 120 — Classify full dataset quality

WITH classified_events AS (
    SELECT
        source_file,
        event_type,
        price,
        CASE
            WHEN event_time_raw IS NULL
              OR event_time_raw NOT REGEXP
              '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} UTC$'
                THEN 'Invalid timestamp format'
            WHEN STR_TO_DATE(
                LEFT(event_time_raw, 19),
                '%Y-%m-%d %H:%i:%s'
            ) IS NULL
                THEN 'Invalid parsed timestamp'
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
    source_file,
    quality_status,

    COUNT(*) AS total_records,
    SUM(CASE
        WHEN event_type = 'purchase'
        THEN COALESCE(price, 0)
        ELSE 0
    END) AS observed_purchase_value
FROM classified_events
GROUP BY
    source_file,
    quality_status
ORDER BY
    MIN(
        CASE source_file
            WHEN '2019-Oct.csv' THEN 1
            WHEN '2019-Nov.csv' THEN 2
            WHEN '2019-Dec.csv' THEN 3
            WHEN '2020-Jan.csv' THEN 4
            WHEN '2020-Feb.csv' THEN 5
            ELSE 6
        END
    ),
    total_records DESC;
-- Query 121 — Calculate expected cleaning reconciliation
WITH quality_flags AS (
    SELECT
        source_file,
        CASE
            WHEN event_time_raw IS NOT NULL
             AND event_time_raw REGEXP
             '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} UTC$'
             AND STR_TO_DATE(
                 LEFT(event_time_raw, 19),
                 '%Y-%m-%d %H:%i:%s'
             ) IS NOT NULL
             AND event_type IN (
                 'view',
                 'cart',
                 'remove_from_cart',
                 'purchase'
             )
             AND user_id IS NOT NULL
             AND product_id IS NOT NULL
             AND user_session IS NOT NULL
             AND TRIM(user_session) <> ''
             AND price IS NOT NULL
             AND price >= 0
            THEN 1
            ELSE 0
        END AS is_valid
    FROM raw_events
)
SELECT
    source_file,
    COUNT(*) AS raw_records,
    SUM(is_valid)
        AS expected_cleaned_records,

    SUM(1 - is_valid)
        AS expected_rejected_records,
    ROUND(
        SUM(is_valid) * 100.0 /
        NULLIF(COUNT(*), 0),
        4
    ) AS expected_retention_rate
FROM quality_flags
GROUP BY source_file
ORDER BY MIN(
    CASE source_file
        WHEN '2019-Oct.csv' THEN 1
        WHEN '2019-Nov.csv' THEN 2
        WHEN '2019-Dec.csv' THEN 3
        WHEN '2020-Jan.csv' THEN 4
        WHEN '2020-Feb.csv' THEN 5
        ELSE 6
    END
);
-- Step 7.22 — Investigate cross-month customer journeys
-- Query 122 — Cross-month session identifiers
WITH session_months AS (
    SELECT
        user_id,
        TRIM(user_session) AS user_session,
        COUNT(
            DISTINCT LEFT(event_time_raw, 7)
        ) AS active_months
    FROM raw_events
    WHERE user_id IS NOT NULL
      AND user_session IS NOT NULL
      AND TRIM(user_session) <> ''
    GROUP BY
        user_id,
        TRIM(user_session)
)
SELECT
    active_months,
    COUNT(*) AS total_original_sessions
FROM session_months
GROUP BY active_months
ORDER BY active_months;
-- Query 123 — Preliminary customer activity across months
WITH user_month_activity AS (
    SELECT
        user_id,
        COUNT(
            DISTINCT LEFT(event_time_raw, 7)
        ) AS active_months
    FROM raw_events
    WHERE user_id IS NOT NULL
    GROUP BY user_id
)
SELECT
    active_months,
    COUNT(*) AS total_users,
    ROUND(
        COUNT(*) * 100.0 /
        SUM(COUNT(*)) OVER (),
        2
    ) AS user_percentage
FROM user_month_activity
GROUP BY active_months
ORDER BY active_months;