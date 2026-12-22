CREATE OR REPLACE VIEW batch_long AS
SELECT
    br.batch_id,
    br.row_id,
    v.feature,
    v.value
FROM batch_rows br
CROSS JOIN LATERAL (VALUES
    ('age',            br.age::NUMERIC),
    ('campaign',       br.campaign::NUMERIC),
    ('euribor3m',      br.euribor3m),
    ('emp_var_rate',   br.emp_var_rate),
    ('cons_price_idx', br.cons_price_idx),
    ('cons_conf_idx',  br.cons_conf_idx),
    ('nr_employed',    br.nr_employed)
) AS v(feature, value);