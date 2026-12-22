import os
import sys

import numpy as np
import psycopg2
from db_config import connect

REF = int(sys.argv[1]) if len(sys.argv) > 1 else 1
CUR = int(sys.argv[2]) if len(sys.argv) > 2 else 2
TOL = 1e-9
SMOOTH = 1e-6
OUTPUT_DIR = os.getenv("RESULTS_DIR", "results/drift")
FEATURES = {
    "age", "campaign", "euribor3m", "emp_var_rate",
    "cons_price_idx", "cons_conf_idx", "nr_employed",
}

conn = connect()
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
    return {f: np.asarray(v, dtype=float) for f, v in out.items()}


ref_vals = load_values(REF)
cur_vals = load_values(CUR)
cur.execute(
    "SELECT feature, bin_no, bin_mode, lower_edge::float8, "
    "ref_share::float8, is_other "
    "FROM reference_profile WHERE ref_batch = %s "
    "ORDER BY feature, bin_no",
    (REF,),
)
profile = {}
for feature, bin_no, mode, edge, share, is_other in cur.fetchall():
    d = profile.setdefault(
        feature, {"mode": mode, "regular": [], "shares": {}, "other_bin": None}
    )
    if is_other:
        d["other_bin"] = bin_no
    else:
        d["regular"].append((bin_no, edge))
        d["shares"][bin_no] = share

cur.execute(
    "SELECT feature, psi::float8, smd::float8, std_ratio::float8 "
    "FROM drift_reports WHERE ref_batch = %s AND cur_batch = %s",
    (REF, CUR),
)
sql_res = {f: (psi, smd, ratio) for f, psi, smd, ratio in cur.fetchall()}


def assign(values, spec, known_values):
    edges = np.asarray([edge for _, edge in spec["regular"]], dtype=float)
    bin_nos = np.asarray([bin_no for bin_no, _ in spec["regular"]], dtype=int)
    # width_bucket(value, lower_edges), followed by GREATEST(..., 1).
    positions = np.maximum(np.searchsorted(edges, values, side="right"), 1)
    assigned = bin_nos[np.minimum(positions - 1, len(bin_nos) - 1)]
    if spec["mode"] == "discrete" and spec["other_bin"] is not None:
        known = np.asarray(list(known_values), dtype=float)
        is_unknown = ~np.isin(values, known)
        assigned = assigned.copy()
        assigned[is_unknown] = spec["other_bin"]
    return assigned


def shares_for(values, spec, known_values):
    assigned = assign(values, spec, known_values)
    bin_nos = [b for b, _ in spec["regular"]]
    if spec["other_bin"] is not None:
        bin_nos.append(spec["other_bin"])
    counts = np.asarray([(assigned == b).sum() for b in bin_nos], dtype=float)
    if len(values) == 0:
        return np.zeros(len(bin_nos), dtype=float), bin_nos
    return counts / len(values), bin_nos


rows = []
all_ok = True
for feature in sorted(FEATURES):
    if feature not in profile or feature not in ref_vals or feature not in cur_vals:
        print(f"{feature:15s} FAIL: отсутствует профиль или данные")
        all_ok = False
        continue

    spec = profile[feature]
    ref = ref_vals[feature]
    cu = cur_vals[feature]
    known_values = set(ref.tolist())

    p_raw, profile_bin_nos = shares_for(ref, spec, known_values)
    stored_p = np.asarray(
        [spec["shares"].get(b, 0.0) for b in profile_bin_nos], dtype=float
    )
    shares_ok = bool(np.allclose(p_raw, stored_p, atol=TOL, rtol=0))

    q_raw, _ = shares_for(cu, spec, known_values)
    p = np.maximum(p_raw, SMOOTH)
    q = np.maximum(q_raw, SMOOTH)
    psi_np = float(np.sum((q - p) * np.log(q / p)))


    ref_mean = ref.mean()
    ref_sd = ref.std(ddof=1) if len(ref) > 1 else np.nan
    cur_sd = cu.std(ddof=1) if len(cu) > 1 else np.nan

    SD_EPS = 1e-12
    sd_threshold = SD_EPS * max(1.0, abs(ref_mean))

    if np.isfinite(ref_sd) and ref_sd > sd_threshold:
        smd_np = abs(cu.mean() - ref_mean) / ref_sd
        ratio_np = (
            cur_sd / ref_sd
            if np.isfinite(cur_sd)
            else None
        )
    else:
        smd_np = None
        ratio_np = None


    if feature not in sql_res:
        print(f"{feature:15s} FAIL: нет SQL-результата")
        all_ok = False
        continue
    psi_sql, smd_sql, ratio_sql = sql_res[feature]
    print(
        f"DEBUG {feature}: "
        f"smd_sql={smd_sql!r}, ratio_sql={ratio_sql!r}"
    )
    d_psi = abs(psi_sql - psi_np)
    d_smd = (abs(smd_sql - smd_np) if smd_sql is not None and smd_np is not None
             else 0.0 if smd_sql is None and smd_np is None else float("inf"))
    d_ratio = (abs(ratio_sql - ratio_np)
               if ratio_sql is not None and ratio_np is not None
               else 0.0 if ratio_sql is None and ratio_np is None else float("inf"))
    ok = d_psi < TOL and d_smd < TOL and d_ratio < TOL and shares_ok
    all_ok &= ok
    rows.append((feature, psi_sql, psi_np, d_psi, d_smd, d_ratio,
                 shares_ok, "OK" if ok else "FAIL"))
    print(f"{feature:15s} psi_sql={psi_sql:.12f} psi_np={psi_np:.12f} "
          f"diff={d_psi:.2e} shares={shares_ok} {'OK' if ok else 'FAIL'}")

os.makedirs(OUTPUT_DIR, exist_ok=True)
with open(os.path.join(OUTPUT_DIR, "verify_numpy.csv"), "w", encoding="utf-8") as fh:
    fh.write("feature;psi_sql;psi_numpy;abs_diff_psi;abs_diff_smd;"
             "abs_diff_std_ratio;shares_ok;result\n")
    for r in rows:
        fh.write(f"{r[0]};{r[1]:.12f};{r[2]:.12f};{r[3]:.3e};{r[4]:.3e};"
                 f"{r[5]:.3e};{r[6]};{r[7]}\n")

print("ИТОГ:", "ВСЕ СОВПАЛИ" if all_ok else "ЕСТЬ РАСХОЖДЕНИЯ")
cur.close()
conn.close()
sys.exit(0 if all_ok else 1)
