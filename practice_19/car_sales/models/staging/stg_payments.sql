SELECT
    payment_id::integer AS payment_id,
    sale_id::integer AS sale_id,
    payment_date::date AS payment_date,
    amount::integer AS amount,
    payment_kind,
    customer_id::integer AS customer_id,
    showroom,
    brand,
    model,
    loaded_at
FROM {{ source('raw', 'payments') }}
