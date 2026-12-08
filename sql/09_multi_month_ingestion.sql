use swiftcart_product_analytics;
-- Query 92 — Check previously ingested files
SELECT
    source_file,
    COUNT(*) AS total_records,
    MIN(event_time_raw) AS first_event,
    MAX(event_time_raw) AS last_event
FROM raw_events
GROUP BY source_file
ORDER BY first_event;
-- Query 93 — Check available database storage
SELECT
    table_name,
    ROUND(data_length / 1024 / 1024, 2)
        AS data_size_mb,
    ROUND(index_length / 1024 / 1024, 2)
        AS index_size_mb,
    ROUND(
        (data_length + index_length)
        / 1024 / 1024, 2
    ) AS total_size_mb
FROM information_schema.tables
WHERE table_schema = 'swiftcart_product_analytics'
ORDER BY total_size_mb DESC;
-- Query 94 — Calculate total database size
SELECT
    table_schema AS database_name,
    ROUND(
        SUM(data_length + index_length)
        / 1024 / 1024 / 1024,
        2
    ) AS database_size_gb
FROM information_schema.tables
WHERE table_schema = 'swiftcart_product_analytics'
GROUP BY table_schema;
-- Query 95 — Identify MySQL storage directories
SELECT
    @@datadir AS mysql_data_directory,
    @@tmpdir AS mysql_temp_directory,
    @@innodb_file_per_table AS file_per_table;
-- Query 96 — Check MySQL server configuration
SELECT
    @@version AS mysql_version,
    ROUND(
        @@innodb_buffer_pool_size / 1024 / 1024,
        2
    ) AS buffer_pool_mb,
    ROUND(
        @@tmp_table_size / 1024 / 1024,
        2
    ) AS temp_table_size_mb,
    ROUND(
        @@max_heap_table_size / 1024 / 1024,
        2
    ) AS max_heap_table_size_mb,
    @@log_bin AS binary_logging_enabled;
-- Query 95 — Create the ingestion audit table
CREATE TABLE IF NOT EXISTS ingestion_audit (
    source_file VARCHAR(100) PRIMARY KEY,
    file_sha256 CHAR(64) NOT NULL,
    expected_rows BIGINT NOT NULL,
    loaded_rows BIGINT NOT NULL DEFAULT 0,
    status ENUM(
        'PENDING',
        'IN_PROGRESS',
        'COMPLETED',
        'FAILED'
    ) NOT NULL DEFAULT 'PENDING',
    started_at DATETIME,
    completed_at DATETIME,
    updated_at TIMESTAMP
        DEFAULT CURRENT_TIMESTAMP
        ON UPDATE CURRENT_TIMESTAMP,
    error_message TEXT
) ENGINE = InnoDB;
-- Query 96 — Verify transactional storage
SELECT
    table_name,
    engine
FROM information_schema.tables
WHERE table_schema = 'swiftcart_product_analytics'
  AND table_name IN (
      'raw_events',
      'ingestion_audit'
  );
-- Step 7.13 — Validate multi-month ingestion
-- Query 97 — Check ingestion audit results
SELECT
    source_file,
    expected_rows,
    loaded_rows,
    expected_rows - loaded_rows
        AS remaining_rows,
    status,
    started_at,
    completed_at,
    TIMESTAMPDIFF(
        SECOND,
        started_at,
        completed_at
    ) AS elapsed_seconds,
    error_message
FROM ingestion_audit
ORDER BY started_at;
-- Query 98 — Validate all five source files
SELECT
    source_file,
    COUNT(*) AS total_records,
    MIN(event_time_raw)
        AS first_event,
    MAX(event_time_raw)
        AS last_event
FROM raw_events
GROUP BY source_file
ORDER BY first_event;
-- Query 99 — Reconcile ingestion audit with raw events
WITH raw_counts AS (
    SELECT
        source_file,
        COUNT(*) AS database_rows
    FROM raw_events
    GROUP BY source_file
)
SELECT
    a.source_file,
    a.expected_rows,
    a.loaded_rows,
    COALESCE(r.database_rows, 0)
        AS database_rows,
    a.expected_rows -
        COALESCE(r.database_rows, 0)
        AS difference,
    CASE
        WHEN a.expected_rows = a.loaded_rows
         AND a.loaded_rows = r.database_rows
         AND a.status = 'COMPLETED'
        THEN 'PASS'
        ELSE 'FAIL'
    END AS reconciliation_status
FROM ingestion_audit AS a
LEFT JOIN raw_counts AS r
    ON a.source_file = r.source_file
ORDER BY a.started_at;
-- Query 100 — Full dataset overview
SELECT
    COUNT(*) AS total_events,
    COUNT(DISTINCT source_file)
        AS source_files,
    COUNT(DISTINCT user_id)
        AS unique_users,
    COUNT(DISTINCT product_id)
        AS unique_products,
    COUNT(DISTINCT category_id)
        AS unique_categories,
    COUNT(DISTINCT brand)
        AS unique_brands,
    COUNT(DISTINCT user_id, user_session)
        AS original_composite_sessions,
    MIN(event_time_raw)
        AS first_event,
    MAX(event_time_raw)
        AS last_event
FROM raw_events;
-- Query 101 — Monthly event distribution
SELECT
    LEFT(event_time_raw, 7)
        AS event_month,
    COUNT(*) AS total_events,
    SUM(CASE
        WHEN event_type = 'view'
        THEN 1 ELSE 0
    END) AS view_events,
    SUM(CASE
        WHEN event_type = 'cart'
        THEN 1 ELSE 0
    END) AS cart_events,
    SUM(CASE
        WHEN event_type = 'remove_from_cart'
        THEN 1 ELSE 0
    END) AS remove_events,
    SUM(CASE
        WHEN event_type = 'purchase'
        THEN 1 ELSE 0
    END) AS purchase_events
FROM raw_events
GROUP BY event_month
ORDER BY event_month;
-- Query 102 — Verify October data preservation
SELECT
    COUNT(*) AS october_records,
    CASE
        WHEN COUNT(*) = 4102283
        THEN 'PASS'
        ELSE 'FAIL'
    END AS october_validation
FROM raw_events
WHERE source_file = '2019-Oct.csv';
-- Query 103 — Updated database storage
SELECT
    table_name,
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