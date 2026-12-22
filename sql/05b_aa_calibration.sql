CREATE OR REPLACE FUNCTION calibrate_aa_thresholds(
    p_scenario TEXT,
    p_seed_from INTEGER DEFAULT 1,
    p_seed_to INTEGER DEFAULT 100
)
RETURNS TABLE (out_feature TEXT, q99 NUMERIC, n_seeds INTEGER)
LANGUAGE plpgsql AS $$
DECLARE
    v_expected INTEGER;
    v_features INTEGER;
    v_min_seeds INTEGER;
    v_max_seeds INTEGER;
    v_size_regimes INTEGER;
BEGIN
    IF p_seed_from IS NULL OR p_seed_to IS NULL OR p_seed_to < p_seed_from THEN
        RAISE EXCEPTION 'Invalid seed range: %..%', p_seed_from, p_seed_to;
    END IF;

    v_expected := p_seed_to - p_seed_from + 1;

    WITH samples AS (
        SELECT DISTINCT ON (dr.feature, cb.seed)
               dr.feature,
               cb.seed,
               dr.psi,
               COALESCE(rb.n_rows, rb.param::INTEGER) AS n_ref,
               COALESCE(cb.n_rows, cb.param::INTEGER) AS n_cur
        FROM drift_reports dr
        JOIN batches rb ON rb.batch_id = dr.ref_batch
        JOIN batches cb ON cb.batch_id = dr.cur_batch
        WHERE cb.scenario = p_scenario
          AND rb.scenario = p_scenario
          AND rb.role = 'reference'
          AND cb.role = 'current'
          AND rb.seed = cb.seed
          AND cb.seed BETWEEN p_seed_from AND p_seed_to
          AND dr.psi IS NOT NULL
        ORDER BY dr.feature, cb.seed, dr.computed_at DESC, dr.run_id DESC
    ), per_feature AS (
        SELECT s.feature, COUNT(DISTINCT seed)::INTEGER AS n
        FROM samples s
        GROUP BY s.feature
    )
    SELECT COUNT(*)::INTEGER, MIN(n), MAX(n)
      INTO v_features, v_min_seeds, v_max_seeds
    FROM per_feature;

    WITH samples AS (
        SELECT DISTINCT ON (dr.feature, cb.seed)
               dr.feature, cb.seed,
               COALESCE(rb.n_rows, rb.param::INTEGER) AS n_ref,
               COALESCE(cb.n_rows, cb.param::INTEGER) AS n_cur
        FROM drift_reports dr
        JOIN batches rb ON rb.batch_id = dr.ref_batch
        JOIN batches cb ON cb.batch_id = dr.cur_batch
        WHERE cb.scenario = p_scenario
          AND rb.scenario = p_scenario
          AND rb.role = 'reference'
          AND cb.role = 'current'
          AND rb.seed = cb.seed
          AND cb.seed BETWEEN p_seed_from AND p_seed_to
          AND dr.psi IS NOT NULL
        ORDER BY dr.feature, cb.seed, dr.computed_at DESC, dr.run_id DESC
    )
    SELECT COUNT(DISTINCT (n_ref, n_cur))::INTEGER
      INTO v_size_regimes
    FROM samples;

    IF v_features <> 7 OR v_min_seeds <> v_expected OR v_max_seeds <> v_expected
       OR v_size_regimes <> 1 THEN
        RAISE EXCEPTION
            'Calibration data invalid for scenario %: features %, seed counts %..%, size regimes %, expected 7 features, % seeds each, one sample size',
            p_scenario, v_features, v_min_seeds, v_max_seeds, v_size_regimes, v_expected;
    END IF;

    RETURN QUERY
    WITH samples AS (
        SELECT DISTINCT ON (dr.feature, cb.seed)
               dr.feature,
               cb.seed,
               dr.psi,
               COALESCE(rb.n_rows, rb.param::INTEGER) AS n_ref,
               COALESCE(cb.n_rows, cb.param::INTEGER) AS n_cur
        FROM drift_reports dr
        JOIN batches rb ON rb.batch_id = dr.ref_batch
        JOIN batches cb ON cb.batch_id = dr.cur_batch
        WHERE cb.scenario = p_scenario
          AND rb.scenario = p_scenario
          AND rb.role = 'reference'
          AND cb.role = 'current'
          AND rb.seed = cb.seed
          AND cb.seed BETWEEN p_seed_from AND p_seed_to
          AND dr.psi IS NOT NULL
        ORDER BY dr.feature, cb.seed, dr.computed_at DESC, dr.run_id DESC
    ), thresholds AS (
        SELECT s.feature,
               s.n_ref,
               s.n_cur,
               percentile_cont(0.99) WITHIN GROUP (ORDER BY s.psi)::NUMERIC AS q99,
               COUNT(*)::INTEGER AS n_seeds
        FROM samples s
        GROUP BY s.feature, s.n_ref, s.n_cur
    ), saved AS (
        INSERT INTO noise_thresholds (feature, scenario, n_ref, n_cur, q99, n_seeds)
        SELECT t.feature, p_scenario, t.n_ref, t.n_cur, t.q99, t.n_seeds
        FROM thresholds t
        ON CONFLICT (feature, scenario) DO UPDATE
        SET n_ref = EXCLUDED.n_ref,
            n_cur = EXCLUDED.n_cur,
            q99 = EXCLUDED.q99,
            n_seeds = EXCLUDED.n_seeds
        RETURNING noise_thresholds.feature, noise_thresholds.q99, noise_thresholds.n_seeds
    )
    SELECT saved.feature, saved.q99, saved.n_seeds
    FROM saved
    ORDER BY saved.feature;

    UPDATE drift_reports dr
       SET status = CASE
           WHEN dr.psi <= nt.q99 THEN 'stable'
           WHEN dr.psi < 0.10 THEN 'above_noise'
           WHEN dr.psi < 0.25 THEN 'moderate'
           ELSE 'high'
       END
    FROM batches rb, batches cb, noise_thresholds nt
    WHERE rb.batch_id = dr.ref_batch
      AND cb.batch_id = dr.cur_batch
      AND nt.feature = dr.feature
      AND nt.scenario = cb.scenario
      AND nt.n_ref = COALESCE(rb.n_rows, rb.param::INTEGER)
      AND nt.n_cur = COALESCE(cb.n_rows, cb.param::INTEGER)
      AND cb.scenario = p_scenario
      AND cb.seed BETWEEN p_seed_from AND p_seed_to;
