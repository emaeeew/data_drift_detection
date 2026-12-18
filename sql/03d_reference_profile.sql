CREATE OR REPLACE FUNCTION build_reference_profile(p_ref BIGINT)
RETURNS VOID
LANGUAGE sql AS $$

DELETE FROM reference_profile WHERE ref_batch = p_ref;

INSERT INTO reference_profile
    (ref_batch, feature, bin_no, lower_edge, upper_edge, ref_share, bin_mode)
WITH ref_vals AS (
    SELECT feature, value
    FROM batch_long
    WHERE batch_id = p_ref AND value IS NOT NULL
),
q_raw AS (
    SELECT feature,
           unnest(percentile_cont(ARRAY[0.0,0.1,0.2,0.3,0.4,0.5,0.6,0.7,0.8,0.9,1.0])
                  WITHIN GROUP (ORDER BY value))::NUMERIC AS edge
    FROM ref_vals
    WHERE feature NOT IN (SELECT feature FROM discrete_bins)
    GROUP BY feature
),
q_bins AS (
    SELECT feature, bin_no, lower_edge, upper_edge
    FROM (
        SELECT feature,
               ROW_NUMBER() OVER (PARTITION BY feature ORDER BY edge) AS bin_no,
               edge AS lower_edge,
               LEAD(edge) OVER (PARTITION BY feature ORDER BY edge) AS upper_edge
        FROM (SELECT DISTINCT feature, edge FROM q_raw) d
    ) x
    WHERE upper_edge IS NOT NULL
),
d_bins AS (
    SELECT db.feature, db.bin_no, db.lower_edge,
           COALESCE(
               LEAD(db.lower_edge) OVER (PARTITION BY db.feature ORDER BY db.bin_no),
               (SELECT MAX(r.value) FROM ref_vals r WHERE r.feature = db.feature)
           ) AS upper_edge
    FROM discrete_bins db
),
bins AS (
    SELECT feature, bin_no, lower_edge, upper_edge, 'quantile'::TEXT AS bin_mode FROM q_bins
    UNION ALL
    SELECT feature, bin_no, lower_edge, upper_edge, 'discrete'::TEXT FROM d_bins
),
spec AS (
    SELECT feature, array_agg(lower_edge ORDER BY bin_no) AS edges
    FROM bins
    GROUP BY feature
),
assigned AS (
    SELECT r.feature,
           GREATEST(width_bucket(r.value, s.edges), 1) AS bin_no
    FROM ref_vals r
    JOIN spec s USING (feature)
),
cnt AS (
    SELECT feature, bin_no, COUNT(*) AS n
    FROM assigned
    GROUP BY feature, bin_no
)
SELECT p_ref, b.feature, b.bin_no, b.lower_edge, b.upper_edge,
       COALESCE(c.n, 0)::NUMERIC / SUM(COALESCE(c.n, 0)) OVER (PARTITION BY b.feature),
       b.bin_mode
FROM bins b
LEFT JOIN cnt c USING (feature, bin_no);

$$;