-- =====================================================================
-- 01a_followup_checks.sql
-- Purpose : follow-up checks after 01_data_cleaning_schema.sql
--           1. Verify zip prefix lengths on sellers and geolocation
--           2. Break down order-to-payment mismatches by installment band
--              and voucher usage
-- =====================================================================

-- 1. Zip prefix lengths for sellers and geolocation (customers checked in 1E)
SELECT 'sellers' AS tbl,
       LENGTH(seller_zip_code_prefix) AS zip_length,
       COUNT(*) AS rows
FROM raw.sellers
GROUP BY 2
UNION ALL
SELECT 'geolocation',
       LENGTH(geolocation_zip_code_prefix),
       COUNT(*)
FROM raw.geolocation
GROUP BY 2
ORDER BY 1, 2;

-- 2. Order-to-payment mismatch rate by installment band and voucher usage
WITH item_totals AS (
    SELECT order_id,
           SUM(price + freight_value) AS items_plus_freight
    FROM clean.order_items
    GROUP BY order_id
),
pay_totals AS (
    SELECT order_id,
           SUM(payment_value) AS paid,
           MAX(payment_installments) AS max_installments,
           BOOL_OR(payment_type = 'voucher') AS has_voucher
    FROM clean.order_payments
    GROUP BY order_id
)
SELECT CASE
           WHEN COALESCE(max_installments, 0) <= 1 THEN '1 (single payment)'
           WHEN max_installments <= 5 THEN '2-5'
           ELSE '6+'
       END AS installment_band,
       has_voucher,
       COUNT(*) AS orders,
       COUNT(*) FILTER (WHERE ABS(items_plus_freight - paid) >= 0.01) AS mismatching,
       ROUND(
           100.0 * COUNT(*) FILTER (WHERE ABS(items_plus_freight - paid) >= 0.01)
           / COUNT(*),
           2
       ) AS pct_mismatching
FROM item_totals i
JOIN pay_totals p USING (order_id)
GROUP BY 1, 2
ORDER BY 1, 2;