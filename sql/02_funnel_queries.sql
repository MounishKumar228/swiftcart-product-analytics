USE swiftcart_product_analytics;

-- First-pass session-level diagnostic. This does NOT claim strict ordered conversion;
-- it simply measures which event types appear within the same user session.
WITH session_flags AS (
    SELECT user_id, user_session,
           MAX(event_type = 'view') AS had_view,
           MAX(event_type = 'cart') AS had_cart,
           MAX(event_type = 'purchase') AS had_purchase
    FROM cleaned_events
    GROUP BY user_id, user_session
)
SELECT COUNT(*) AS total_sessions,
       SUM(had_view) AS view_sessions,
       SUM(had_cart) AS cart_sessions,
       SUM(had_purchase) AS purchase_sessions,
       SUM(had_view AND had_cart) AS sessions_with_view_and_cart,
       SUM(had_cart AND had_purchase) AS sessions_with_cart_and_purchase,
       ROUND(100.0 * SUM(had_purchase) / NULLIF(COUNT(*),0),2) AS session_purchase_rate_pct,
       ROUND(100.0 * SUM(had_cart AND NOT had_purchase) / NULLIF(SUM(had_cart),0),2) AS cart_sessions_without_purchase_pct
FROM session_flags;

-- Sequenced funnel: view followed by cart followed by purchase, within one session.
-- Anomalous or out-of-order sessions are retained separately for data-quality review.
WITH first_view AS (
    SELECT user_id, user_session, MIN(event_time_utc) AS view_at
    FROM cleaned_events WHERE event_type='view'
    GROUP BY user_id, user_session
),
first_cart_after_view AS (
    SELECT v.user_id, v.user_session, v.view_at, MIN(e.event_time_utc) AS cart_at
    FROM first_view v
    LEFT JOIN cleaned_events e
      ON e.user_id=v.user_id AND e.user_session=v.user_session
     AND e.event_type='cart' AND e.event_time_utc >= v.view_at
    GROUP BY v.user_id, v.user_session, v.view_at
),
first_purchase_after_cart AS (
    SELECT c.user_id, c.user_session, c.view_at, c.cart_at,
           MIN(e.event_time_utc) AS purchase_at
    FROM first_cart_after_view c
    LEFT JOIN cleaned_events e
      ON e.user_id=c.user_id AND e.user_session=c.user_session
     AND e.event_type='purchase' AND c.cart_at IS NOT NULL
     AND e.event_time_utc >= c.cart_at
    GROUP BY c.user_id, c.user_session, c.view_at, c.cart_at
)
SELECT COUNT(*) AS viewed_sessions,
       COUNT(cart_at) AS viewed_then_carted_sessions,
       COUNT(purchase_at) AS viewed_then_carted_then_purchased_sessions,
       ROUND(100.0*COUNT(cart_at)/NULLIF(COUNT(*),0),2) AS view_to_cart_pct,
       ROUND(100.0*COUNT(purchase_at)/NULLIF(COUNT(cart_at),0),2) AS cart_to_purchase_pct,
       ROUND(100.0*COUNT(purchase_at)/NULLIF(COUNT(*),0),2) AS end_to_end_conversion_pct
FROM first_purchase_after_cart;
