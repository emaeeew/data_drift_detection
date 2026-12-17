CREATE OR REPLACE VIEW feature_long AS
SELECT
    row_id,
    seq_no,
    v.feature,
    v.value::NUMERIC AS value
FROM bank_clients b
CROSS JOIN LATERAL (
    VALUES
        ('age', b.age::NUMERIC),
        ('campaign', b.campaign::NUMERIC),
        ('euribor3m', b.euribor3m),
        ('emp_var_rate', b.emp_var_rate),
        ('cons_price_idx', b.cons_price_idx),
        ('cons_conf_idx', b.cons_conf_idx),
        ('nr_employed', b.nr_employed)
) AS v(feature, value);