END;
$$;

CREATE OR REPLACE FUNCTION compute_drift(p_ref BIGINT, p_cur BIGINT)
RETURNS VOID
LANGUAGE sql AS $$
INSERT INTO drift_reports
    (ref_batch, cur_batch, feature, psi, smd, std_ratio,
     status, scenario, param, true_drift)
WITH spec AS (
    SELECT feature,
           MIN(bin_mode) AS bin_mode,
           ARRAY_AGG(lower_edge ORDER BY bin_no) FILTER (WHERE NOT is_other) AS edges,
           MAX(bin_no) FILTER (WHERE is_other) AS other_bin_no
    FROM reference_profile
    WHERE ref_batch = p_ref
    GROUP BY feature
),
ref_known AS (
    SELECT DISTINCT bl.feature, bl.value
    FROM batch_long bl
    JOIN spec s ON s.feature = bl.feature AND s.bin_mode = 'discrete'
    WHERE bl.batch_id = p_ref AND bl.value IS NOT NULL
),
cur_vals AS (
    SELECT feature, value
    FROM batch_long
    WHERE batch_id = p_cur AND value IS NOT NULL
),
assigned AS (
    SELECT c.feature,
           CASE
               WHEN s.bin_mode = 'discrete' AND rk.feature IS NULL THEN s.other_bin_no
               ELSE GREATEST(width_bucket(c.value, s.edges), 1)
           END AS bin_no
    FROM cur_vals c
    JOIN spec s ON s.feature = c.feature
    LEFT JOIN ref_known rk ON rk.feature = c.feature AND rk.value = c.value
),
cur_cnt AS (
    SELECT feature, bin_no, COUNT(*) AS n
    FROM assigned
    GROUP BY feature, bin_no
),
cur_total AS (
    SELECT feature, SUM(n) AS n
    FROM cur_cnt
    GROUP BY feature
),
shares AS (
    SELECT rp.feature,
           rp.bin_no,
           GREATEST(rp.ref_share, 1e-6) AS p,
           GREATEST(COALESCE(cc.n, 0)::NUMERIC / NULLIF(ct.n, 0), 1e-6) AS q
    FROM reference_profile rp
    JOIN cur_total ct ON ct.feature = rp.feature
    LEFT JOIN cur_cnt cc ON cc.feature = rp.feature AND cc.bin_no = rp.bin_no
    WHERE rp.ref_batch = p_ref
),
psi AS (
    SELECT feature, SUM((q - p) * LN(q / p)) AS psi
    FROM shares
    GROUP BY feature
),
ref_stats AS (
    SELECT feature, AVG(value) AS mu, STDDEV_SAMP(value) AS sd
    FROM batch_long
    WHERE batch_id = p_ref AND value IS NOT NULL
    GROUP BY feature
),
cur_stats AS (
    SELECT feature, AVG(value) AS mu, STDDEV_SAMP(value) AS sd
    FROM cur_vals
    GROUP BY feature
),
thresholds AS (
    SELECT nt.feature, nt.q99
    FROM noise_thresholds nt
    JOIN batches rb ON rb.batch_id = p_ref
    JOIN batches cb ON cb.batch_id = p_cur
    WHERE nt.scenario = cb.scenario
      AND nt.n_ref = COALESCE(rb.n_rows, rb.param::INTEGER)
      AND nt.n_cur = COALESCE(cb.n_rows, cb.param::INTEGER)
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
        WHEN nt.q99 IS NULL AND psi.psi >= 0.25 THEN 'high'
        WHEN nt.q99 IS NULL AND psi.psi >= 0.10 THEN 'moderate'
        WHEN nt.q99 IS NULL THEN 'stable'
        WHEN psi.psi <= nt.q99 THEN 'stable'
        WHEN psi.psi < 0.10 THEN 'above_noise'
        WHEN psi.psi < 0.25 THEN 'moderate'
        ELSE 'high'
    END,
    b.scenario,
    b.param,
    NULL::BOOLEAN
FROM psi
JOIN ref_stats rs USING (feature)
JOIN cur_stats cs USING (feature)
JOIN batches b ON b.batch_id = p_cur
LEFT JOIN thresholds nt USING (feature);
$$;

CREATE OR REPLACE FUNCTION evaluate_aa_fpr(
    p_scenario TEXT,
    p_seed_from INTEGER DEFAULT 101,
    p_seed_to INTEGER DEFAULT 300
)
RETURNS TABLE (
    feature TEXT,
    q99 NUMERIC,
    n_runs BIGINT,
    false_positives BIGINT,
    fpr NUMERIC,
    psi_ge_010 BIGINT,
    share_psi_ge_010 NUMERIC,
    psi_ge_025 BIGINT,
    share_psi_ge_025 NUMERIC
)
LANGUAGE sql AS $$
WITH eval_samples AS (
    SELECT DISTINCT ON (dr.feature, cb.seed)
           dr.feature,
           cb.seed,
           dr.psi
    FROM drift_reports dr
    JOIN batches cb ON cb.batch_id = dr.cur_batch
    JOIN batches rb ON rb.batch_id = dr.ref_batch
    WHERE cb.scenario = p_scenario
      AND rb.scenario = p_scenario
      AND rb.seed = cb.seed
      AND cb.seed BETWEEN p_seed_from AND p_seed_to
      AND dr.psi IS NOT NULL
    ORDER BY dr.feature, cb.seed, dr.computed_at DESC, dr.run_id DESC
)
SELECT e.feature,
       nt.q99,
       COUNT(*) AS n_runs,
       COUNT(*) FILTER (WHERE e.psi > nt.q99) AS false_positives,
       (COUNT(*) FILTER (WHERE e.psi > nt.q99)::NUMERIC / NULLIF(COUNT(*), 0)) AS fpr,
       COUNT(*) FILTER (WHERE e.psi >= 0.10) AS psi_ge_010,
       (COUNT(*) FILTER (WHERE e.psi >= 0.10)::NUMERIC / NULLIF(COUNT(*), 0)) AS share_psi_ge_010,
       COUNT(*) FILTER (WHERE e.psi >= 0.25) AS psi_ge_025,
       (COUNT(*) FILTER (WHERE e.psi >= 0.25)::NUMERIC / NULLIF(COUNT(*), 0)) AS share_psi_ge_025
FROM eval_samples e
JOIN noise_thresholds nt
  ON nt.feature = e.feature
 AND nt.scenario = p_scenario
GROUP BY e.feature, nt.q99
ORDER BY e.feature;
$$;
