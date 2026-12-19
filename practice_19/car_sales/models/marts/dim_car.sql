WITH all_cars AS (
    SELECT DISTINCT brand, model FROM {{ ref('stg_sales') }}
    UNION
    SELECT DISTINCT brand, model FROM {{ ref('stg_payments') }}
)
SELECT
    ROW_NUMBER() OVER (ORDER BY brand, model) AS car_key,
    brand,
    model
FROM all_cars
