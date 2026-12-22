WITH ranked AS (
    SELECT cb.scenario, cb.seed, dr.feature, dr.psi,
           ROW_NUMBER() OVER (
             PARTITION BY cb.scenario, cb.seed, dr.feature
             ORDER BY dr.computed_at DESC, dr.run_id DESC
           ) AS rn
    FROM drift_reports dr
    JOIN batches rb ON rb.batch_id = dr.ref_batch
    JOIN batches cb ON cb.batch_id = dr.cur_batch
    WHERE rb.role = 'reference' AND cb.role = 'current'
      AND rb.scenario = cb.scenario
      AND cb.scenario IN ('aa', 'aa_n')
      AND rb.seed = cb.seed AND dr.psi IS NOT NULL
)
SELECT scenario, seed, feature, psi
FROM ranked WHERE rn = 1
ORDER BY scenario, seed, feature;

SELECT scenario, feature, q99
FROM noise_thresholds
ORDER BY scenario, feature;

WITH ranked AS (
    SELECT cb.scenario AS kind, cb.feature, cb.param, dr.feature AS metric_feature,
           dr.psi, cb.seed,
           ROW_NUMBER() OVER (
             PARTITION BY cb.scenario, cb.feature, cb.param, cb.seed, dr.feature
             ORDER BY dr.computed_at DESC, dr.run_id DESC
           ) AS rn
    FROM drift_reports dr
    JOIN batches cb ON cb.batch_id = dr.cur_batch
    JOIN batches rb ON rb.batch_id = dr.ref_batch
    WHERE cb.scenario IN ('shift', 'scale')
      AND cb.role = 'current' AND rb.role = 'reference'
      AND dr.psi IS NOT NULL
)
SELECT kind, feature, param,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY psi) AS psi
FROM ranked
WHERE rn = 1 AND metric_feature = feature
GROUP BY kind, feature, param
ORDER BY kind, feature, param;

WITH ranked AS (
    SELECT cb.param::INTEGER AS window_no, dr.feature, dr.psi,
           ROW_NUMBER() OVER (
             PARTITION BY cb.batch_id, dr.feature
             ORDER BY dr.computed_at DESC, dr.run_id DESC
           ) AS rn
    FROM drift_reports dr
    JOIN batches cb ON cb.batch_id = dr.cur_batch
    WHERE cb.scenario = 'time' AND cb.role = 'current'
      AND dr.psi IS NOT NULL
)
SELECT window_no, feature, psi
FROM ranked WHERE rn = 1
ORDER BY window_no, feature;
