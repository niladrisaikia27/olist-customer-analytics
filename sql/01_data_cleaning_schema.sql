-- =====================================================================
-- 01_data_cleaning_schema.sql
-- Purpose : validate raw data, build the clean layer, audit the result
-- Run     : psql -U postgres -d olist_analytics -f sql/01_data_cleaning_schema.sql
-- =====================================================================
\set ON_ERROR_STOP on

-- ---------------------------------------------------------------------
-- SECTION 1: PRE-CLEANING CHECKS (read-only, run against raw.*)
-- ---------------------------------------------------------------------

-- 1A. Key uniqueness (expected: 0 violations, except the last row)
SELECT 'orders: duplicate order_id' AS check_name, COUNT(*) AS violations
FROM (SELECT 1 FROM raw.orders GROUP BY order_id HAVING COUNT(*) > 1) t
UNION ALL
SELECT 'customers: duplicate customer_id', COUNT(*)
FROM (SELECT 1 FROM raw.customers GROUP BY customer_id HAVING COUNT(*) > 1) t
UNION ALL
SELECT 'products: duplicate product_id', COUNT(*)
FROM (SELECT 1 FROM raw.products GROUP BY product_id HAVING COUNT(*) > 1) t
UNION ALL
SELECT 'sellers: duplicate seller_id', COUNT(*)
FROM (SELECT 1 FROM raw.sellers GROUP BY seller_id HAVING COUNT(*) > 1) t
UNION ALL
SELECT 'order_items: duplicate (order_id, order_item_id)', COUNT(*)
FROM (SELECT 1 FROM raw.order_items GROUP BY order_id, order_item_id HAVING COUNT(*) > 1) t
UNION ALL
SELECT 'order_payments: duplicate (order_id, payment_sequential)', COUNT(*)
FROM (SELECT 1 FROM raw.order_payments GROUP BY order_id, payment_sequential HAVING COUNT(*) > 1) t
UNION ALL
SELECT 'order_reviews: orders with 2+ reviews (EXPECTED > 0)', COUNT(*)
FROM (SELECT 1 FROM raw.order_reviews GROUP BY order_id HAVING COUNT(*) > 1) t;

-- 1B. Orphaned foreign keys (expected: 0 each)
SELECT 'orders -> customers' AS check_name, COUNT(*) AS orphans
FROM raw.orders o LEFT JOIN raw.customers c USING (customer_id) WHERE c.customer_id IS NULL
UNION ALL
SELECT 'order_items -> orders', COUNT(*)
FROM raw.order_items i LEFT JOIN raw.orders o USING (order_id) WHERE o.order_id IS NULL
UNION ALL
SELECT 'order_items -> products', COUNT(*)
FROM raw.order_items i LEFT JOIN raw.products p USING (product_id) WHERE p.product_id IS NULL
UNION ALL
SELECT 'order_items -> sellers', COUNT(*)
FROM raw.order_items i LEFT JOIN raw.sellers s USING (seller_id) WHERE s.seller_id IS NULL
UNION ALL
SELECT 'order_payments -> orders', COUNT(*)
FROM raw.order_payments p LEFT JOIN raw.orders o USING (order_id) WHERE o.order_id IS NULL
UNION ALL
SELECT 'order_reviews -> orders', COUNT(*)
FROM raw.order_reviews r LEFT JOIN raw.orders o USING (order_id) WHERE o.order_id IS NULL;

-- 1C. Numeric sanity (the check we skipped in Phase 2)
SELECT 'price' AS column_name, MIN(price) AS min_val, MAX(price) AS max_val,
       ROUND(AVG(price), 2) AS avg_val,
       COUNT(*) FILTER (WHERE price <= 0)  AS suspicious,   -- price must be > 0
       COUNT(*) FILTER (WHERE price IS NULL) AS nulls
FROM raw.order_items
UNION ALL
SELECT 'freight_value', MIN(freight_value), MAX(freight_value), ROUND(AVG(freight_value), 2),
       COUNT(*) FILTER (WHERE freight_value < 0),           -- negative freight is invalid
       COUNT(*) FILTER (WHERE freight_value IS NULL)
FROM raw.order_items
UNION ALL
SELECT 'payment_value', MIN(payment_value), MAX(payment_value), ROUND(AVG(payment_value), 2),
       COUNT(*) FILTER (WHERE payment_value < 0),
       COUNT(*) FILTER (WHERE payment_value IS NULL)
FROM raw.order_payments
UNION ALL
SELECT 'review_score', MIN(review_score), MAX(review_score), ROUND(AVG(review_score), 2),
       COUNT(*) FILTER (WHERE review_score NOT BETWEEN 1 AND 5),
       COUNT(*) FILTER (WHERE review_score IS NULL)
