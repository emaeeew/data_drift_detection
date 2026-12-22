CREATE TABLE IF NOT EXISTS discrete_bins (
    feature    TEXT    NOT NULL,
    bin_no     INTEGER NOT NULL,
    lower_edge NUMERIC NOT NULL,
    PRIMARY KEY (feature, bin_no)
);
