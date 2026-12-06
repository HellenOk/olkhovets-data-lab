*[Українська версія (README.md)](README.md)*

# Store Analytics Platform in Microsoft Fabric

## 1. Architecture

The goal of this project is to consolidate data from the **ShopDB** electronics online store operating in Ukraine and Poland to analyze sales and payments in a single currency (**USD**), built on the **Medallion Architecture (Bronze → Silver → Gold)** and a **Direct Lake** semantic model.

```mermaid
flowchart TD
    PG["PostgreSQL: shop_db, schema shop, 17 tables"] --> BR["lh_bronze<br/>(pl_bronze + ctl_tables)"]
    NBU["NBU API: USD and PLN"] --> BR
    BR --> SL["lh_silver<br/>(nb_silver_transform: cleaning, MERGE, exchange_rates)"]
    SL --> GL["lh_gold<br/>(nb_gold_star_schema: 6 Dim + 2 Fact in USD)"]
    GL --> SM["sm_shop_analytics<br/>(Direct Lake + 5 DAX measures)"]
```

### Solution Components

* **Lakehouses:** `lh_bronze` (raw data and metadata), `lh_silver` (cleaned and deduplicated entities), `lh_gold` (Star Schema data mart).
* **Pipelines:**
  * `pl_bronze` — metadata-driven pipeline ingesting 17 tables from PostgreSQL and USD/PLN exchange rates from the NBU REST API.
  * `pl_main` — master orchestrator (`Run_Bronze` → `Run_Silver` → `Run_Gold`) with a retry policy (`Retry = 2`) and a daily schedule (`06:00 UTC`).
* **Notebooks (PySpark):**
  * `nb_init_control_table` — initializes the `dbo.ctl_tables` control table.
  * `nb_update_control_table` — updates ingestion logs (`last_loaded_at`, `last_rows`, `last_watermark`).
  * `nb_silver_transform` — cleans, deduplicates, forward-fills NBU rates for weekends/holidays, and performs idempotent merges (`MERGE`).
  * `nb_gold_star_schema` — builds dimensions, converts revenue and payments into **USD**, and validates referential integrity.
* **Semantic Model:** `sm_shop_analytics` (**Direct Lake** mode) with 8 tables, `1:*` relationships, and 5 DAX business measures.

---

## 2. Engineering Design Rationale

### Bronze Ingestion Strategy (`ctl_tables`)
* **Incremental (`updated_at` / `created_at`):** applied to large transactional tables (`orders`, `customers`, `customer_addresses`) where records are updated or continuously appended. This minimizes source database load and speeds up daily runs.
* **Full (`Overwrite`):** applied to reference tables (`countries`, `regions`, `cities`, `carriers`, `pickup_points`, `brands`, `categories`, `products`, `product_prices`) and event tables without modification timestamps, ensuring catalog and pricing accuracy.
* **Metadata-Driven Control:** any table can be enabled or disabled via the `is_active` flag in `ctl_tables` without modifying the pipeline itself.

### Cleaning & Idempotency in Silver
* **NBU Exchange Rates (`exchange_rates`):** unified USD and PLN feeds and standardized date and numeric types (`decimal(18,6)`). Since the NBU does not publish rates on weekends and public holidays, a window function (`last(..., ignorenulls=True)`) is used to forward-fill gaps with the latest official rate.
* **Idempotency (`DeltaTable.merge`):** all 17 entities undergo whitespace trimming (`trim`), deduplication by business key, and `MERGE` operations checking for changes in non-key attributes. Re-running the pipeline with identical data does not alter row counts.

### Gold Data Model (Star Schema) & Currency Conversion

```mermaid
erDiagram
    dim_date ||--o{ fact_payments : "date_key"
    dim_customer ||--o{ fact_payments : "customer_id"

    dim_date ||--o{ fact_sales : "date_key"
    dim_customer ||--o{ fact_sales : "customer_id"
    dim_product ||--o{ fact_sales : "product_id"
    dim_geography ||--o{ fact_sales : "city_id"
    dim_carrier ||--o{ fact_sales : "carrier_id"
    dim_order_profile ||--o{ fact_sales : "order_profile_key"
```

