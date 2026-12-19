import io
import os
import sys
from pathlib import Path

import numpy as np
import pandas as pd
import psycopg2

ROOT = Path(__file__).resolve().parent.parent

COLS = ["age", "campaign", "euribor3m", "emp_var_rate",
        "cons_price_idx", "cons_conf_idx", "nr_employed"]
TARGETS = ["age", "campaign", "euribor3m"]
INTEGER = {"age": True, "campaign": True, "euribor3m": False}
DECIMALS = {"euribor3m": 3}
FEATURE_ID = {"age": 1, "campaign": 2, "euribor3m": 3}
KIND_ID = {"shift": 1, "scale": 2}
SHIFT_LEVELS = [0.02, 0.05, 0.1, 0.25, 0.5, 1.0]
SCALE_LEVELS = [0.7, 1.5, 2.0]
SHIFT_EXTRA = {"euribor3m": [0.005, 0.01]}


def levels_for(feature, kind):
    if kind == "shift":
        return sorted(SHIFT_LEVELS + SHIFT_EXTRA.get(feature, []))
    if kind == "scale":
        return SCALE_LEVELS
    raise ValueError(f"unknown kind: {kind}")


def connect():
    return psycopg2.connect(
        host=os.getenv("PGHOST", "localhost"),
        port=os.getenv("PGPORT", "5432"),
        dbname=os.getenv("PGDATABASE"),
        user=os.getenv("PGUSER"),
        password=os.getenv("PGPASSWORD"),
    )


def distort(x, kind, p, mu, sigma, lo, hi, rng, integer, decimals=None):
    x = np.asarray(x, dtype=float)
    if kind == "shift":
        y = x + p * sigma
    elif kind == "scale":
        y = mu + p * (x - mu)
    else:
        raise ValueError(f"unknown kind: {kind}")
    y = np.clip(y, lo, hi)
    if integer:
        fl = np.floor(y)
        y = fl + (rng.random(len(y)) < (y - fl))
        y = np.clip(y, lo, hi)
    elif decimals is not None:
        y = np.round(y, decimals)
    return y


def get_bounds(cur):
    cur.execute("SELECT MIN(age), MAX(age), MIN(campaign), MAX(campaign), "
                "MIN(euribor3m)::float8, MAX(euribor3m)::float8 FROM bank_clients")
    a0, a1, c0, c1, e0, e1 = cur.fetchone()
    return {"age": (float(a0), float(a1)),
            "campaign": (float(c0), float(c1)),
            "euribor3m": (float(e0), float(e1))}


def load_batch(cur, batch_id):
    cur.execute(
        "SELECT row_id, age::float8, campaign::float8, euribor3m::float8, "
        "emp_var_rate::float8, cons_price_idx::float8, cons_conf_idx::float8, "
        "nr_employed::float8 FROM batch_rows WHERE batch_id = %s ORDER BY row_id",
        (batch_id,))
    return pd.DataFrame(cur.fetchall(), columns=["row_id"] + COLS)


def copy_rows(cur, batch_id, df):
    out = df[["row_id"] + COLS].copy()
    for f in ("age", "campaign"):
        out[f] = out[f].round().astype(int)
    out.insert(0, "batch_id", batch_id)
    buf = io.StringIO()
    out.to_csv(buf, index=False, header=False)
    buf.seek(0)
    cur.copy_expert(
        "COPY batch_rows (batch_id, row_id, age, campaign, euribor3m, emp_var_rate, "
        "cons_price_idx, cons_conf_idx, nr_employed) FROM STDIN WITH (FORMAT csv)", buf)


def make_current(cur, ref_df, base_df, feature, kind, p, seed, bounds):
    mu = ref_df[feature].mean()
    sigma = ref_df[feature].std(ddof=1)
    lo, hi = bounds[feature]
    rng = np.random.default_rng([seed, FEATURE_ID[feature], KIND_ID[kind], int(round(p * 1000))])    
    df = base_df.copy()
    df[feature] = distort(df[feature].to_numpy(), kind, p, mu, sigma, lo, hi, rng,
                          INTEGER[feature], DECIMALS.get(feature))
    cur.execute("INSERT INTO batches (role, scenario, param, feature, seed) "
                "VALUES ('current', %s, %s, %s, %s) RETURNING batch_id",
                (kind, float(p), feature, int(seed)))
    bid = cur.fetchone()[0]
    copy_rows(cur, bid, df)
    return bid


if __name__ == "__main__":
    ref_id = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    cur_id = int(sys.argv[2]) if len(sys.argv) > 2 else 2
    conn = connect()
    cur = conn.cursor()
    bounds = get_bounds(cur)
    ref, base = load_batch(cur, ref_id), load_batch(cur, cur_id)
    rows = []
    for f in TARGETS:
        mu, sd = ref[f].mean(), ref[f].std(ddof=1)
        m0, s0 = base[f].mean(), base[f].std(ddof=1)
        for kind, p in [("shift", 0.5), ("shift", 1.0), ("scale", 0.7), ("scale", 2.0)]:
            rng = np.random.default_rng(12345)
            y = distort(base[f].to_numpy(), kind, p, mu, sd, *bounds[f], rng,
                        INTEGER[f], DECIMALS.get(f))
            if kind == "shift":
                exp_m, exp_s = m0 + p * sd, s0
            else:
                exp_m, exp_s = mu + p * (m0 - mu), p * s0
            rows.append(dict(feature=f, kind=kind, p=p,
                             mean_exp=exp_m, mean_act=y.mean(),
                             std_exp=exp_s, std_act=y.std(ddof=1),
                             smd_nominal=(exp_m - mu) / sd,
                             smd_actual=abs(y.mean() - mu) / sd,
                             std_ratio_actual=y.std(ddof=1) / sd))
    print(pd.DataFrame(rows).round(4).to_string(index=False))
    conn.close()