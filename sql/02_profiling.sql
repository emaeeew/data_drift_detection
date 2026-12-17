/*
 * Диапазон возрастов клиентов и количество уникальных
 * записей
 */
SELECT
    COUNT(*) AS total_rows,
    COUNT(DISTINCT age) AS unique_ages,
    MIN(age) AS min_age,
    MAX(age) AS max_age
FROM raw_bank_marketing;


/*
 * Количество уникальных значений для каждого признака
 */
SELECT
    COUNT(*) AS total_rows,
    COUNT(DISTINCT age) AS age_unique,
    COUNT(DISTINCT campaign) AS campaign_unique,
    COUNT(DISTINCT euribor3m) AS euribor_unique,
    COUNT(DISTINCT emp_var_rate) AS emp_var_rate_unique,
    COUNT(DISTINCT cons_price_idx) AS cons_price_idx_unique,
    COUNT(DISTINCT cons_conf_idx) AS cons_conf_idx_unique,
    COUNT(DISTINCT nr_employed) AS nr_employed_unique
FROM raw_bank_marketing;


/*
 * Наиболее частое значение каждого признака и его доля в датасете
 */
WITH feature_values AS (
    SELECT v.feature, v.value
    FROM raw_bank_marketing b
    CROSS JOIN LATERAL (
        VALUES
            ('age', b.age),
            ('campaign', b.campaign),
            ('euribor3m', b.euribor3m),
            ('emp_var_rate', b.emp_var_rate),
            ('cons_price_idx', b.cons_price_idx),
            ('cons_conf_idx', b.cons_conf_idx),
            ('nr_employed', b.nr_employed)
    ) AS v(feature, value)
),
counts AS (
    SELECT
        feature,
        value,
        COUNT(*) AS value_count
    FROM feature_values
    GROUP BY feature, value
),
ranked AS (
    SELECT
        *,
        ROW_NUMBER() OVER (
            PARTITION BY feature
            ORDER BY value_count DESC
        ) AS rn,
        SUM(value_count) OVER (
            PARTITION BY feature
        ) AS total_count
    FROM counts
)
SELECT
    feature,
    value AS dominant_value,
    value_count,
    ROUND(100.0 * value_count / total_count, 2) AS dominant_share_pct
FROM ranked
WHERE rn = 1
ORDER BY feature;


/*
 * Провекра, как закодировано «отсутствие предыдущего контакта» 
 * (pdays = 999) и долю клиентов, с которыми ранее не связывались 
 * (previous = 0). Нужно для решения, считать ли эти значения 
 * пропусками или отдельной категорией.
 */
SELECT
    COUNT(*) AS total_rows,
    COUNT(*) FILTER (WHERE pdays = '999') AS pdays_999_count,
    ROUND(
        100.0 * COUNT(*) FILTER (WHERE pdays = '999') / COUNT(*),
        2
    ) AS pdays_999_pct,
    COUNT(*) FILTER (WHERE previous = '0') AS previous_zero_count,
    ROUND(
        100.0 * COUNT(*) FILTER (WHERE previous = '0') / COUNT(*),
        2
    ) AS previous_zero_pct
FROM raw_bank_marketing;


/*
 * Распределение записей по месяцам
 */
SELECT
    month,
    COUNT(*) AS rows_count
FROM raw_bank_marketing
GROUP BY month
ORDER BY CASE month
    WHEN 'jan' THEN 1
    WHEN 'feb' THEN 2
    WHEN 'mar' THEN 3
    WHEN 'apr' THEN 4
    WHEN 'may' THEN 5
    WHEN 'jun' THEN 6
    WHEN 'jul' THEN 7
    WHEN 'aug' THEN 8
    WHEN 'sep' THEN 9
    WHEN 'oct' THEN 10
    WHEN 'nov' THEN 11
    WHEN 'dec' THEN 12
END;