FROM raw.order_reviews
UNION ALL
SELECT 'product_weight_g', MIN(product_weight_g), MAX(product_weight_g), ROUND(AVG(product_weight_g), 2),
       COUNT(*) FILTER (WHERE product_weight_g <= 0),
       COUNT(*) FILTER (WHERE product_weight_g IS NULL)
FROM raw.products;

-- 1D. Date logic in orders (rows are flagged later, not deleted)
SELECT 'approved before purchase' AS check_name, COUNT(*) AS rows_affected
FROM raw.orders WHERE order_approved_at < order_purchase_timestamp
UNION ALL
SELECT 'carrier pickup before purchase', COUNT(*)
FROM raw.orders WHERE order_delivered_carrier_date < order_purchase_timestamp
UNION ALL
SELECT 'customer delivery before carrier pickup', COUNT(*)
FROM raw.orders WHERE order_delivered_customer_date < order_delivered_carrier_date
UNION ALL
SELECT 'status delivered but no delivery date', COUNT(*)
FROM raw.orders WHERE order_status = 'delivered' AND order_delivered_customer_date IS NULL
UNION ALL
SELECT 'status not delivered but HAS delivery date', COUNT(*)
FROM raw.orders WHERE order_status <> 'delivered' AND order_delivered_customer_date IS NOT NULL;

-- 1E. Zip prefix lengths (decides whether padding is needed)
SELECT LENGTH(customer_zip_code_prefix) AS zip_length, COUNT(*) AS customers
FROM raw.customers GROUP BY 1 ORDER BY 1;


-- ---------------------------------------------------------------------
-- SECTION 2: CLEAN LAYER (tables with constraints). Rerunnable.
-- ---------------------------------------------------------------------
BEGIN;

DROP SCHEMA IF EXISTS clean CASCADE;
CREATE SCHEMA clean;

CREATE TABLE clean.category_translation (
    product_category_name          TEXT PRIMARY KEY,
    product_category_name_english  TEXT NOT NULL
);

CREATE TABLE clean.customers (
    customer_id               TEXT PRIMARY KEY,
    customer_unique_id        TEXT NOT NULL,
    customer_zip_code_prefix  TEXT,
    customer_city             TEXT,
    customer_state            TEXT
);

CREATE TABLE clean.sellers (
    seller_id               TEXT PRIMARY KEY,
    seller_zip_code_prefix  TEXT,
    seller_city             TEXT,
    seller_state            TEXT
);

CREATE TABLE clean.products (
    product_id                    TEXT PRIMARY KEY,
    product_category_name         TEXT REFERENCES clean.category_translation (product_category_name),
    product_category_name_english TEXT NOT NULL,
    product_name_length           INTEGER,   -- source spelling "lenght" corrected
    product_description_length    INTEGER,
    product_photos_qty            INTEGER,
    product_weight_g              INTEGER,
    product_length_cm             INTEGER,
    product_height_cm             INTEGER,
    product_width_cm              INTEGER
);

CREATE TABLE clean.geolocation (
    geolocation_zip_code_prefix  TEXT PRIMARY KEY,
    geolocation_lat              DOUBLE PRECISION,
    geolocation_lng              DOUBLE PRECISION,
    geolocation_city             TEXT,
    geolocation_state            TEXT
);

CREATE TABLE clean.orders (
    order_id                       TEXT PRIMARY KEY,
    customer_id                    TEXT NOT NULL REFERENCES clean.customers (customer_id),
    order_status                   TEXT NOT NULL,
    order_purchase_timestamp       TIMESTAMP NOT NULL,
    order_approved_at              TIMESTAMP,
    order_delivered_carrier_date   TIMESTAMP,
    order_delivered_customer_date  TIMESTAMP,
    order_estimated_delivery_date  TIMESTAMP,
    CONSTRAINT chk_order_status CHECK (order_status IN
        ('created','approved','invoiced','processing','shipped',
         'delivered','unavailable','canceled'))
);

CREATE TABLE clean.order_items (
    order_id             TEXT NOT NULL REFERENCES clean.orders (order_id),
    order_item_id        INTEGER NOT NULL,
    product_id           TEXT NOT NULL REFERENCES clean.products (product_id),
    seller_id            TEXT NOT NULL REFERENCES clean.sellers (seller_id),
    shipping_limit_date  TIMESTAMP,
    price                NUMERIC(10,2) NOT NULL CHECK (price >= 0),
    freight_value        NUMERIC(10,2) NOT NULL CHECK (freight_value >= 0),
    PRIMARY KEY (order_id, order_item_id)
);

