# Cleaning Rules (Phase 3)

Pipeline: `raw` (untouched source) -> `clean` (typed, constrained, deduplicated).
Built by `sql/01_data_cleaning_schema.sql`. Full run output: `docs/phase3_run_log.txt`.
Two follow-up checks run after the main script: `sql/01a_followup_checks.sql`.

## Rules applied

| # | Issue found | Evidence | Rule applied | Rows affected |
|---|---|---|---|---|
| 1 | Reviews: several per order | check 1A | keep the latest answered review per order | 551 removed (`99,224` -> `98,673`, across `547` orders) |
| 2 | Geolocation: many rows per zip prefix | EDA Block F | one row per zip prefix (average coordinates, most common city and state) | `1,000,163` -> `19,015` |
| 3 | 2 categories missing from the translation file | EDA Block F | added manual translation rows | `2` (`pc_gamer`, `portateis_cozinha_e_preparadores_de_alimentos`) |
| 4 | Products with no category | EDA Block F | labelled `'unknown'` instead of dropping | `610` |
| 5 | Zip prefix length and text consistency (preventive) | check 1E, follow-up zip check | pad zip prefixes to 5 digits; trim and standardise case of city and state | `0` zip prefixes padded (customers, sellers and geolocation are already length 5); text changes not counted |
| 6 | Misspelled source columns | source file | renamed in `clean.products` | `2` columns (`product_name_lenght` -> `product_name_length`, `product_description_lenght` -> `product_description_length`) |
| 7 | Date anomalies in orders | check 1D | kept, to be flagged in Phase 4 | `166` pickup before purchase, `23` delivery before pickup, `8` delivered with no delivery date, `6` not delivered but has a delivery date |
| 8 | `not_defined` payments with value 0 | EDA Block E | kept as in the source | `3` |

## Validation results (audit)

| Table | Raw rows | Clean rows | Reason for difference |
|---|---|---|---|
| customers | 99,441 | 99,441 | none |
| sellers | 3,095 | 3,095 | none |
| products | 32,951 | 32,951 | none |
| orders | 99,441 | 99,441 | none |
| order_items | 112,650 | 112,650 | none |
| order_payments | 103,886 | 103,886 | none |
| order_reviews | 99,224 | 98,673 | one review kept per order |
| geolocation | 1,000,163 | 19,015 | collapsed to one row per zip prefix |
| category_translation | 71 | 73 | 2 manual rows added |

- **Revenue:** `SUM(price)` is `13,591,643.70` in both `raw.order_items` and `clean.order_items` (check 4B).
- **Categories:** exactly `610` products are labelled `'unknown'` (check 4C), matching the null count from EDA.
- **Constraints:** every primary key, foreign key and CHECK constraint held on load, and the transaction committed.
- **Order-level reconciliation (check 4D):** `98,665` orders compared, `98,089` match to the cent, `576` differ (`0.58%`).

## Order-to-payment mismatch analysis

For each order, `items_plus_freight` (item price + freight) was compared with `paid` (sum of payments). The `576` orders that differ by `0.01` or more were then grouped by installment band and voucher use (`sql/01a_followup_checks.sql`):

| Installment band | Has voucher | Orders | Mismatching | % mismatching |
|---|---|---|---|---|
| 1 (single payment) | no | 44,773 | 124 | 0.28 |
| 1 (single payment) | yes | 3,052 | 10 | 0.33 |
| 2-5 | no | 34,365 | 210 | 0.61 |
| 2-5 | yes | 507 | 3 | 0.59 |
| 6+ | no | 15,761 | 226 | 1.43 |
| 6+ | yes | 207 | 3 | 1.45 |

Findings:
- The mismatch rate rises with the number of installments: `0.28%` for single payments, `0.61%` for 2-5 installments and `1.43%` for 6 or more.
- Orders with 6+ installments are `16.2%` of compared orders but `39.8%` of the mismatches. Even so, `98.57%` of orders in that band match to the cent.
- Voucher use does not change the rate in any band, so vouchers do not explain the mismatches. A voucher is itself recorded as a payment and counted in `paid`.
- `134` mismatches are on single-payment orders, so installments cannot be the only cause.
- The pattern is consistent with installment-related charges on some credit card purchases, but this is an association and the cause was not confirmed. The cause of the remaining mismatches, including underpayments such as `-51.62`, is unknown.
- The same reconciliation run on the `raw` tables gives the same result (`98,665` orders compared, `576` mismatching), so the mismatches exist in the source data and were not introduced by the cleaning step. Total item revenue is also unchanged (check 4B).

## Things deliberately NOT changed

- **Order-to-payment mismatches:** the `576` orders are kept as they are and will be flagged in Phase 4. Editing amounts without knowing the cause would be inventing data.
- **Date anomalies (check 1D):** the `166`, `23`, `8` and `6` rows are kept and flagged in Phase 4, not corrected.
- **Product weight anomalies (check 1C):** `4` products with `product_weight_g = 0` and `2` with `NULL` weight were left as-is rather than imputed.
- **Zero-value `not_defined` payments:** kept so payment totals and row counts stay faithful to the source.
- **Order with items but no payment record:** `98,666` orders have items, but only `98,665` have both items and payments, so one order with items has no payment row. It is kept.

## Open questions for Phase 4

- Which boolean flags should go on the order/delivery dimension or the fact table for the 1D anomalies (`166`, `23`, `8`, `6`)?
- Should revenue measures use `price` and `freight_value` from `order_items`, `payment_value` from `order_payments`, or both, with a `payment_mismatch_flag` for the `576` orders?
- Do the `4` zero-weight and `2` null-weight products need a separate shipping-quality flag?
- How should the one order with items but no payment be represented (for example NULL payment amount plus a flag)?