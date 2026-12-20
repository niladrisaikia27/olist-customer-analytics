-- Block A: Who is a customer?
SELECT
    COUNT(*) AS rows,
    COUNT(DISTINCT customer_id) AS distinct_customer_id,
    COUNT(DISTINCT customer_unique_id) AS distinct_customer_unique_id
FROM raw.customers;

-- Block B: How many customers buy more than once?
WITH per_person AS (
    SELECT
        c.customer_unique_id,
        COUNT(DISTINCT o.order_id) AS orders
    FROM raw.orders o
    JOIN raw.customers c USING (customer_id)
    GROUP BY c.customer_unique_id
)
SELECT
    orders,
    COUNT(*) AS customers,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct
FROM per_person
GROUP BY orders
ORDER BY orders;

-- Block C: Order status and time range
SELECT order_status, COUNT(*) AS orders
FROM raw.orders
GROUP BY order_status
ORDER BY orders DESC;

SELECT
    MIN(order_purchase_timestamp) AS first_order,
    MAX(order_purchase_timestamp) AS last_order
FROM raw.orders;

SELECT
    DATE_TRUNC('month', order_purchase_timestamp)::date AS month,
    COUNT(*) AS orders
FROM raw.orders
GROUP BY 1
ORDER BY 1;

-- Block D: The grain of order_items
SELECT
    COUNT(*) AS item_rows,
    COUNT(DISTINCT order_id) AS orders_with_items,
    MAX(order_item_id) AS max_items_in_one_order
FROM raw.order_items;

-- Is (order_id, order_item_id) unique? Should return zero rows.
SELECT order_id, order_item_id, COUNT(*)
FROM raw.order_items
GROUP BY order_id, order_item_id
HAVING COUNT(*) > 1;

-- Orders containing more than one seller
SELECT COUNT(*) AS multi_seller_orders
FROM (
    SELECT order_id
    FROM raw.order_items
    GROUP BY order_id
    HAVING COUNT(DISTINCT seller_id) > 1
) t;

-- Orders that have no items at all, by status
SELECT o.order_status, COUNT(*) AS orders_without_items
FROM raw.orders o
LEFT JOIN raw.order_items i USING (order_id)
WHERE i.order_id IS NULL
GROUP BY o.order_status
ORDER BY orders_without_items DESC;

-- Block E: The fan-out trap
-- Revenue straight from items
SELECT ROUND(SUM(price), 2) AS item_revenue
FROM raw.order_items;

-- Same sum after joining to payments (inflated due to fan-out!)
SELECT ROUND(SUM(i.price), 2) AS joined_revenue
FROM raw.order_items i
JOIN raw.order_payments p USING (order_id);

-- Why? Payments per order
SELECT payments_per_order, COUNT(*) AS orders
FROM (
    SELECT order_id, COUNT(*) AS payments_per_order
    FROM raw.order_payments
    GROUP BY order_id
) t
GROUP BY 1
ORDER BY 1;

SELECT
    payment_type,
    COUNT(*) AS payments,
    ROUND(SUM(payment_value), 2) AS total_value
FROM raw.order_payments
GROUP BY 1
ORDER BY payments DESC;

-- Block F: Data quality scan
-- Reviews: is review_id a key?
SELECT
    COUNT(*) AS rows,
    COUNT(DISTINCT review_id) AS distinct_review_ids,
    COUNT(DISTINCT order_id) AS reviewed_orders
FROM raw.order_reviews;

-- Missing dates in orders
SELECT
    COUNT(*) FILTER (WHERE order_approved_at IS NULL) AS no_approval_date,
    COUNT(*) FILTER (WHERE order_delivered_customer_date IS NULL) AS no_delivery_date
FROM raw.orders;

-- Products with no category
SELECT
    COUNT(*) AS products,
    COUNT(*) FILTER (WHERE product_category_name IS NULL) AS null_category
FROM raw.products;

-- Categories with no English translation
SELECT DISTINCT p.product_category_name
FROM raw.products p
LEFT JOIN raw.category_translation t USING (product_category_name)
WHERE t.product_category_name IS NULL
  AND p.product_category_name IS NOT NULL;

-- Geolocation: one row per zip prefix?
SELECT
    COUNT(*) AS rows,
    COUNT(DISTINCT geolocation_zip_code_prefix) AS distinct_zip_prefixes
FROM raw.geolocation;