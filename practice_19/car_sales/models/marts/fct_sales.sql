SELECT
    s.sale_id,
    s.sale_date,
    s.delivery_date,
    c.car_key,
    sh.showroom_key,
    s.customer_id,
    s.payment_type,
    s.sale_price,
    s.discount
FROM {{ ref('stg_sales') }} s
LEFT JOIN {{ ref('dim_car') }} c
    ON s.brand = c.brand AND s.model = c.model
LEFT JOIN {{ ref('dim_showroom') }} sh
    ON s.showroom = sh.showroom
