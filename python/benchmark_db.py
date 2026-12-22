import csv
import os
import re
import statistics
import time
from pathlib import Path
import psycopg2
from db_config import connect

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "results" / "performance"
OUT.mkdir(parents=True, exist_ok=True)
SIZES = [10_000, 100_000, 1_000_000]
REPEATS = 5

QUERY = """
WITH expanded AS MATERIALIZED (
    SELECT b.row_id, g.rep,
           b.age::numeric AS age, b.campaign::numeric AS campaign,
           b.euribor3m, b.emp_var_rate, b.cons_price_idx,
           b.cons_conf_idx, b.nr_employed
    FROM bank_clients b
    CROSS JOIN LATERAL generate_series(1, %s) AS g(rep)
    LIMIT %s
), long_values AS MATERIALIZED (
    SELECT x.row_id, x.rep, v.feature, v.value
    FROM expanded x
    CROSS JOIN LATERAL (VALUES
      ('age', x.age), ('campaign', x.campaign),
      ('euribor3m', x.euribor3m), ('emp_var_rate', x.emp_var_rate),
      ('cons_price_idx', x.cons_price_idx), ('cons_conf_idx', x.cons_conf_idx),
      ('nr_employed', x.nr_employed)
    ) AS v(feature, value)
    WHERE v.value IS NOT NULL
)
SELECT feature,
       percentile_cont(ARRAY[0.0,0.1,0.2,0.3,0.4,0.5,0.6,0.7,0.8,0.9,1.0])
         WITHIN GROUP (ORDER BY value)
FROM long_values
GROUP BY feature
"""


def main():
    conn = connect()
    rows = []
    try:
        with conn.cursor() as cur:
            cur.execute("SELECT COUNT(*) FROM bank_clients")
            base_n = cur.fetchone()[0]
            if not base_n:
                raise RuntimeError("bank_clients is empty")
            for n in SIZES:
                reps = (n + base_n - 1) // base_n
                times = []
                for _ in range(REPEATS):
                    t0 = time.perf_counter()
                    cur.execute(QUERY, (reps, n))
                    cur.fetchall()
                    times.append(time.perf_counter() - t0)
                med = statistics.median(times)
                rows.append((n, med, min(times), max(times), REPEATS))
                print(f"n={n}: median={med:.4f}s, runs={times}")

            n = 1_000_000
            reps = (n + base_n - 1) // base_n
            cur.execute("EXPLAIN (ANALYZE, BUFFERS, VERBOSE, FORMAT TEXT) " + QUERY,
                        (reps, n))
            plan = "\n".join(r[0] for r in cur.fetchall())
            (OUT / "explain_1m.txt").write_text(plan, encoding="utf-8")
        conn.commit()
    finally:
        conn.close()

    with (OUT / "scaling.csv").open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["n_rows", "median_seconds", "min_seconds", "max_seconds", "runs"])
        w.writerows(rows)
    print(f"Saved {OUT / 'scaling.csv'} and explain_1m.txt")


if __name__ == "__main__":
    main()
