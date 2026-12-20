# EDA Findings (Phase 2)

## Table grain
- `raw.order_items`: 112,650 rows across 98,666 orders (max 21 items per order); `(order_id, order_item_id)` is unique; 1,278 orders span multiple sellers.
- `raw.orders` and `raw.customers`: 99,441 rows each.
- `raw.order_payments`: 103,886 rows (up to 29 payments per order).
- `raw.order_reviews`: 99,224 rows, 98,410 distinct `review_id`, 98,673 reviewed orders.
- `raw.geolocation`: 1,000,163 rows across 19,015 distinct zip prefixes.

## Customer identity (customer_id vs customer_unique_id)
- `customer_id` is per-order (99,441 distinct values), whereas `customer_unique_id` represents a real person (96,096 distinct values).

## Repeat purchase behaviour
- 93,099 customers (96.88%) placed 1 order, 2,745 (2.86%) placed 2, and repeat purchases drop sharply (max 17 orders). Retention/churn logic in Phase 7 must account for this one-time baseline.

## Order status and time coverage
- 96,478 of 99,441 orders are `delivered`.
- Coverage runs from 2016-09-04 to 2018-10-17, peaking in Nov 2017 (7,544 orders) and tapering off in Sep–Oct 2018 (16 and 4).
- 775 orders have no items (603 `unavailable`, 164 `canceled`, 5 `created`, 2 `invoiced`, 1 `shipped`).

## Join traps (fan-out) discovered
- Direct item revenue is 13,591,643.70, while joining `order_items` to `order_payments` on `order_id` inflates it to 14,209,115.34 (~4.5% overstatement) due to multi-payment orders.
- Payment totals by type: `credit_card` (12,542,084.19), `boleto` (2,869,361.27), `voucher` (379,436.87), `debit_card` (217,989.79), `not_defined` (0).

## Data quality issues to fix in Phase 3
- `orders`: 160 missing `order_approved_at`, 2,965 missing `order_delivered_customer_date`.
- `products`: 610 `NULL` categories; 2 untranslated categories (`portateis cozinha e preparadores de alimentos`, `pc_gamer`).
- `order_reviews` and `geolocation`: non-unique keys require deduplication or pre-aggregation before joining.

## Decisions carried into Phase 4
- Use **order-item** (`order_id`, `order_item_id`) as the primary fact table grain so multi-item and multi-seller (1,278) orders remain intact without losing item-level price/freight.
- Keep payments and reviews separate or pre-aggregated prior to joining to prevent fan-out.