CREATE TABLE IF NOT EXISTS bank_clients (
    row_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    seq_no INTEGER NOT NULL UNIQUE,
    year_est SMALLINT,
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

CREATE TABLE IF NOT EXISTS batches (
    batch_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    role TEXT NOT NULL
        CHECK (role IN ('reference', 'current')),
    scenario TEXT NOT NULL,
    param NUMERIC,
    feature TEXT,
    seed INTEGER NOT NULL,
    n_rows INTEGER,
    true_drift BOOLEAN
);

CREATE TABLE IF NOT EXISTS noise_thresholds (
    feature TEXT NOT NULL,
    scenario TEXT NOT NULL,
    n_ref INTEGER,
    n_cur INTEGER,
    q99 NUMERIC NOT NULL,
    n_seeds INTEGER,
    PRIMARY KEY (feature, scenario)
);

CREATE TABLE IF NOT EXISTS batch_rows (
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

CREATE TABLE IF NOT EXISTS reference_profile (
    ref_batch BIGINT NOT NULL
        REFERENCES batches(batch_id) ON DELETE CASCADE,
    feature TEXT NOT NULL,
    bin_no INTEGER NOT NULL,
    lower_edge NUMERIC NOT NULL,
    upper_edge NUMERIC NOT NULL,
    ref_share NUMERIC NOT NULL
        CHECK (ref_share >= 0 AND ref_share <= 1),
    bin_mode TEXT NOT NULL
        CHECK (bin_mode IN ('quantile', 'discrete')),
    is_other BOOLEAN NOT NULL DEFAULT FALSE,
    PRIMARY KEY (ref_batch, feature, bin_no)
);

CREATE TABLE IF NOT EXISTS drift_reports (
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

-- Совместимость с ранее созданными версиями схемы.
-- Все объекты выше описывают полную актуальную структуру; эти ALTER
-- добавляют недостающие экспериментальные поля в уже существующие таблицы.
ALTER TABLE batches ADD COLUMN IF NOT EXISTS n_rows INTEGER;
ALTER TABLE batches ADD COLUMN IF NOT EXISTS true_drift BOOLEAN;
ALTER TABLE drift_reports ADD COLUMN IF NOT EXISTS ks NUMERIC;
ALTER TABLE drift_reports
    ADD COLUMN IF NOT EXISTS computed_at TIMESTAMPTZ NOT NULL DEFAULT NOW();