CREATE TABLE clean.order_payments (
    order_id              TEXT NOT NULL REFERENCES clean.orders (order_id),
    payment_sequential    INTEGER NOT NULL,
    payment_type          TEXT NOT NULL,
    payment_installments  INTEGER,
    payment_value         NUMERIC(10,2) NOT NULL CHECK (payment_value >= 0),
    PRIMARY KEY (order_id, payment_sequential)
);

-- One review per order after deduplication; review_id itself is NOT unique
CREATE TABLE clean.order_reviews (
    order_id                 TEXT PRIMARY KEY REFERENCES clean.orders (order_id),
    review_id                TEXT NOT NULL,
    review_score             INTEGER NOT NULL CHECK (review_score BETWEEN 1 AND 5),
    review_comment_title     TEXT,
    review_comment_message   TEXT,
    review_creation_date     TIMESTAMP,
    review_answer_timestamp  TIMESTAMP
);



-- ---------------------------------------------------------------------
-- SECTION 3: POPULATE clean.* FROM raw.* WITH CLEANING RULES
-- ---------------------------------------------------------------------

-- Rule: add the 2 categories missing from the translation file (found in EDA Block F)
INSERT INTO clean.category_translation (product_category_name, product_category_name_english)
SELECT product_category_name, product_category_name_english FROM raw.category_translation;

INSERT INTO clean.category_translation (product_category_name, product_category_name_english) VALUES
    ('pc_gamer', 'pc_gamer'),
    ('portateis_cozinha_e_preparadores_de_alimentos', 'portable_kitchen_and_food_preparers');

-- Rule: pad zip prefixes to 5 digits; trim and lower-case city, upper-case state
INSERT INTO clean.customers
SELECT customer_id,
       customer_unique_id,
       LPAD(customer_zip_code_prefix, 5, '0'),
       LOWER(TRIM(customer_city)),
       UPPER(TRIM(customer_state))
FROM raw.customers;

INSERT INTO clean.sellers
SELECT seller_id,
       LPAD(seller_zip_code_prefix, 5, '0'),
       LOWER(TRIM(seller_city)),
       UPPER(TRIM(seller_state))
FROM raw.sellers;

-- Rule: null category becomes 'unknown'; fix the misspelled column names
INSERT INTO clean.products
SELECT p.product_id,
       p.product_category_name,
       COALESCE(t.product_category_name_english, 'unknown'),
       p.product_name_lenght,
       p.product_description_lenght,
       p.product_photos_qty,
       p.product_weight_g,
       p.product_length_cm,
       p.product_height_cm,
       p.product_width_cm
FROM raw.products p
LEFT JOIN clean.category_translation t USING (product_category_name);

-- Rule: collapse geolocation to ONE row per zip prefix (avoids the fan-out)
INSERT INTO clean.geolocation
SELECT LPAD(geolocation_zip_code_prefix, 5, '0'),
       AVG(geolocation_lat),
       AVG(geolocation_lng),
       MODE() WITHIN GROUP (ORDER BY LOWER(TRIM(geolocation_city))),
       MODE() WITHIN GROUP (ORDER BY UPPER(TRIM(geolocation_state)))
FROM raw.geolocation
GROUP BY LPAD(geolocation_zip_code_prefix, 5, '0');

-- Rule: orders loaded as-is; date anomalies are kept and flagged in Phase 4, not edited
INSERT INTO clean.orders
SELECT order_id, customer_id, order_status, order_purchase_timestamp,
       order_approved_at, order_delivered_carrier_date,
       order_delivered_customer_date, order_estimated_delivery_date
FROM raw.orders;

INSERT INTO clean.order_items
SELECT order_id, order_item_id, product_id, seller_id,
       shipping_limit_date, price, freight_value
FROM raw.order_items;

-- Rule: payments kept as-is (including the 3 'not_defined' rows with value 0)
INSERT INTO clean.order_payments
SELECT order_id, payment_sequential, payment_type,
       payment_installments, payment_value
FROM raw.order_payments;

-- Rule: keep ONE review per order: the most recently answered one
INSERT INTO clean.order_reviews
SELECT order_id, review_id, review_score, review_comment_title,
       review_comment_message, review_creation_date, review_answer_timestamp
FROM (
    SELECT r.*,
           ROW_NUMBER() OVER (
               PARTITION BY order_id
               ORDER BY review_answer_timestamp DESC NULLS LAST,
                        review_creation_date   DESC NULLS LAST,
                        review_id
           ) AS rn
    FROM raw.order_reviews r
) ranked
WHERE rn = 1;