| Table | Granularity | Core Content |
| :--- | :--- | :--- |
| **`fact_sales`** | Order line item | Dimension keys, order ID, status, quantity, amount in local currency and USD |
| **`fact_payments`** | Payment or refund | Date and customer keys, order ID, payment type and method, status, amount in local currency and USD |
| **`dim_date`** | Calendar day | Year, quarter, month, day of week, weekend flag (`is_weekend`) |
| **`dim_customer`** | Customer | Name, country, registration date, calculated age group (`age_group`) |
| **`dim_product`** | Product | SKU, product name, brand, category, and parent category |
| **`dim_geography`** | City | City, region/voivodeship, country, currency code (`UAH` / `PLN`) |
| **`dim_carrier`** | Carrier | Delivery service name (Nova Poshta, InPost, etc.) |
| **`dim_order_profile`** | Order profile | Combination of payment method, installment count, and delivery type |

* **Orphan Protection:** a default placeholder row (`-1` / `Unknown`) is added to every dimension to prevent missing foreign keys in fact tables.
* **USD Conversion:** amounts for Ukraine (`UAH`) are converted via `amount_uah / usd_uah`, and for Poland (`PLN`) via the cross-rate `(amount_pln * pln_uah) / usd_uah` on the transaction date.
* **Data Integrity:** verified via `LEFT ANTI JOIN` between fact tables and all dimensions (`0` orphan records).

---

## 3. Direct Lake Semantic Model & DAX Measures

The `sm_shop_analytics` model runs in **Direct Lake** mode directly over `lh_gold` Delta tables without duplicating data into Import memory.

Key business measures (excluding cancelled and returned orders):
* `Total Revenue USD` — net revenue in US dollars.
* `Orders Count` — distinct count of completed orders.
* `Average Order Value USD` — average order value in US dollars.
* `Items Sold` — total number of product units sold.
* `Cancelled Orders Share` — percentage of cancelled or returned orders.

---

## 4. Verification & Screenshots

The `screenshots/` folder contains verification artifacts for all pipeline stages:
1. `01_bronze_disable_table_test.png` — disabling a table via `ctl_tables` (`FilteredItemsCount: 16`).
2. `02_bronze_ctl_tables_populated.png` — populated metadata log after Bronze ingestion.
3. `03_silver_merge_idempotency.png` — repeated Silver run via `MERGE` with unchanged row counts.
4. `04_gold_star_integrity.png` — fact table creation and referential integrity check (`0` orphans).
5. `05_main_pipeline_schedule.png` and `05_main_pipeline_orchestration.png` — `pl_main` orchestrator and daily schedule.
6. `06_main_pipeline_succeeded.png` — successful end-to-end run of `pl_main`.
7. `07_semantic_model_diagram.png` — `1:*` relationship diagram and DAX measures in `sm_shop_analytics`.

---

## 5. Key Architectural Decisions

* **Metadata-Driven Loop (`ctl_tables`) & Disabling Deletion Vectors:** instead of building 17 separate activities, a single `ForEach` loop driven by the `ctl_tables` Delta table is used. `delta.enableDeletionVectors` is disabled on this table so the Fabric Pipeline `Lookup` activity reliably reads metadata after SQL `UPDATE` statements.
* **Splitting `Incremental` vs. `Full` by Timestamp Availability:** tables lacking a reliable modification column (`product_prices`, `order_status_history`, etc.) use full overwrite (`Overwrite`), as their volume is small and full ingestion eliminates the risk of missing updated records.
* **PLN Cross-Rate & NBU Forward Fill:** since the NBU API only provides rates against UAH and only on business days, a continuous calendar is generated in Silver with forward-filling of the latest known rate over weekends, while PLN is converted to USD via the UAH cross-rate on the transaction date.
* **Junk Dimension (`dim_order_profile`):** low-cardinality order attributes (`payment_method`, `installments_count`, `delivery_type`) are extracted from `fact_sales` into a dedicated mini-dimension to reduce the width of the fact table.
* **Orchestrator Retry Policy (`Retry = 2`):** automated retries with a delay are configured for `pl_main` activities to handle transient unavailability of the external NBU REST API or the training PostgreSQL server.
