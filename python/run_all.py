import csv
import os
import subprocess
import sys
from pathlib import Path

import psycopg2
from db_config import connect

ROOT = Path(__file__).resolve().parent.parent
PYTHON = sys.executable


def export_query(cur, filename, query):
    cur.execute(query)
    headers = [d[0] for d in cur.description]
    path = ROOT / "results" / "exports" / filename
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(headers)
        w.writerows(cur.fetchall())
    print(f"Экспорт: {path}")


def main():
    conn = connect()
    try:
        with conn.cursor() as cur:
            cur.execute("""
                SELECT to_regclass('public.bank_clients'),
                       to_regclass('public.batches'),
                       to_regclass('public.batch_rows'),
                       to_regclass('public.drift_reports'),
                       to_regclass('public.reference_profile'),
                       to_regclass('public.noise_thresholds')
            """)
            objects = cur.fetchone()
            missing = [n for n, v in zip(
                ["bank_clients", "batches", "batch_rows", "drift_reports",
                 "reference_profile", "noise_thresholds"], objects) if v is None]
            if missing:
                raise RuntimeError("В БД отсутствуют объекты: " + ", ".join(missing))
            cur.execute("SELECT COUNT(*) FROM bank_clients")
            n = cur.fetchone()[0]
            if n != 41188:
                print(f"ПРЕДУПРЕЖДЕНИЕ: bank_clients содержит {n} строк (ожидалось 41188 по текущему проекту)")
            else:
                print(f"Проверка данных: bank_clients = {n} строк")

        for mode in ("main", "aa_n", "window"):
            print(f"\n=== Проверка/запуск режима {mode} ===", flush=True)
            subprocess.run([PYTHON, str(ROOT / "python" / "run_experiments.py"), mode],
                           cwd=ROOT, env=os.environ.copy(), check=True)

        with conn.cursor() as cur:
            for scenario in ("aa", "aa_n"):
                cur.execute(
                    "SELECT COUNT(*) FROM noise_thresholds WHERE scenario = %s",
                    (scenario,),
                )
                threshold_count = cur.fetchone()[0]
                if threshold_count == 7:
                    print(
                        f"Калибровка {scenario}: пропуск — "
                        "пороги для всех 7 признаков уже сохранены"
                    )
                else:
                    cur.execute(
                        "SELECT * FROM calibrate_aa_thresholds(%s, 1, 100)",
                        (scenario,),
                    )
                    rows = cur.fetchall()
                    print(f"Калибровка {scenario}: {len(rows)} признаков")
            for scenario in ("aa", "aa_n"):
                export_query(cur, f"aa_fpr_{scenario}.csv",
                    f"SELECT * FROM evaluate_aa_fpr('{scenario}', 101, 300) ORDER BY feature")
            conn.commit()

            export_query(cur, "aa_distribution.csv", """
                WITH ranked AS (
                  SELECT cb.scenario, cb.seed, dr.feature, dr.psi,
                         ROW_NUMBER() OVER (PARTITION BY cb.scenario, cb.seed, dr.feature
                           ORDER BY dr.computed_at DESC, dr.run_id DESC) rn
                  FROM drift_reports dr
                  JOIN batches rb ON rb.batch_id=dr.ref_batch
                  JOIN batches cb ON cb.batch_id=dr.cur_batch
                  WHERE rb.role='reference' AND cb.role='current'
                    AND rb.scenario=cb.scenario AND cb.scenario IN ('aa','aa_n')
                    AND rb.seed=cb.seed AND dr.psi IS NOT NULL
                ) SELECT scenario, seed, feature, psi FROM ranked WHERE rn=1
                  ORDER BY scenario, seed, feature
            """)
            export_query(cur, "thresholds.csv", "SELECT scenario, feature, q99 FROM noise_thresholds ORDER BY scenario, feature")
            export_query(cur, "controlled_drift.csv", """
                WITH ranked AS (
                  SELECT cb.scenario kind, cb.feature, cb.param, dr.feature metric_feature,
                         dr.psi, cb.seed,
                         ROW_NUMBER() OVER (PARTITION BY cb.scenario, cb.feature, cb.param, cb.seed, dr.feature
                           ORDER BY dr.computed_at DESC, dr.run_id DESC) rn
                  FROM drift_reports dr JOIN batches cb ON cb.batch_id=dr.cur_batch
                  JOIN batches rb ON rb.batch_id=dr.ref_batch
                  WHERE cb.scenario IN ('shift','scale') AND cb.role='current'
                    AND rb.role='reference' AND dr.psi IS NOT NULL
                ) SELECT kind, feature, param,
                    percentile_cont(0.5) WITHIN GROUP (ORDER BY psi) psi
                  FROM ranked WHERE rn=1 AND metric_feature=feature
                  GROUP BY kind, feature, param ORDER BY kind, feature, param
            """)
            export_query(cur, "window_drift.csv", """
                WITH ranked AS (
                  SELECT cb.param::integer AS window_no, dr.feature, dr.psi,
                         ROW_NUMBER() OVER (PARTITION BY cb.batch_id, dr.feature
                           ORDER BY dr.computed_at DESC, dr.run_id DESC) rn
                  FROM drift_reports dr JOIN batches cb ON cb.batch_id=dr.cur_batch
                  WHERE cb.scenario='time' AND cb.role='current' AND dr.psi IS NOT NULL
                ) SELECT window_no, feature, psi FROM ranked WHERE rn=1 ORDER BY window_no, feature
            """)
        subprocess.run([PYTHON, str(ROOT / "python" / "plots.py")], cwd=ROOT,
                       env=os.environ.copy(), check=True)
        print("\nПайплайн завершён. Нагрузочный тест запускается отдельно: python python/benchmark_db.py")
    finally:
        conn.close()


if __name__ == "__main__":
    main()
