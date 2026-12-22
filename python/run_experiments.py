import argparse
import logging
import time

from make_scenarios import (ROOT, TARGETS, levels_for, connect, get_bounds,
                            load_batch, make_current)

N_WINDOW = 5148
N_WINDOWS = 8
AA_N_SCENARIO = "aa_n"


def setup_log(name):
    d = ROOT / "results" / "logs"
    d.mkdir(parents=True, exist_ok=True)
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s",
                        handlers=[logging.FileHandler(d / f"{name}.log", encoding="utf-8"),
                                  logging.StreamHandler()])


def seed_done(cur, scenario, seed):
    cur.execute("SELECT 1 FROM batches WHERE role='reference' AND scenario=%s AND seed=%s LIMIT 1",
                (scenario, seed))
    return cur.fetchone() is not None


def build_profile(cur, ref):
    cur.execute("SELECT build_reference_profile(%s)", (ref,))
    cur.fetchall()


def compute(cur, ref, cur_id):
    cur.execute("SELECT compute_drift(%s, %s)", (ref, cur_id))
    cur.fetchall()


def drop_rows(cur, ids):
    cur.execute("UPDATE batches b SET n_rows = s.n FROM ("
                "SELECT batch_id, COUNT(*) AS n FROM batch_rows "
                "WHERE batch_id = ANY(%s) GROUP BY batch_id) s "
                "WHERE b.batch_id = s.batch_id", (ids,))
    cur.execute("DELETE FROM batch_rows WHERE batch_id = ANY(%s)", (ids,))


def drop_profile(cur, ref):
    cur.execute("DELETE FROM reference_profile WHERE ref_batch = %s", (ref,))


def vacuum(conn):
    conn.commit()
    conn.autocommit = True
    conn.cursor().execute("VACUUM ANALYZE batch_rows")
    conn.autocommit = False


def run_main(conn, cur, a):
    bounds = get_bounds(cur)
    t_all = time.time()
    done = 0
    for seed in range(a.start, a.end + 1):
        if seed_done(cur, "aa", seed):
            logging.info("seed %d: пропуск (уже есть)", seed)
            continue
        t0 = time.time()
        cur.execute("SELECT out_ref_batch, out_cur_batch FROM create_aa_pair(%s, 'aa')", (seed,))
        r, c = cur.fetchone()
        build_profile(cur, r)
        compute(cur, r, c)
        n_dist = 0
        if a.a_from <= seed <= a.a_to:
            ref_df, base_df = load_batch(cur, r), load_batch(cur, c)
            for f in TARGETS:
                for kind in ("shift", "scale"):
                    for p in levels_for(f, kind):
                        bid = make_current(cur, ref_df, base_df, f, kind, p, seed, bounds)
                        compute(cur, r, bid)
                        if not a.keep:
                            drop_rows(cur, [bid])
                        n_dist += 1
        if not a.keep:
            drop_rows(cur, [r, c])
            drop_profile(cur, r)
        conn.commit()
        done += 1
        logging.info("seed %d: ref=%d cur=%d искажений=%d время=%.1f с",
                     seed, r, c, n_dist, time.time() - t0)
        if done % 25 == 0:
            vacuum(conn)
    logging.info("main завершён: %d seed за %.1f мин", done, (time.time() - t_all) / 60)


def run_aa_n(conn, cur, a):
    done = 0
    for seed in range(a.start, a.end + 1):
        if seed_done(cur, AA_N_SCENARIO, seed):
            continue
        t0 = time.time()
        cur.execute("SELECT out_ref_batch, out_cur_batch FROM create_aa_pair_n(%s, %s, %s)",
                    (seed, N_WINDOW, AA_N_SCENARIO))
        r, c = cur.fetchone()
        build_profile(cur, r)
        compute(cur, r, c)
        if not a.keep:
            drop_rows(cur, [r, c])
            drop_profile(cur, r)
        conn.commit()
        done += 1
        logging.info("aan seed %d: %.1f с", seed, time.time() - t0)
        if done % 25 == 0:
            vacuum(conn)


def run_window(conn, cur, a):
    cur.execute("SELECT 1 FROM batches WHERE scenario='time' LIMIT 1")
    if cur.fetchone():
        logging.info("Эксперимент B уже выполнен. Для повтора удали его (см. инструкцию).")
        return
    cur.execute("SELECT create_window_batch('reference', 1, %s)", (N_WINDOW,))
    ref = cur.fetchone()[0]
    build_profile(cur, ref)
    cur.execute("SELECT feature, COUNT(*) FROM reference_profile WHERE ref_batch=%s "
                "GROUP BY feature ORDER BY feature", (ref,))
    logging.info("Профиль эталона (признак, число бинов): %s", cur.fetchall())
    out = ROOT / "results" / "reference_profiles"
    out.mkdir(parents=True, exist_ok=True)
    with open(out / "profile_window1.csv", "w", encoding="utf-8") as fh:
        cur.copy_expert("COPY (SELECT feature, bin_no, lower_edge, upper_edge, ref_share, bin_mode, is_other "
                        "FROM reference_profile WHERE ref_batch = %d ORDER BY feature, bin_no) "
                        "TO STDOUT WITH (FORMAT csv, HEADER)" % ref, fh)
    ids = [ref]
    for w in range(2, N_WINDOWS + 1):
        cid = None
        cur.execute("SELECT create_window_batch('current', %s, %s)", (w, N_WINDOW))
        cid = cur.fetchone()[0]
        ids.append(cid)
        compute(cur, ref, cid)
        logging.info("окно %d: batch %d", w, cid)
    cur.execute("SELECT feature, COUNT(*) FROM drift_reports WHERE ref_batch=%s "
                "GROUP BY feature ORDER BY feature", (ref,))
    logging.info("Строк отчёта по признакам: %s", cur.fetchall())
    if not a.keep:
        drop_rows(cur, ids)
        drop_profile(cur, ref)
    conn.commit()


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["main", "aa_n", "window"])
    ap.add_argument("--start", type=int, default=1)
    ap.add_argument("--end", type=int, default=300)
    ap.add_argument("--a-from", dest="a_from", type=int, default=101)
    ap.add_argument("--a-to", dest="a_to", type=int, default=200)
    ap.add_argument("--keep", action="store_true", help="не удалять строки батчей (для проверок)")
    args = ap.parse_args()
    setup_log(f"run_{args.mode}")
    conn = connect()
    cur = conn.cursor()
    {"main": run_main, "aa_n": run_aa_n, "window": run_window}[args.mode](conn, cur, args)
    conn.close()