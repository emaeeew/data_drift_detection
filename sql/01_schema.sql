CREATE TABLE bank_clients (
    row_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    seq_no INTEGER NOT NULL UNIQUE,
    age SMALLINT,
    job TEXT,
    marital TEXT,
    education TEXT,
    client_default TEXT,
    housing TEXT,
    loan TEXT,
    contact TEXT,
    month TEXT,
    day_of_week TEXT,
    duration INTEGER,
    campaign SMALLINT,
    pdays SMALLINT,
    previous SMALLINT,
    poutcome TEXT,
    emp_var_rate NUMERIC(4, 1),
    cons_price_idx NUMERIC(6, 3),
    cons_conf_idx NUMERIC(5, 1),
    euribor3m NUMERIC(5, 3),
    nr_employed NUMERIC(7, 1),
    y TEXT
);

INSERT INTO bank_clients (
    seq_no,
    age,
    job,
    marital,
    education,
    client_default,
    housing,
    loan,
    contact,
    month,
    day_of_week,
    duration,
    campaign,
    pdays,
    previous,
    poutcome,
    emp_var_rate,
    cons_price_idx,
    cons_conf_idx,
    euribor3m,
    nr_employed,
    y
)
SELECT
    ROW_NUMBER() OVER () AS seq_no,
    age::SMALLINT,
    job,
    marital,
    education,
    "default",
    housing,
    loan,
    contact,
    month,
    day_of_week,
    duration::INTEGER,
    campaign::SMALLINT,
    pdays::SMALLINT,
    previous::SMALLINT,
    poutcome,
    emp_var_rate::NUMERIC(4,1),
    cons_price_idx::NUMERIC(6,3),
    cons_conf_idx::NUMERIC(5,1),
    euribor3m::NUMERIC(5,3),
    nr_employed::NUMERIC(7,1),
    y
FROM raw_bank_marketing;

CREATE TABLE batches (
    batch_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    role TEXT NOT NULL
        CHECK (role IN ('reference', 'current')),
    scenario TEXT NOT NULL,
    param NUMERIC,
    feature TEXT,
    seed INTEGER NOT NULL
);

CREATE TABLE batch_rows (
    batch_id BIGINT NOT NULL
        REFERENCES batches(batch_id) ON DELETE CASCADE,

    row_id BIGINT NOT NULL
        REFERENCES bank_clients(row_id),

    age SMALLINT,
    campaign SMALLINT,
    euribor3m NUMERIC(5,3),
    emp_var_rate NUMERIC(4,1),
    cons_price_idx NUMERIC(6,3),
    cons_conf_idx NUMERIC(5,1),
    nr_employed NUMERIC(7,1),

    PRIMARY KEY (batch_id, row_id)
);

CREATE INDEX idx_batch_rows_batch_id
    ON batch_rows(batch_id);

CREATE TABLE reference_profile (
    feature TEXT NOT NULL,
    bin_no INTEGER NOT NULL,
    lower_edge NUMERIC NOT NULL,
    upper_edge NUMERIC NOT NULL,
    ref_share NUMERIC NOT NULL
        CHECK (ref_share >= 0 AND ref_share <= 1),
    PRIMARY KEY (feature, bin_no)
);

CREATE TABLE drift_reports (
    run_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    ref_batch BIGINT NOT NULL
        REFERENCES batches(batch_id),
    cur_batch BIGINT NOT NULL
        REFERENCES batches(batch_id),
    feature TEXT NOT NULL,
    psi NUMERIC,
    smd NUMERIC,
    std_ratio NUMERIC,
    ks NUMERIC,
    status TEXT NOT NULL,
    scenario TEXT,
    param NUMERIC,
    true_drift BOOLEAN,
    computed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
