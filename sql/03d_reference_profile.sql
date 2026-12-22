CREATE OR REPLACE FUNCTION build_reference_profile(p_ref BIGINT)
RETURNS VOID
LANGUAGE sql AS $$

DELETE FROM reference_profile WHERE ref_batch = p_ref;

INSERT INTO reference_profile
    (ref_batch, feature, bin_no, lower_edge, upper_edge,
     ref_share, bin_mode, is_other)
WITH ref_vals AS (
    SELECT feature, value
    FROM batch_long
    WHERE batch_id = p_ref AND value IS NOT NULL
),
q_raw AS (
    SELECT feature,
           unnest(percentile_cont(
               ARRAY[0.0,0.1,0.2,0.3,0.4,0.5,0.6,0.7,0.8,0.9,1.0]
           ) WITHIN GROUP (ORDER BY value))::NUMERIC AS edge
    FROM ref_vals
    GROUP BY feature
),
q_edges AS (
    SELECT DISTINCT feature, edge
    FROM q_raw
),
q_bins_all AS (
    SELECT feature,
           ROW_NUMBER() OVER (PARTITION BY feature ORDER BY edge)::INTEGER AS bin_no,
           edge AS lower_edge,
           LEAD(edge) OVER (PARTITION BY feature ORDER BY edge) AS upper_edge
    FROM q_edges
),
q_bins AS (
    SELECT feature, bin_no, lower_edge, upper_edge
    FROM q_bins_all
    WHERE upper_edge IS NOT NULL
),
q_features AS (
    SELECT feature
    FROM q_bins
    GROUP BY feature
    HAVING COUNT(*) >= 5
),
value_counts AS (
    SELECT r.feature, r.value, COUNT(*) AS n,
           COUNT(*)::NUMERIC / SUM(COUNT(*)) OVER (PARTITION BY r.feature) AS share
    FROM ref_vals r
    WHERE r.feature NOT IN (SELECT feature FROM q_features)
    GROUP BY r.feature, r.value
),
d_numbered AS (
    SELECT feature, value, n, share,
           ROW_NUMBER() OVER (PARTITION BY feature ORDER BY value) AS rn
    FROM value_counts
),
d_starts AS (
    SELECT feature, value, n,
           SUM(CASE WHEN rn = 1 OR share >= 0.01 THEN 1 ELSE 0 END)
             OVER (PARTITION BY feature ORDER BY value) AS bin_no
    FROM d_numbered
),
d_bins AS (
    SELECT feature, bin_no::INTEGER AS bin_no,
           MIN(value) AS lower_edge,
           MAX(value) AS upper_edge
    FROM d_starts
    GROUP BY feature, bin_no
),
regular_bins AS (
    SELECT feature, bin_no, lower_edge, upper_edge,
           'quantile'::TEXT AS bin_mode, FALSE AS is_other
    FROM q_bins
    WHERE feature IN (SELECT feature FROM q_features)
    UNION ALL
    SELECT feature, bin_no, lower_edge, upper_edge,
           'discrete'::TEXT AS bin_mode, FALSE AS is_other
    FROM d_bins
),
edge_spec AS (
    SELECT feature, bin_mode,
           ARRAY_AGG(lower_edge ORDER BY bin_no) AS edges
    FROM regular_bins
    GROUP BY feature, bin_mode
),
assigned AS (
    SELECT r.feature,
           GREATEST(width_bucket(r.value, s.edges), 1) AS bin_no
    FROM ref_vals r
    JOIN edge_spec s USING (feature)
),
counts AS (
    SELECT feature, bin_no, COUNT(*) AS n
    FROM assigned
    GROUP BY feature, bin_no
),
profile_rows AS (
    SELECT b.feature, b.bin_no, b.lower_edge, b.upper_edge,
           COALESCE(c.n, 0)::NUMERIC
             / NULLIF(SUM(COALESCE(c.n, 0)) OVER (PARTITION BY b.feature), 0) AS ref_share,
           b.bin_mode, b.is_other
    FROM regular_bins b
    LEFT JOIN counts c USING (feature, bin_no)
),
other_rows AS (
    SELECT feature,
           (MAX(bin_no) + 1)::INTEGER AS bin_no,
           0::NUMERIC AS lower_edge,
           0::NUMERIC AS upper_edge,
           0::NUMERIC AS ref_share,
           'discrete'::TEXT AS bin_mode,
           TRUE AS is_other
    FROM regular_bins
    WHERE bin_mode = 'discrete'
    GROUP BY feature
)
SELECT p_ref, feature, bin_no, lower_edge, upper_edge,
       ref_share, bin_mode, is_other
FROM profile_rows
UNION ALL
SELECT p_ref, feature, bin_no, lower_edge, upper_edge,
       ref_share, bin_mode, is_other
FROM other_rows;

$$;
