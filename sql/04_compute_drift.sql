CREATE OR REPLACE FUNCTION compute_drift(p_ref BIGINT, p_cur BIGINT)
RETURNS VOID
LANGUAGE sql AS $$

INSERT INTO drift_reports
    (ref_batch, cur_batch, feature, psi, smd, std_ratio,
     status, scenario, param, true_drift)

WITH spec AS (
    SELECT
        feature,
        MIN(bin_mode) AS bin_mode,
        ARRAY_AGG(lower_edge ORDER BY bin_no)
            FILTER (WHERE NOT is_other) AS edges,
        MAX(bin_no) FILTER (WHERE is_other) AS other_bin_no
    FROM reference_profile
    WHERE ref_batch = p_ref
    GROUP BY feature
),

ref_known AS (
    SELECT DISTINCT
        bl.feature,
        bl.value
    FROM batch_long bl
    JOIN spec s
      ON s.feature = bl.feature
     AND s.bin_mode = 'discrete'
    WHERE bl.batch_id = p_ref
      AND bl.value IS NOT NULL
),

cur_vals AS (
    SELECT feature, value
    FROM batch_long
    WHERE batch_id = p_cur
      AND value IS NOT NULL
),

assigned AS (
    SELECT
        c.feature,
        CASE
            WHEN s.bin_mode = 'discrete'
                 AND rk.feature IS NULL
                THEN s.other_bin_no
            ELSE GREATEST(width_bucket(c.value, s.edges), 1)
        END AS bin_no
    FROM cur_vals c
    JOIN spec s
      ON s.feature = c.feature
    LEFT JOIN ref_known rk
      ON rk.feature = c.feature
     AND rk.value = c.value
),

cur_cnt AS (
    SELECT
        feature,
        bin_no,
        COUNT(*) AS n
    FROM assigned
    GROUP BY feature, bin_no
),

cur_total AS (
    SELECT
        feature,
        SUM(n) AS n
    FROM cur_cnt
    GROUP BY feature
),

shares AS (
    SELECT
        rp.feature,
        rp.bin_no,
        GREATEST(rp.ref_share, 1e-6) AS p,
        GREATEST(
            COALESCE(cc.n, 0)::NUMERIC / NULLIF(ct.n, 0),
            1e-6
        ) AS q
    FROM reference_profile rp
    JOIN cur_total ct
      ON ct.feature = rp.feature
    LEFT JOIN cur_cnt cc
      ON cc.feature = rp.feature
     AND cc.bin_no = rp.bin_no
    WHERE rp.ref_batch = p_ref
),

psi AS (
    SELECT
        feature,
        SUM((q - p) * LN(q / p)) AS psi
    FROM shares
    GROUP BY feature
),

ref_stats AS (
    SELECT
        feature,
        AVG(value) AS mu,
        STDDEV_SAMP(value) AS sd
    FROM batch_long
    WHERE batch_id = p_ref
      AND value IS NOT NULL
    GROUP BY feature
),

cur_stats AS (
    SELECT
        feature,
        AVG(value) AS mu,
        STDDEV_SAMP(value) AS sd
    FROM cur_vals
    GROUP BY feature
)

SELECT
    p_ref,
    p_cur,
    psi.feature,
    psi.psi,
	CASE
	    WHEN rs.sd > 1e-12 * GREATEST(1, ABS(rs.mu))
	    THEN ABS(cs.mu - rs.mu) / rs.sd
	    ELSE NULL
	END,
	
	CASE
	    WHEN rs.sd > 1e-12 * GREATEST(1, ABS(rs.mu))
	    THEN cs.sd / rs.sd
	    ELSE NULL
	END,
    CASE
        WHEN psi.psi >= 0.25 THEN 'high'
        WHEN psi.psi >= 0.10 THEN 'moderate'
        ELSE 'stable'
    END,
    b.scenario,
    b.param,
    NULL::BOOLEAN
FROM psi
JOIN ref_stats rs USING (feature)
JOIN cur_stats cs USING (feature)
JOIN batches b
  ON b.batch_id = p_cur;

$$;