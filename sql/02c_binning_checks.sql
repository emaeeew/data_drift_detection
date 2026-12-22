-- Q1. Сколько бинов даёт квантильный режим (на всём датасете как прокси Reference)
WITH fv AS (
    SELECT v.feature, v.value
    FROM bank_clients b
    CROSS JOIN LATERAL (VALUES
        ('age', b.age), ('campaign', b.campaign), ('euribor3m', b.euribor3m),
        ('emp_var_rate', b.emp_var_rate), ('cons_price_idx', b.cons_price_idx),
        ('cons_conf_idx', b.cons_conf_idx), ('nr_employed', b.nr_employed)
    ) AS v(feature, value)
),
edges AS (
    SELECT feature,
           unnest(percentile_cont(ARRAY[0,0.1,0.2,0.3,0.4,0.5,0.6,0.7,0.8,0.9,1.0])
                  WITHIN GROUP (ORDER BY value)) AS edge
    FROM fv GROUP BY feature
)
SELECT feature, COUNT(DISTINCT edge) - 1 AS bins_after_dedup
FROM edges GROUP BY feature ORDER BY feature;


-- Q2. Распределение campaign с накопленной долей (где резать хвост)
SELECT campaign,
       COUNT(*) AS cnt,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS share_pct,
       ROUND(100.0 * SUM(COUNT(*)) OVER (ORDER BY campaign) / SUM(COUNT(*)) OVER (), 2) AS cum_pct
FROM bank_clients GROUP BY campaign ORDER BY campaign;


-- Q3. Редкие значения (<1%) у дискретных макропризнаков
SELECT 'emp_var_rate' AS feature, emp_var_rate AS value, COUNT(*) AS cnt,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 3) AS share_pct
FROM bank_clients GROUP BY emp_var_rate
UNION ALL
SELECT 'nr_employed', nr_employed, COUNT(*),
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 3)
FROM bank_clients GROUP BY nr_employed
ORDER BY feature, value;

-- D1. Бины дискретного режима
WITH fv AS (
    SELECT v.feature, v.value
    FROM bank_clients b
    CROSS JOIN LATERAL (VALUES
        ('campaign', b.campaign),
        ('emp_var_rate', b.emp_var_rate),
        ('nr_employed', b.nr_employed)
    ) AS v(feature, value)
),
cnt AS (
    SELECT feature, value, COUNT(*) AS cnt,
           100.0 * COUNT(*) / SUM(COUNT(*)) OVER (PARTITION BY feature) AS share_pct
    FROM fv GROUP BY feature, value
)
SELECT feature, value, cnt, ROUND(share_pct, 3) AS share_pct,
       (share_pct >= 1) AS starts_bin
FROM cnt
ORDER BY feature, value;

-- S1. Сегменты месяцев по порядку строк (для восстановления года)
WITH t AS (
    SELECT seq_no, month,
           CASE WHEN month IS DISTINCT FROM LAG(month) OVER (ORDER BY seq_no)
                THEN 1 ELSE 0 END AS is_new
    FROM bank_clients
),
s AS (
    SELECT seq_no, month,
           SUM(is_new) OVER (ORDER BY seq_no) AS seg
    FROM t
)
SELECT seg, month, MIN(seq_no) AS first_seq, MAX(seq_no) AS last_seq, COUNT(*) AS rows_cnt
FROM s GROUP BY seg, month ORDER BY seg;

-- C1. Порядок строк: сколько раз месяц меняется при просмотре по seq_no
WITH t AS (
    SELECT seq_no, month, LAG(month) OVER (ORDER BY seq_no) AS prev
    FROM bank_clients
)
SELECT COUNT(*) FILTER (WHERE prev IS NOT NULL AND month <> prev) AS month_changes
FROM t;

-- C2. Число уникальных комбинаций пяти макропризнаков
SELECT COUNT(*) AS macro_combinations
FROM (
    SELECT DISTINCT emp_var_rate, cons_price_idx, cons_conf_idx, euribor3m, nr_employed
    FROM bank_clients
) t;

-- C3. Доля положительного класса
SELECT ROUND(100.0 * COUNT(*) FILTER (WHERE y = 'yes') / COUNT(*), 2) AS positive_share_pct
FROM bank_clients;