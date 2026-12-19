SELECT
    sale_id::integer AS sale_id,
    sale_date::date AS sale_date,
    NULLIF(TRIM(delivery_date), '')::date AS delivery_date,
    brand,
    model,
    customer_id::integer AS customer_id,
    showroom,
    payment_type,
    sale_price::integer AS sale_price,
    discount::integer AS discount
FROM {{ source('raw', 'sales') }}
