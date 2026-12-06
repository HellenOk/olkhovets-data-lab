# Аналітична платформа магазину в Microsoft Fabric

## 1. Архітектура

Мета проєкту — об'єднати дані інтернет-магазину електроніки **ShopDB** в Україні та Польщі для аналітики продажів і платежів у єдиній валюті (**USD**) на базі архітектури **Medallion (Bronze → Silver → Gold)** та семантичної моделі **Direct Lake**.

```mermaid
flowchart TD
    PG["PostgreSQL: shop_db, схема shop, 17 таблиць"] --> BR["lh_bronze<br/>(pl_bronze + ctl_tables)"]
    NBU["API НБУ: USD та PLN"] --> BR
    BR --> SL["lh_silver<br/>(nb_silver_transform: очищення, MERGE, exchange_rates)"]
    SL --> GL["lh_gold<br/>(nb_gold_star_schema: 6 Dim + 2 Fact у USD)"]
    GL --> SM["sm_shop_analytics<br/>(Direct Lake + 5 DAX-мір)"]
```

### Компоненти рішення
* **Lakehouses:** `lh_bronze` (сирі дані та метадані), `lh_silver` (очищені та дедупліковані сутності), `lh_gold` (вітрина даних за схемою «Зірка»).
* **Pipelines:**
  * `pl_bronze` — метадано-керований конвеєр завантаження 17 таблиць із PostgreSQL та курсів USD/PLN із REST API НБУ.
  * `pl_main` — головний оркестратор (`Run_Bronze` → `Run_Silver` → `Run_Gold`) із політикою повторних спроб (`Retry = 2`) та щоденним розкладом (`06:00 UTC`).
* **Notebooks (PySpark):**
  * `nb_init_control_table` — ініціалізація таблиці керування `dbo.ctl_tables`.
  * `nb_update_control_table` — оновлення журналів завантаження (`last_loaded_at`, `last_rows`, `last_watermark`).
  * `nb_silver_transform` — очищення, дедуплікація, заповнення курсів НБУ на вихідні дні та ідемпотентне злиття (`MERGE`).
  * `nb_gold_star_schema` — побудова вимірів, розрахунок виручки та платежів у єдиній валюті **USD**, перевірка цілісності ключів.
* **Semantic Model:** `sm_shop_analytics` (режим **Direct Lake**) із 8 таблицями, зв'язками `1:*` та 5 бізнес-мірами DAX.

---

## 2. Обґрунтування інженерних рішень

### Стратегія завантаження в Bronze (`ctl_tables`)
* **Incremental (`updated_at` / `created_at`):** застосовано для великих транзакційних таблиць (`orders`, `customers`, `customer_addresses`), де записи оновлюються або постійно додаються. Це мінімізує навантаження на джерело та прискорює щоденне завантаження.
* **Full (`Overwrite`):** застосовано для довідників (`countries`, `regions`, `cities`, `carriers`, `pickup_points`, `brands`, `categories`, `products`, `product_prices`) та таблиць подій без поля модифікації, що гарантує актуальність змін у каталозі та цінах.
* **Метадано-керованість:** увімкнення чи вимкнення будь-якої таблиці відбувається через прапорець `is_active` у `ctl_tables` без редагування самого конвеєра.

### Очищення та ідемпотентність у Silver
* **Курси валют НБУ (`exchange_rates`):** об'єднано потоки USD та PLN, приведено типи дат і чисел (`decimal(18,6)`). Оскільки НБУ не публікує курси у вихідні та святкові дні, застосовано віконну функцію (`last(..., ignorenulls=True)`) для заповнення пропусків останнім офіційним курсом.
* **Ідемпотентність (`DeltaTable.merge`):** усі 17 сутностей проходять очищення від зайвих пробілів (`trim`), дедуплікацію за бізнес-ключем і зливаються через `MERGE` з перевіркою змін у неключових атрибутах. Повторний запуск не змінює кількість рядків.

### Модель даних Gold (Star Schema) та валютний перерахунок
* **Виміри (6 таблиць):** `dim_date`, `dim_geography` (місто → регіон → країна), `dim_product` (товар → бренд → категорія та батьківська категорія), `dim_customer` (із розрахунком вікової групи `age_group`), `dim_carrier`, `dim_order_profile` (junk dimension: спосіб оплати, розстрочка, тип доставки). У кожен вимір додано рядок-заглушку (`-1` / `Unknown`) для захисту від втрати фактів.
* **Таблиці фактів (2 таблиці):** `fact_sales` (рівень позицій замовлення) та `fact_payments` (платежі та повернення).
* **Перерахунок у USD:** суми для України (`UAH`) конвертуються через `amount_uah / usd_uah`, а для Польщі (`PLN`) — через крос-курс `(amount_pln * pln_uah) / usd_uah` на дату операції.
* **Цілісність даних:** перевірена через `LEFT ANTI JOIN` між фактами та всіма вимірами (0 «сиріт»).

---

## 3. Семантична модель Direct Lake та DAX-міри

Модель `sm_shop_analytics` працює в режимі **Direct Lake** поверх Delta-таблиць `lh_gold` без дублювання даних в пам'ять Import-режиму.

Ключові бізнес-міри (без урахування скасованих та повернутих замовлень):
* `Total Revenue USD` — чиста виручка в доларах США.
* `Orders Count` — кількість унікальних виконаних замовлень.
* `Average Order Value USD` — середній чек у доларах США.
* `Items Sold` — загальна кількість проданих одиниць товару.
* `Cancelled Orders Share` — частка скасованих або повернутих замовлень.

---

## 4. Підтвердження роботи (скріншоти)

У папці `screenshots/` наведено підтвердження всіх етапів:
1. `01_bronze_disable_table_test.png` — перевірка вимкнення таблиці через `ctl_tables` (`FilteredItemsCount: 16`).
2. `02_bronze_ctl_tables_populated.png` — заповнений журнал метаданих після завантаження Bronze.
3. `03_silver_merge_idempotency.png` — повторний запуск Silver через `MERGE` без зміни кількості рядків.
4. `04_gold_star_integrity.png` — створення таблиць фактів і перевірка посилальної цілісності (0 сиріт).
5. `05_main_pipeline_schedule.png` та `05_main_pipeline_orchestration.png` — оркестратор `pl_main` та щоденний розклад.
6. `06_main_pipeline_succeeded.png` — успішний повний прогін `pl_main`.
7. `07_semantic_model_diagram.png` — схема зв'язків `1:*` та DAX-міри у `sm_shop_analytics`.
