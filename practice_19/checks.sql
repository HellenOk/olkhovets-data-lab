-- Завдання 2.2
-- view

-- Завдання 3.2
-- 11

-- Завдання 4
SELECT
    brand,
    SUM(revenue) AS total_revenue
FROM analytics.brand_monthly_revenue
GROUP BY brand
ORDER BY total_revenue DESC;
-- Škoda

-- Завдання 5
-- dim_car, dim_showroom
-- так
