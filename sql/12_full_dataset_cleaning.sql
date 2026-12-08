use swiftcart_product_analytics;
-- Query 124 — Create the full product-brand mapping table
CREATE TABLE IF NOT EXISTS product_brand_mapping_full (
    product_id BIGINT NOT NULL PRIMARY KEY,
    brand VARCHAR(255) NOT NULL
) ENGINE = InnoDB;
-- Query 125 — Populate the full brand mapping
INSERT INTO product_brand_mapping_full (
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
-- Query 126 — Validate the brand mapping
SELECT
    COUNT(*) AS mapped_products,
    COUNT(DISTINCT brand)
        AS distinct_mapped_brands
FROM product_brand_mapping_full;
-- Query 127 — Create a conflicting-brand audit table
CREATE TABLE product_brand_conflicts AS
SELECT
    product_id,
    COUNT(DISTINCT TRIM(brand))
        AS distinct_brands,
    GROUP_CONCAT(
        DISTINCT TRIM(brand)
        ORDER BY TRIM(brand)
        SEPARATOR ', '
    ) AS associated_brands,
    COUNT(*) AS affected_known_records
FROM raw_events
WHERE product_id IS NOT NULL
  AND brand IS NOT NULL
  AND TRIM(brand) <> ''
GROUP BY product_id
HAVING COUNT(DISTINCT TRIM(brand)) > 1;
-- Query 128 — Validate conflicting products
SELECT
    COUNT(*) AS conflicting_products,
    SUM(affected_known_records)
        AS affected_known_records
FROM product_brand_conflicts;
-- Query 129 — Create the full cleaned events table
CREATE TABLE IF NOT EXISTS cleaned_events_full
LIKE cleaned_events;
-- Check the structure:
SHOW CREATE TABLE cleaned_events_full;
-- Query 130 — Check the replacement table
SELECT COUNT(*) AS existing_records
FROM cleaned_events_full;
-- Step 7.31 — Batch-based full data cleaning
-- Query 131 — Check raw event ID boundaries
SELECT
    MIN(event_id) AS minimum_event_id,
    MAX(event_id) AS maximum_event_id,
    COUNT(*) AS total_records
FROM raw_events;
-- Query 132 — Create the cleaning audit table
CREATE TABLE IF NOT EXISTS cleaning_batch_audit (
    batch_start_id BIGINT UNSIGNED NOT NULL,
    batch_end_id BIGINT UNSIGNED NOT NULL,
    inserted_records BIGINT NOT NULL,
    completed_at TIMESTAMP
        DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (
        batch_start_id,
        batch_end_id
    )
) ENGINE = InnoDB;
-- Query 133 — Create the batch cleaning stored procedure

DROP PROCEDURE IF EXISTS sp_load_cleaned_events_full;
DELIMITER $$
CREATE PROCEDURE sp_load_cleaned_events_full()
BEGIN
    DECLARE v_start_id BIGINT UNSIGNED;
    DECLARE v_end_id BIGINT UNSIGNED;
    DECLARE v_max_id BIGINT UNSIGNED;
    DECLARE v_batch_size BIGINT DEFAULT 500000;
    DECLARE v_inserted_rows BIGINT DEFAULT 0;
    DECLARE v_batch_exists INT DEFAULT 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;
    SELECT
        MIN(event_id),
        MAX(event_id)
    INTO
        v_start_id,
        v_max_id
    FROM raw_events;
    WHILE v_start_id <= v_max_id DO
        SET v_end_id = LEAST(
            v_start_id + v_batch_size - 1,
            v_max_id
        );
        START TRANSACTION;
        SELECT COUNT(*)
        INTO v_batch_exists
        FROM cleaning_batch_audit
        WHERE batch_start_id = v_start_id
          AND batch_end_id = v_end_id;
        IF v_batch_exists = 0 THEN
            INSERT INTO cleaned_events_full (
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
                ),
                r.event_type,
                r.product_id,
                r.category_id,
                NULLIF(
                    TRIM(r.category_code),
                    ''
                ),
                COALESCE(
                    NULLIF(TRIM(r.brand), ''),
                    b.brand
                ),
                r.price,
                r.user_id,
                TRIM(r.user_session),
                r.source_file
            FROM raw_events AS r
            LEFT JOIN product_brand_mapping_full AS b
                ON r.product_id = b.product_id
            WHERE r.event_id BETWEEN
                v_start_id AND v_end_id
              AND r.event_time_raw IS NOT NULL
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
            SET v_inserted_rows = ROW_COUNT();
            INSERT INTO cleaning_batch_audit (
                batch_start_id,
                batch_end_id,
                inserted_records
            )
            VALUES (
                v_start_id,
                v_end_id,
                v_inserted_rows
            );
        END IF;
        COMMIT;
        SET v_start_id = v_end_id + 1;
    END WHILE;
END$$
DELIMITER ;
-- Query 134 — Execute the cleaning procedure
CALL sp_load_cleaned_events_full();
-- Query 135 — Monitor cleaning progress
SELECT
    COUNT(*) AS completed_batches,
    SUM(inserted_records)
        AS cleaned_records_loaded,
    MAX(batch_end_id)
        AS latest_processed_event_id,
    ROUND(
        SUM(inserted_records) * 100.0 /
        20688111,
        2
    ) AS cleaning_progress_pct,
    MAX(completed_at)
        AS latest_batch_completion
FROM cleaning_batch_audit;

SHOW FULL PROCESSLIST;
-- Step 7.32 — Validate the full cleaned dataset
-- Query 136 — Overall cleaning reconciliation
WITH raw_counts AS (
    SELECT COUNT(*) AS raw_records
    FROM raw_events
),
cleaned_counts AS (
    SELECT COUNT(*) AS cleaned_records
    FROM cleaned_events_full
),
audit_counts AS (
    SELECT
        SUM(inserted_records)
            AS audited_records
    FROM cleaning_batch_audit
)
SELECT
    r.raw_records,
    c.cleaned_records,
    a.audited_records,
    r.raw_records - c.cleaned_records
        AS rejected_records,
    ROUND(
        c.cleaned_records * 100.0 /
        NULLIF(r.raw_records, 0),
        4
    ) AS retention_rate,
    CASE
        WHEN r.raw_records = 20692840
         AND c.cleaned_records = 20688111
         AND c.cleaned_records = a.audited_records
        THEN 'PASS'
        ELSE 'FAIL'
    END AS validation_status
FROM raw_counts AS r
CROSS JOIN cleaned_counts AS c
CROSS JOIN audit_counts AS a;
-- Query 137 — Monthly cleaning reconciliation
WITH raw_counts AS (
    SELECT
        source_file,
        COUNT(*) AS raw_records
    FROM raw_events
    GROUP BY source_file
),
cleaned_counts AS (
    SELECT
        source_file,
        COUNT(*) AS cleaned_records
    FROM cleaned_events_full
    GROUP BY source_file
)
SELECT
    r.source_file,
    r.raw_records,
    COALESCE(c.cleaned_records, 0)
        AS cleaned_records,
    r.raw_records -
        COALESCE(c.cleaned_records, 0)
        AS rejected_records,
    ROUND(
        COALESCE(c.cleaned_records, 0)
        * 100.0 /
        NULLIF(r.raw_records, 0),
        4
    ) AS retention_rate
FROM raw_counts AS r
LEFT JOIN cleaned_counts AS c
    ON r.source_file = c.source_file
ORDER BY FIELD(
    r.source_file,
    '2019-Oct.csv',
    '2019-Nov.csv',
    '2019-Dec.csv',
    '2020-Jan.csv',
    '2020-Feb.csv'
);
-- Query 138 — Validate cleaned data quality
SELECT
    COUNT(*) AS total_records,
    SUM(event_time_utc IS NULL)
        AS missing_timestamps,
    SUM(
        event_type IS NULL
        OR event_type NOT IN (
            'view',
            'cart',
            'remove_from_cart',
            'purchase'
        )
    ) AS invalid_event_types,
    SUM(user_id IS NULL)
        AS missing_user_ids,
    SUM(product_id IS NULL)
        AS missing_product_ids,
    SUM(
        user_session IS NULL
        OR TRIM(user_session) = ''
    ) AS missing_session_ids,
    SUM(price IS NULL)
        AS missing_prices,
    SUM(price < 0)
        AS negative_prices,
    SUM(price = 0)
        AS zero_price_records
FROM cleaned_events_full;
-- Query 139 — Validate recovered brand records
SELECT
    c.source_file,
    COUNT(*) AS recovered_brand_records
FROM cleaned_events_full AS c
INNER JOIN raw_events AS r
    ON c.event_id = r.event_id
WHERE (
    r.brand IS NULL
    OR TRIM(r.brand) = ''
)
AND c.brand IS NOT NULL
GROUP BY c.source_file
ORDER BY MIN(c.event_time_utc);
-- Query 140 — Calculate final metadata completeness
SELECT
    source_file,
    COUNT(*) AS total_records,
    SUM(category_code IS NULL)
        AS missing_category_codes,
    SUM(brand IS NULL)
        AS missing_brands,
    ROUND(
        COUNT(category_code) * 100.0 /
        COUNT(*),
        4
    ) AS category_completeness_pct,
    ROUND(
        COUNT(brand) * 100.0 /
        COUNT(*),
        4
    ) AS brand_completeness_pct
FROM cleaned_events_full
GROUP BY source_file
ORDER BY MIN(event_time_utc);
-- Step 7.33 — Purchase value reconciliation
-- Query 141 — Monthly purchase value reconciliation
WITH raw_purchases AS (
    SELECT
        source_file,
        COUNT(*) AS raw_purchase_events,
        SUM(price) AS raw_purchase_value
    FROM raw_events
    WHERE event_type = 'purchase'
    GROUP BY source_file
),
cleaned_purchases AS (
    SELECT
        source_file,
        COUNT(*) AS cleaned_purchase_events,
        SUM(price) AS cleaned_purchase_value
    FROM cleaned_events_full
    WHERE event_type = 'purchase'
    GROUP BY source_file
)
SELECT
    r.source_file,
    r.raw_purchase_events,
    c.cleaned_purchase_events,
    r.raw_purchase_events -
        c.cleaned_purchase_events
        AS excluded_purchase_events,
    r.raw_purchase_value,
    c.cleaned_purchase_value,
    c.cleaned_purchase_value -
        r.raw_purchase_value
        AS purchase_value_difference
FROM raw_purchases AS r
INNER JOIN cleaned_purchases AS c
    ON r.source_file = c.source_file
ORDER BY FIELD(
    r.source_file,
    '2019-Oct.csv',
    '2019-Nov.csv',
    '2019-Dec.csv',
    '2020-Jan.csv',
    '2020-Feb.csv'
);
-- Query 142 — Full cleaned dataset overview
SELECT
    COUNT(*) AS total_events,
    COUNT(DISTINCT user_id)
        AS active_users,
    COUNT(DISTINCT product_id)
        AS unique_products,
    COUNT(DISTINCT category_id)
        AS unique_categories,
    COUNT(DISTINCT brand)
        AS unique_brands,
    COUNT(DISTINCT user_id, user_session)
        AS original_composite_sessions,
    SUM(event_type = 'purchase')
        AS purchase_events,
    SUM(
        CASE
            WHEN event_type = 'purchase'
            THEN price
            ELSE 0
        END
    ) AS total_purchase_value,
    MIN(event_time_utc)
        AS first_event,
    MAX(event_time_utc)
        AS last_event
FROM cleaned_events_full;
-- Step 7.34 — Rejected records and independent reconciliation
-- Query 143 — Create the rejected events view
CREATE OR REPLACE VIEW vw_rejected_events_full AS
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
            THEN 'Invalid parsed timestamp'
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
LEFT JOIN cleaned_events_full AS c
    ON r.event_id = c.event_id
WHERE c.event_id IS NULL;
-- Query 144 — Validate rejection reasons
SELECT
    rejection_reason,
    COUNT(*) AS rejected_records,
    SUM(
        CASE
            WHEN event_type = 'purchase'
            THEN COALESCE(price, 0)
            ELSE 0
        END
    ) AS affected_purchase_value
FROM vw_rejected_events_full
GROUP BY rejection_reason
ORDER BY rejected_records DESC;
-- Query 145 — Validate cleaned record lineage and transformed values
SELECT
    COUNT(*) AS cleaned_records,
    SUM(
        CASE
            WHEN r.event_id IS NULL
            THEN 1 ELSE 0
        END
    ) AS orphan_records,
    SUM(
        CASE
            WHEN r.event_id IS NOT NULL
             AND NOT (
                c.event_time_utc <=>
                    STR_TO_DATE(
                        LEFT(r.event_time_raw, 19),
                        '%Y-%m-%d %H:%i:%s'
                    )
                AND c.event_type <=> r.event_type
                AND c.product_id <=> r.product_id
                AND c.category_id <=> r.category_id
                AND c.category_code <=>
                    NULLIF(TRIM(r.category_code), '')
                AND c.brand <=>
                    COALESCE(
                        NULLIF(TRIM(r.brand), ''),
                        b.brand
                    )
                AND c.price <=> r.price
                AND c.user_id <=> r.user_id
                AND c.user_session <=>
                    TRIM(r.user_session)
                AND c.source_file <=> r.source_file
             )
            THEN 1 ELSE 0
        END
    ) AS transformation_mismatches
FROM cleaned_events_full AS c
LEFT JOIN raw_events AS r
    ON c.event_id = r.event_id
LEFT JOIN product_brand_mapping_full AS b
    ON r.product_id = b.product_id;
-- Step 7.35 — Investigate February zero-price anomaly
-- Query 146 — Monthly zero-price distribution by event type
SELECT
    DATE_FORMAT(
        event_time_utc,
        '%Y-%m'
    ) AS event_month,
    event_type,
    COUNT(*) AS total_events,
    SUM(price = 0)
        AS zero_price_events,
    ROUND(
        SUM(price = 0) * 100.0 /
        COUNT(*),
        4
    ) AS zero_price_percentage
FROM cleaned_events_full
GROUP BY
    event_month,
    event_type
ORDER BY
    event_month,
    zero_price_events DESC;
-- Query 147 — Products contributing to February zero-price activity
SELECT
    product_id,
    COUNT(*) AS total_events,
    SUM(price = 0)
        AS zero_price_events,
    COUNT(
        DISTINCT CASE
            WHEN price = 0
            THEN user_id
        END
    ) AS affected_users,
    ROUND(
        SUM(price = 0) * 100.0 /
        COUNT(*),
        2
    ) AS zero_price_percentage,
    MIN(
        CASE
            WHEN price > 0
            THEN price
        END
    ) AS minimum_positive_price,
    MAX(price) AS maximum_price
FROM cleaned_events_full
WHERE event_time_utc >= '2020-02-01'
  AND event_time_utc < '2020-03-01'
GROUP BY product_id
HAVING SUM(price = 0) > 0
ORDER BY zero_price_events DESC
LIMIT 20;
-- Query 148 — Daily February zero-price trend
SELECT
    DATE(event_time_utc) AS event_date,
    COUNT(*) AS total_events,
    SUM(price = 0)
        AS zero_price_events,
    ROUND(
        SUM(price = 0) * 100.0 /
        COUNT(*),
        4
    ) AS zero_price_percentage
FROM cleaned_events_full
WHERE event_time_utc >= '2020-02-01'
  AND event_time_utc < '2020-03-01'
GROUP BY DATE(event_time_utc)
ORDER BY event_date;