COMMIT;

-- Indexes on columns used for joins and filters in later phases
CREATE INDEX idx_customers_unique_id ON clean.customers (customer_unique_id);
CREATE INDEX idx_orders_customer     ON clean.orders (customer_id);
CREATE INDEX idx_orders_purchase_ts  ON clean.orders (order_purchase_timestamp);
CREATE INDEX idx_items_product       ON clean.order_items (product_id);
CREATE INDEX idx_items_seller        ON clean.order_items (seller_id);
ANALYZE;



-- ---------------------------------------------------------------------
-- SECTION 4: POST-CLEANING AUDIT
-- ---------------------------------------------------------------------

-- 4A. Row count reconciliation: every difference must have a reason
SELECT 'customers' AS tbl,
       (SELECT COUNT(*) FROM raw.customers)   AS raw_rows,
       (SELECT COUNT(*) FROM clean.customers) AS clean_rows,
       'no change expected' AS expected
UNION ALL SELECT 'sellers',
       (SELECT COUNT(*) FROM raw.sellers), (SELECT COUNT(*) FROM clean.sellers), 'no change expected'
UNION ALL SELECT 'products',
       (SELECT COUNT(*) FROM raw.products), (SELECT COUNT(*) FROM clean.products), 'no change expected'
UNION ALL SELECT 'orders',
       (SELECT COUNT(*) FROM raw.orders), (SELECT COUNT(*) FROM clean.orders), 'no change expected'
UNION ALL SELECT 'order_items',
       (SELECT COUNT(*) FROM raw.order_items), (SELECT COUNT(*) FROM clean.order_items), 'no change expected'
UNION ALL SELECT 'order_payments',
       (SELECT COUNT(*) FROM raw.order_payments), (SELECT COUNT(*) FROM clean.order_payments), 'no change expected'
UNION ALL SELECT 'order_reviews',
       (SELECT COUNT(*) FROM raw.order_reviews), (SELECT COUNT(*) FROM clean.order_reviews),
       'fewer: one review kept per order'
UNION ALL SELECT 'geolocation',
       (SELECT COUNT(*) FROM raw.geolocation), (SELECT COUNT(*) FROM clean.geolocation),
       'collapsed to one row per zip prefix'
UNION ALL SELECT 'category_translation',
       (SELECT COUNT(*) FROM raw.category_translation), (SELECT COUNT(*) FROM clean.category_translation),
       'plus 2 manual rows';

-- 4B. Measures must not have changed
SELECT (SELECT SUM(price) FROM raw.order_items)   AS raw_item_revenue,
       (SELECT SUM(price) FROM clean.order_items) AS clean_item_revenue;

-- 4C. Product categories: how many 'unknown', and nothing untranslated
SELECT product_category_name_english, COUNT(*) AS products
FROM clean.products
WHERE product_category_name_english = 'unknown'
GROUP BY 1;

-- 4D. Order-level reconciliation: items + freight vs what customers paid
WITH item_totals AS (
    SELECT order_id, SUM(price + freight_value) AS items_plus_freight
    FROM clean.order_items GROUP BY order_id
),
pay_totals AS (
    SELECT order_id, SUM(payment_value) AS paid
    FROM clean.order_payments GROUP BY order_id
)
SELECT COUNT(*) AS orders_compared,
       COUNT(*) FILTER (WHERE ABS(i.items_plus_freight - p.paid) < 0.01)  AS matching,
       COUNT(*) FILTER (WHERE ABS(i.items_plus_freight - p.paid) >= 0.01) AS mismatching,
       ROUND(100.0 * COUNT(*) FILTER (WHERE ABS(i.items_plus_freight - p.paid) >= 0.01)
             / COUNT(*), 2) AS pct_mismatching
FROM item_totals i JOIN pay_totals p USING (order_id);

-- 4E. The ten biggest mismatches (to understand what causes them)
WITH item_totals AS (
    SELECT order_id, SUM(price + freight_value) AS items_plus_freight
    FROM clean.order_items GROUP BY order_id
),
pay_totals AS (
    SELECT order_id, SUM(payment_value) AS paid, MAX(payment_installments) AS max_installments
    FROM clean.order_payments GROUP BY order_id
)
SELECT order_id, items_plus_freight, paid,
       ROUND(paid - items_plus_freight, 2) AS difference, max_installments
FROM item_totals i JOIN pay_totals p USING (order_id)
WHERE ABS(i.items_plus_freight - p.paid) >= 0.01
ORDER BY ABS(paid - items_plus_freight) DESC
LIMIT 10;

