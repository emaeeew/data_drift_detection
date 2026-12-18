import os
import sys

import numpy as np
import psycopg2

REF = int(sys.argv[1]) if len(sys.argv) > 1 else 1
CUR = int(sys.argv[2]) if len(sys.argv) > 2 else 2
TOL = 1e-9
SMOOTH = 1e-6
OUTPUT_DIR = "D:/5_sem/КУРСОВАЯ/data_drift_detection/results/drift"

conn = psycopg2.connect(
    host=os.getenv("PGHOST", "localhost"),
    port=os.getenv("PGPORT", "5432"),
    dbname=os.getenv("PGDATABASE"),
    user=os.getenv("PGUSER"),
    password=os.getenv("PGPASSWORD"),
)
cur = conn.cursor()


def load_values(batch_id):
    cur.execute(
        "SELECT feature, value::float8 FROM batch_long "
        "WHERE batch_id = %s AND value IS NOT NULL",
        (batch_id,),
    )
    out = {}
    for feature, value in cur.fetchall():
        out.setdefault(feature, []).append(value)
    return {f: np.array(v) for f, v in out.items()}


ref_vals = load_values(REF)
cur_vals = load_values(CUR)

cur.execute(
    "SELECT feature, bin_mode, lower_edge::float8, ref_share::float8 "
    "FROM reference_profile WHERE ref_batch = %s ORDER BY feature, bin_no",
    (REF,),
)
profile = {}
for feature, mode, edge, share in cur.fetchall():
    d = profile.setdefault(feature, {"mode": mode, "edges": [], "shares": []})
    d["edges"].append(edge)
    d["shares"].append(share)

cur.execute(
    "SELECT feature, psi::float8, smd::float8, std_ratio::float8 "
    "FROM drift_reports WHERE ref_batch = %s AND cur_batch = %s",
    (REF, CUR),
)
sql_res = {f: (psi, smd, ratio) for f, psi, smd, ratio in cur.fetchall()}


def shares_by_bins(values, edges):
    k = len(edges)
    idx = np.maximum(np.searchsorted(edges, values, side="right"), 1)
    counts = np.bincount(idx, minlength=k + 1)[1:k + 1]
    return counts / counts.sum()


rows = []
all_ok = True
for feature in sorted(profile):
    edges = np.array(profile[feature]["edges"])
    ref = ref_vals[feature]
    cu = cur_vals[feature]

    p_raw = shares_by_bins(ref, edges)
    shares_ok = bool(np.allclose(p_raw, profile[feature]["shares"], atol=TOL, rtol=0))

    if profile[feature]["mode"] == "quantile":
        e = np.unique(np.round(np.percentile(ref, np.linspace(0, 100, 11)), 9))
        edges_ok = len(e) - 1 == len(edges) and bool(
            np.allclose(e[:-1], edges, atol=TOL, rtol=0)
        )
    else:
        edges_ok = True

    p = np.maximum(p_raw, SMOOTH)
    q = np.maximum(shares_by_bins(cu, edges), SMOOTH)
    psi_np = float(np.sum((q - p) * np.log(q / p)))
    smd_np = abs(cu.mean() - ref.mean()) / ref.std(ddof=1)
    ratio_np = cu.std(ddof=1) / ref.std(ddof=1)

    psi_sql, smd_sql, ratio_sql = sql_res[feature]
    d_psi = abs(psi_sql - psi_np)
    d_smd = abs(smd_sql - smd_np)
    d_ratio = abs(ratio_sql - ratio_np)
    ok = d_psi < TOL and d_smd < TOL and d_ratio < TOL and shares_ok and edges_ok
    all_ok &= ok
    rows.append((feature, psi_sql, psi_np, d_psi, d_smd, d_ratio,
                 shares_ok, edges_ok, "OK" if ok else "FAIL"))

os.makedirs(OUTPUT_DIR, exist_ok=True)
with open(os.path.join(OUTPUT_DIR, "verify_numpy.csv"), "w", encoding="utf-8") as fh:
    fh.write("feature;psi_sql;psi_numpy;abs_diff_psi;abs_diff_smd;"
             "abs_diff_std_ratio;shares_ok;edges_ok;result\n")
    for r in rows:
        fh.write(f"{r[0]};{r[1]:.12f};{r[2]:.12f};{r[3]:.3e};{r[4]:.3e};"
                 f"{r[5]:.3e};{r[6]};{r[7]};{r[8]}\n")
        print(f"{r[0]:15s} psi_sql={r[1]:.9f} psi_np={r[2]:.9f} "
              f"diff={r[3]:.2e}  {r[8]}")

print("ИТОГ:", "ВСЕ СОВПАЛИ" if all_ok else "ЕСТЬ РАСХОЖДЕНИЯ")
sys.exit(0 if all_ok else 1)