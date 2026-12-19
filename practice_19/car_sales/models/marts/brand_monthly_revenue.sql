SELECT
    c.brand,
    DATE_TRUNC('month', f.sale_date)::date AS sales_month,
    COUNT(f.sale_id) AS cars_sold,
    SUM(f.sale_price) AS revenue
FROM {{ ref('fct_sales') }} f
JOIN {{ ref('dim_car') }} c
    ON f.car_key = c.car_key
GROUP BY
    c.brand,
    DATE_TRUNC('month', f.sale_date)::date
