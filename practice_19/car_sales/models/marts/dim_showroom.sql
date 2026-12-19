WITH all_showrooms AS (
    SELECT DISTINCT showroom FROM {{ ref('stg_sales') }}
    UNION
    SELECT DISTINCT showroom FROM {{ ref('stg_payments') }}
)
SELECT
    ROW_NUMBER() OVER (ORDER BY s.showroom) AS showroom_key,
    s.showroom,
    r.region
FROM all_showrooms s
LEFT JOIN {{ ref('showrooms') }} r
    ON s.showroom = r.showroom
