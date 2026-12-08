use swiftcart_product_analytics;
-- 8.3. Pre-execution checks
-- Query 149 — Check database storage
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
-- Query 150 — Check full cleaned dataset indexes
SHOW INDEX FROM cleaned_events_full;
-- Query 151 — Add session reconstruction index
ALTER TABLE cleaned_events_full
ADD INDEX idx_full_session_reconstruction (
    user_id,
    user_session,
    event_time_utc,
    event_id
);
-- 8.4. Full-period session threshold sensitivity
-- Query 152 — Compare inactivity thresholds
WITH previous_events AS (
    SELECT
        event_time_utc,
        LAG(event_time_utc) OVER (
            PARTITION BY
                user_id,
                user_session
            ORDER BY
                event_time_utc,
                event_id
        ) AS previous_event_time
    FROM cleaned_events_full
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
    SUM(
        inactivity_seconds IS NULL
    ) AS original_sessions,
    SUM(
        inactivity_seconds IS NULL
        OR inactivity_seconds > 900
    ) AS sessions_15_min,
    SUM(
        inactivity_seconds IS NULL
        OR inactivity_seconds > 1800
    ) AS sessions_30_min,
    SUM(
        inactivity_seconds IS NULL
        OR inactivity_seconds > 3600
    ) AS sessions_60_min
FROM event_gaps;
-- 8.5. Create the full sessionized event layer
-- Query 153 — Create the sessionized table
CREATE TABLE IF NOT EXISTS sessionized_events_full
LIKE cleaned_events_full;
-- Query 154 — Add session reconstruction columns
ALTER TABLE sessionized_events_full
ADD COLUMN previous_event_time DATETIME NULL,
ADD COLUMN inactivity_seconds BIGINT NULL,
ADD COLUMN new_session_flag TINYINT NOT NULL,
ADD COLUMN session_number BIGINT NOT NULL;
-- Query 155 — Create the sessionization audit table
CREATE TABLE IF NOT EXISTS sessionization_batch_audit (
    batch_start_user BIGINT NOT NULL,
    batch_end_user BIGINT NOT NULL,
    inserted_records BIGINT NOT NULL,
    completed_at TIMESTAMP
        DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (
        batch_start_user,
        batch_end_user
    )
) ENGINE = InnoDB;
-- Query 156 — Check user ID boundaries
SELECT
    MIN(user_id) AS minimum_user_id,
    MAX(user_id) AS maximum_user_id,
    COUNT(DISTINCT user_id)
        AS total_users,
    COUNT(*) AS total_events
FROM cleaned_events_full;
-- Query 157 — Create user batch boundaries
CREATE TABLE sessionization_user_batches AS
WITH distinct_users AS (
    SELECT DISTINCT user_id
    FROM cleaned_events_full
),
numbered_users AS (
    SELECT
        user_id,
        ROW_NUMBER() OVER (
            ORDER BY user_id
        ) AS user_row_number

    FROM distinct_users
),
assigned_batches AS (
    SELECT
        user_id,
        FLOOR(
            (user_row_number - 1) / 25000
        ) + 1 AS batch_id
    FROM numbered_users
)
SELECT
    batch_id,
    MIN(user_id) AS batch_start_user,
    MAX(user_id) AS batch_end_user,
    COUNT(*) AS users_in_batch
FROM assigned_batches
GROUP BY batch_id;

ALTER TABLE sessionization_user_batches
ADD PRIMARY KEY (batch_id);
-- Query 158 — Validate user batches
SELECT
    COUNT(*) AS total_batches,
    SUM(users_in_batch) AS total_users,
    MIN(users_in_batch)
        AS smallest_batch,
    MAX(users_in_batch)
        AS largest_batch
FROM sessionization_user_batches;
-- 8.6. Implement restartable session reconstruction
-- Query 159 — Create the sessionization stored procedure
DROP PROCEDURE IF EXISTS sp_sessionize_full_dataset;
DELIMITER $$
CREATE PROCEDURE sp_sessionize_full_dataset()
BEGIN
    DECLARE v_batch_id BIGINT DEFAULT 1;
    DECLARE v_max_batch BIGINT;

    DECLARE v_start_user BIGINT;
    DECLARE v_end_user BIGINT;

    DECLARE v_batch_exists INT DEFAULT 0;
    DECLARE v_inserted_rows BIGINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;
    SELECT MAX(batch_id)
    INTO v_max_batch
    FROM sessionization_user_batches;
    WHILE v_batch_id <= v_max_batch DO
        SELECT
            batch_start_user,
            batch_end_user
        INTO
            v_start_user,
            v_end_user
        FROM sessionization_user_batches
        WHERE batch_id = v_batch_id;
        START TRANSACTION;
        SELECT COUNT(*)
        INTO v_batch_exists
        FROM sessionization_batch_audit
        WHERE batch_start_user = v_start_user
          AND batch_end_user = v_end_user;
        IF v_batch_exists = 0 THEN
            INSERT INTO sessionized_events_full (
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
                source_file,

                previous_event_time,
                inactivity_seconds,
                new_session_flag,
                session_number
            )
            WITH previous_events AS (
                SELECT
                    c.*,
                    LAG(event_time_utc) OVER (
                        PARTITION BY
                            user_id,
                            user_session
                        ORDER BY
                            event_time_utc,
                            event_id
                    ) AS previous_event_time
                FROM cleaned_events_full AS c
                WHERE user_id BETWEEN
                    v_start_user AND v_end_user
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
                        WHEN previous_event_time
                             IS NULL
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
                source_file,

                previous_event_time,
                inactivity_seconds,
                new_session_flag,
                SUM(new_session_flag) OVER (
                    PARTITION BY
                        user_id,
                        user_session
                    ORDER BY
                        event_time_utc,
                        event_id
                    ROWS BETWEEN
                        UNBOUNDED PRECEDING
                        AND CURRENT ROW
                ) AS session_number
            FROM session_flags;
            SET v_inserted_rows = ROW_COUNT();
            INSERT INTO sessionization_batch_audit (

                batch_start_user,
                batch_end_user,
                inserted_records

            )
            VALUES (

                v_start_user,
                v_end_user,
                v_inserted_rows
            );
        END IF;
        COMMIT;
        SET v_batch_id = v_batch_id + 1;
    END WHILE;
END$$
DELIMITER ;
-- Query 160 — Execute session reconstruction
CALL sp_sessionize_full_dataset();
-- Query 161 — Monitor session reconstruction progress
SELECT
    COUNT(*) AS completed_batches,
    SUM(inserted_records)
        AS sessionized_records,
    ROUND(
        SUM(inserted_records) * 100.0 /
        20688111,
        2
    ) AS progress_percentage,
    MAX(completed_at)
        AS latest_batch_completionx
FROM sessionization_batch_audit;
-- Query 162 — Add analytical session index
ALTER TABLE sessionized_events_full
ADD INDEX idx_full_session_sequence (
    user_id,
    user_session,
    session_number,
    event_time_utc
);
-- 8.7. Validate full-period session reconstruction
-- Query 163 — Sessionized dataset overview
SELECT
    COUNT(*) AS total_events,
    COUNT(DISTINCT user_id)
        AS active_users,
    COUNT(
        DISTINCT user_id,
        user_session
    ) AS original_sessions,
    COUNT(
        DISTINCT user_id,
        user_session,
        session_number
    ) AS reconstructed_sessions,
    SUM(new_session_flag)
        AS total_session_starts,
    SUM(event_type = 'purchase')
        AS purchase_events,
    SUM(
        CASE
            WHEN event_type = 'purchase'
            THEN price
            ELSE 0
        END
    ) AS purchase_value
FROM sessionized_events_full;
-- Query 164 — Validate inactivity rules
SELECT
    SUM(
        session_number < 1
    ) AS invalid_session_numbers,
    SUM(
        inactivity_seconds < 0
    ) AS negative_inactivity_gaps,
    SUM(
        CASE
            WHEN previous_event_time IS NULL
             AND (
                 new_session_flag <> 1
                 OR session_number <> 1
             )
            THEN 1 ELSE 0
        END
    ) AS invalid_initial_sessions,
    SUM(
        CASE
            WHEN inactivity_seconds > 1800
             AND new_session_flag <> 1
            THEN 1 ELSE 0
        END
    ) AS missed_session_boundaries,
    SUM(
        CASE
            WHEN inactivity_seconds
                 BETWEEN 0 AND 1800
             AND new_session_flag <> 0
            THEN 1 ELSE 0
        END
    ) AS incorrect_session_splits
FROM sessionized_events_full;
-- Query 165 — Reconcile sessionized records with cleaned records
SELECT
    COUNT(*) AS cleaned_records,
    SUM(
        CASE
            WHEN s.event_id IS NULL
            THEN 1 ELSE 0
        END
    ) AS missing_sessionized_records,
    SUM(
        CASE
            WHEN s.event_id IS NOT NULL
             AND NOT (
                c.user_id <=> s.user_id
                AND c.user_session
                    <=> s.user_session
                AND c.event_time_utc
                    <=> s.event_time_utc
                AND c.event_type
                    <=> s.event_type
                AND c.product_id
                    <=> s.product_id
                AND c.price <=> s.price
             )
            THEN 1 ELSE 0
        END
    ) AS core_event_mismatches
FROM cleaned_events_full AS c
LEFT JOIN sessionized_events_full AS s
    ON c.event_id = s.event_id;
-- Query 166 — Validate session number progression
WITH session_progression AS (
    SELECT
        session_number,
        new_session_flag,
        LAG(session_number) OVER (
            PARTITION BY
                user_id,
                user_session
            ORDER BY
                event_time_utc,
                event_id
        ) AS previous_session_number
    FROM sessionized_events_full
)
SELECT
    SUM(
        CASE
            WHEN previous_session_number IS NULL
             AND session_number <> 1
                THEN 1
            WHEN previous_session_number IS NOT NULL
             AND session_number <>
                 previous_session_number
                 + new_session_flag
                THEN 1
            ELSE 0
        END
    ) AS invalid_session_progressions
FROM session_progression;
-- 8.8. Build the reconstructed session summary
-- Query 167 — Create the full session summary
CREATE TABLE reconstructed_session_summary_full AS
SELECT
    user_id,
    user_session,
    session_number,
    MIN(event_time_utc)
        AS session_start,
    MAX(event_time_utc)
        AS session_end,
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
    SUM(
        CASE
            WHEN event_type = 'purchase'
            THEN price
            ELSE 0
        END
    ) AS purchase_value
FROM sessionized_events_full
GROUP BY
    user_id,
    user_session,
    session_number;
-- Query 168 — Add primary key and reporting indexes
ALTER TABLE reconstructed_session_summary_full
ADD PRIMARY KEY (
    user_id,
    user_session,
    session_number
),
ADD INDEX idx_full_session_start (
    session_start
),
ADD INDEX idx_full_session_purchase (
    has_purchase,
    session_start
);
-- Query 169 — Validate session summary
SELECT
    COUNT(*) AS total_sessions,
    SUM(total_events)
        AS total_events,
    SUM(view_events)
        AS view_events,
    SUM(cart_events)
        AS cart_events,
    SUM(remove_events)
        AS remove_events,
    SUM(purchase_events)
        AS purchase_events,
    SUM(purchase_value)
        AS purchase_value,
    SUM(has_purchase)
        AS purchasing_sessions,
    SUM(
        session_duration_seconds < 0
    ) AS invalid_durations
FROM reconstructed_session_summary_full;
-- Query 170 — Full session duration analysis
SELECT
    COUNT(*) AS total_sessions,
    MIN(session_duration_seconds)
        AS minimum_duration_seconds,
    MAX(session_duration_seconds)
        AS maximum_duration_seconds,
    ROUND(
        AVG(session_duration_seconds) / 60,
        2
    ) AS average_duration_minutes,
    SUM(session_duration_seconds = 0)
        AS zero_duration_sessions,
    ROUND(
        SUM(session_duration_seconds = 0)
        * 100.0 / COUNT(*),
        2
    ) AS zero_duration_percentage,
    ROUND(
        AVG(total_events),
        2
    ) AS average_events_per_session
FROM reconstructed_session_summary_full;
-- Query 171 — Monthly session KPIs
SELECT
    DATE_FORMAT(
        session_start,
        '%Y-%m'
    ) AS session_month,
    COUNT(*) AS total_sessions,
    COUNT(DISTINCT user_id)
        AS session_active_users,
    SUM(has_purchase)
        AS purchasing_sessions,
    ROUND(
        SUM(has_purchase) * 100.0 /
        COUNT(*),
        4
    ) AS session_conversion_rate,
    ROUND(
        AVG(session_duration_seconds) / 60,
        2
    ) AS average_duration_minutes,
    ROUND(
        AVG(total_events),
        2
    ) AS average_events_per_session,
    SUM(purchase_value)
        AS session_attributed_purchase_value
FROM reconstructed_session_summary_full
GROUP BY session_month
ORDER BY session_month;
-- Query 172 — Cross-month reconstructed sessions
SELECT
    COUNT(*) AS cross_month_sessions,
    SUM(total_events)
        AS affected_events,
    SUM(purchase_events)
        AS affected_purchase_events,
    SUM(purchase_value)
        AS affected_purchase_value
FROM reconstructed_session_summary_full
WHERE DATE_FORMAT(
    session_start,
    '%Y-%m'
)
<>
DATE_FORMAT(
    session_end,
    '%Y-%m'
);
-- 8.9. Build the full estimated orders table
-- Query 173 — Create estimated orders
CREATE TABLE estimated_orders_full AS
SELECT
    user_id,
    user_session,
    session_number,
    event_time_utc AS order_timestamp,
    COUNT(*) AS purchase_event_count,
    COUNT(DISTINCT product_id)
        AS distinct_products,
    SUM(price) AS order_value
FROM sessionized_events_full
WHERE event_type = 'purchase'
GROUP BY
    user_id,
    user_session,
    session_number,
    event_time_utc;
-- Query 174 — Add estimated order indexes
ALTER TABLE estimated_orders_full
ADD PRIMARY KEY (
    user_id,
    user_session,
    session_number,
    order_timestamp
),
ADD INDEX idx_full_order_timestamp (
    order_timestamp
),
ADD INDEX idx_full_user_order_time (
    user_id,
    order_timestamp
);
-- Query 175 — Full estimated order KPIs
SELECT
    COUNT(*) AS estimated_orders,
    COUNT(DISTINCT user_id)
        AS purchasing_users,
    SUM(purchase_event_count)
        AS purchase_events,
    SUM(order_value)
        AS total_purchase_value,
    ROUND(
        AVG(order_value),
        2
    ) AS estimated_aov,
    ROUND(
        AVG(purchase_event_count),
        2
    ) AS average_purchase_events_per_order,
    ROUND(
        AVG(distinct_products),
        2
    ) AS average_distinct_products_per_order,
    ROUND(
        COUNT(*) * 1.0 /
        COUNT(DISTINCT user_id),
        4
    ) AS estimated_purchase_frequency
FROM estimated_orders_full;
-- Query 176 — Monthly estimated order KPIs
SELECT
    DATE_FORMAT(
        order_timestamp,
        '%Y-%m'
    ) AS order_month,
    COUNT(*) AS estimated_orders,
    COUNT(DISTINCT user_id)
        AS purchasing_users,
    SUM(purchase_event_count)
        AS purchase_events,
    SUM(order_value)
        AS purchase_value,
    ROUND(
        AVG(order_value),
        2
    ) AS estimated_aov,
    ROUND(
        COUNT(*) * 1.0 /
        COUNT(DISTINCT user_id),
        4
    ) AS purchase_frequency
FROM estimated_orders_full
GROUP BY order_month
ORDER BY order_month;
-- 8.10. Executive product KPI baseline
-- Query 177 — Full-period executive KPIs
WITH session_kpis AS (
    SELECT
        COUNT(*) AS total_sessions,
        COUNT(DISTINCT user_id)
            AS active_users,
        SUM(has_purchase)
            AS purchasing_sessions,
        SUM(has_cart)
            AS cart_sessions,
        SUM(
            CASE
                WHEN has_cart = 1
                 AND has_purchase = 0
                THEN 1 ELSE 0
            END
        ) AS cart_without_purchase,
        AVG(session_duration_seconds) / 60
            AS average_duration_minutes
    FROM reconstructed_session_summary_full
),
order_kpis AS (
    SELECT
        COUNT(*) AS estimated_orders,
        COUNT(DISTINCT user_id)
            AS purchasing_users,
        SUM(purchase_event_count)
            AS purchase_events,
        SUM(order_value)
            AS purchase_value,
        AVG(order_value)
            AS estimated_aov
    FROM estimated_orders_full
)
SELECT
    s.active_users,
    s.total_sessions,
    o.purchasing_users,
    s.purchasing_sessions,
    o.estimated_orders,
    o.purchase_events,
    o.purchase_value,
    ROUND(
        o.estimated_aov,
        2
    ) AS estimated_aov,
    ROUND(
        s.purchasing_sessions * 100.0 /
        NULLIF(s.total_sessions, 0),
        4
    ) AS session_conversion_rate,
    ROUND(
        o.purchasing_users * 100.0 /
        NULLIF(s.active_users, 0),
        4
    ) AS user_conversion_rate,
    ROUND(
        o.estimated_orders * 1.0 /
        NULLIF(o.purchasing_users, 0),
        4
    ) AS purchase_frequency,
    ROUND(
        o.purchase_value /
        NULLIF(s.active_users, 0),
        2
    ) AS purchase_value_per_active_user,
    ROUND(
        s.average_duration_minutes,
        2
    ) AS average_session_duration_minutes,
    ROUND(
        s.cart_without_purchase * 100.0 /
        NULLIF(s.cart_sessions, 0),
        4
    ) AS cart_non_purchase_rate
FROM session_kpis AS s
CROSS JOIN order_kpis AS o;