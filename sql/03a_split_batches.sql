CREATE OR REPLACE FUNCTION create_aa_pair(
    p_seed     INTEGER,
    p_scenario TEXT DEFAULT 'aa'
)
RETURNS TABLE (out_ref_batch BIGINT, out_cur_batch BIGINT)
LANGUAGE plpgsql AS $$
DECLARE
    r BIGINT;
    c BIGINT;
BEGIN
    INSERT INTO batches (role, scenario, param, feature, seed)
    VALUES ('reference', p_scenario, NULL, NULL, p_seed)
    RETURNING batch_id INTO r;

    INSERT INTO batches (role, scenario, param, feature, seed)
    VALUES ('current', p_scenario, NULL, NULL, p_seed)
    RETURNING batch_id INTO c;

    INSERT INTO batch_rows (batch_id, row_id, age, campaign, euribor3m,
                            emp_var_rate, cons_price_idx, cons_conf_idx, nr_employed)
    SELECT
        CASE WHEN (hashtextextended(b.row_id::text, p_seed) & 1) = 0
             THEN r ELSE c END,
        b.row_id, b.age, b.campaign, b.euribor3m,
        b.emp_var_rate, b.cons_price_idx, b.cons_conf_idx, b.nr_employed
    FROM bank_clients b;

    RETURN QUERY SELECT r, c;
END;
$$;