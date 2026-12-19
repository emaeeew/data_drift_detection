ALTER TABLE batches ADD COLUMN IF NOT EXISTS n_rows INTEGER;

CREATE TABLE IF NOT EXISTS noise_thresholds (
    feature  TEXT    NOT NULL,
    scenario TEXT    NOT NULL,
    n_ref    INTEGER,
    n_cur    INTEGER,
    q99      NUMERIC NOT NULL,
    n_seeds  INTEGER,
    PRIMARY KEY (feature, scenario)
);

CREATE OR REPLACE FUNCTION create_aa_pair_n(
    p_seed INTEGER, p_n INTEGER, p_scenario TEXT DEFAULT 'aa_n'
)
RETURNS TABLE (out_ref_batch BIGINT, out_cur_batch BIGINT)
LANGUAGE plpgsql AS $$
DECLARE r BIGINT; c BIGINT;
BEGIN
    INSERT INTO batches (role, scenario, param, feature, seed)
    VALUES ('reference', p_scenario, p_n, NULL, p_seed) RETURNING batch_id INTO r;
    INSERT INTO batches (role, scenario, param, feature, seed)
    VALUES ('current', p_scenario, p_n, NULL, p_seed) RETURNING batch_id INTO c;

    INSERT INTO batch_rows (batch_id, row_id, age, campaign, euribor3m,
                            emp_var_rate, cons_price_idx, cons_conf_idx, nr_employed)
    SELECT CASE WHEN t.rn <= p_n THEN r ELSE c END,
           t.row_id, t.age, t.campaign, t.euribor3m,
           t.emp_var_rate, t.cons_price_idx, t.cons_conf_idx, t.nr_employed
    FROM (
        SELECT b.*, ROW_NUMBER() OVER (
                   ORDER BY hashtextextended(b.row_id::text, p_seed), b.row_id) AS rn
        FROM bank_clients b
    ) t
    WHERE t.rn <= 2 * p_n;

    RETURN QUERY SELECT r, c;
END; $$;

CREATE OR REPLACE FUNCTION create_window_batch(
    p_role TEXT, p_window INTEGER, p_size INTEGER
)
RETURNS BIGINT
LANGUAGE plpgsql AS $$
DECLARE v_id BIGINT;
BEGIN
    INSERT INTO batches (role, scenario, param, feature, seed)
    VALUES (p_role, 'time', p_window, NULL, 0) RETURNING batch_id INTO v_id;

    INSERT INTO batch_rows (batch_id, row_id, age, campaign, euribor3m,
                            emp_var_rate, cons_price_idx, cons_conf_idx, nr_employed)
    SELECT v_id, row_id, age, campaign, euribor3m,
           emp_var_rate, cons_price_idx, cons_conf_idx, nr_employed
    FROM bank_clients
    WHERE seq_no > (p_window - 1) * p_size AND seq_no <= p_window * p_size;

    RETURN v_id;
END; $$;