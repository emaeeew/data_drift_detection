CREATE TABLE IF NOT EXISTS discrete_bins (
    feature    TEXT    NOT NULL,
    bin_no     INTEGER NOT NULL,
    lower_edge NUMERIC NOT NULL,
    PRIMARY KEY (feature, bin_no)
);

TRUNCATE discrete_bins;

INSERT INTO discrete_bins (feature, bin_no, lower_edge)
WITH fv AS (
    SELECT v.feature, v.value
    FROM bank_clients b
    CROSS JOIN LATERAL (VALUES
        ('campaign',     b.campaign::NUMERIC),
        ('emp_var_rate', b.emp_var_rate),
        ('nr_employed',  b.nr_employed)
    ) AS v(feature, value)
),
cnt AS (
    SELECT feature, value,
           100.0 * COUNT(*) / SUM(COUNT(*)) OVER (PARTITION BY feature) AS share_pct
    FROM fv
    GROUP BY feature, value
),
flagged AS (
    SELECT feature, value,
           (share_pct >= 1
            OR value = MIN(value) OVER (PARTITION BY feature)) AS starts_bin
    FROM cnt
)
SELECT feature,
       ROW_NUMBER() OVER (PARTITION BY feature ORDER BY value),
       value
FROM flagged
WHERE starts_bin;