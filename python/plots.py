from pathlib import Path
import sys

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import pandas as pd

ROOT = Path(__file__).resolve().parent.parent
EXPORTS = ROOT / "results" / "exports"
PERFORMANCE = ROOT / "results" / "performance"
OUT = ROOT / "results" / "figures"
OUT.mkdir(parents=True, exist_ok=True)


def read_csv(name, required, directory=EXPORTS):
    path = directory / name
    if not path.exists():
        print(f"SKIP {name}: файл экспорта отсутствует")
        return None
    df = pd.read_csv(path)
    missing = set(required) - set(df.columns)
    if missing:
        print(f"SKIP {name}: отсутствуют столбцы {sorted(missing)}")
        return None
    return df


def save(fig, name):
    fig.tight_layout()
    fig.savefig(OUT / name, dpi=180, bbox_inches="tight")
    plt.close(fig)
    print(f"OK {OUT / name}")


def plot_aa():
    df = read_csv("aa_distribution.csv", ["scenario", "seed", "feature", "psi"])
    th = read_csv("thresholds.csv", ["scenario", "feature", "q99"])
    if df is None or th is None:
        return
    scenarios = sorted(set(df.scenario.dropna()) & set(th.scenario.dropna()))
    if not scenarios:
        print("SKIP A/A: нет общих сценариев в двух файлах")
        return
    for scenario in scenarios:
        d = df[(df.scenario == scenario) & (df.seed >= 101)].copy()
        t = th[th.scenario == scenario].set_index("feature").q99
        features = sorted(set(d.feature) & set(t.index))
        if not features:
            continue
        fig, ax = plt.subplots(figsize=(11, 5.5))
        data = [d.loc[d.feature == f, "psi"].dropna().values for f in features]
        boxplot_kwargs = {"showfliers": False}
        version_parts = tuple(int(part) for part in matplotlib.__version__.split(".")[:2])
        if version_parts >= (3, 9):
            boxplot_kwargs["tick_labels"] = features
        else:
            boxplot_kwargs["labels"] = features
        ax.boxplot(data, **boxplot_kwargs)
        for i, f in enumerate(features, 1):
            ax.scatter([i], [t[f]], marker="D", s=28, zorder=3,
                       label="99-й процентиль A/A" if i == 1 else None)
        ax.set_title(f"Распределение PSI в A/A ({scenario})")
        ax.set_ylabel("PSI")
        ax.set_xlabel("Признак")
        ax.tick_params(axis="x", rotation=25)
        ax.legend()
        save(fig, f"aa_distribution_{scenario}.png")


def plot_controlled():
    df = read_csv("controlled_drift.csv", ["kind", "feature", "param", "psi"])
    if df is None:
        return
    df = df.dropna(subset=["param", "psi"])
    for (kind, feature), d in df.groupby(["kind", "feature"]):
        d = d.sort_values("param")
        fig, ax = plt.subplots(figsize=(7.5, 4.5))
        ax.plot(d.param, d.psi, marker="o")
        ax.axhline(0.10, linestyle="--", label="PSI = 0,10")
        ax.axhline(0.25, linestyle=":", label="PSI = 0,25")
        ax.set_title(f"Зависимость PSI от параметра {kind}: {feature}")
        ax.set_xlabel("Параметр искажения")
        ax.set_ylabel("PSI")
        ax.legend()
        save(fig, f"controlled_{kind}_{feature}.png")


def plot_windows():
    df = read_csv("window_drift.csv", ["window_no", "feature", "psi"])
    if df is None:
        return
    pivot = df.pivot_table(index="feature", columns="window_no", values="psi", aggfunc="first")
    fig, ax = plt.subplots(figsize=(11, 5.5))
    im = ax.imshow(pivot.values, aspect="auto", interpolation="nearest")
    ax.set_yticks(range(len(pivot.index)), labels=pivot.index)
    ax.set_xticks(range(len(pivot.columns)), labels=pivot.columns)
    ax.set_xlabel("Номер временного окна")
    ax.set_ylabel("Признак")
    ax.set_title("PSI по признакам и временным окнам")
    fig.colorbar(im, ax=ax, label="PSI")
    save(fig, "window_psi_heatmap.png")


def plot_scaling():
    df = read_csv("scaling.csv", ["n_rows", "median_seconds"], directory=PERFORMANCE)
    if df is None:
        return
    df = df.sort_values("n_rows")
    fig, ax = plt.subplots(figsize=(7.5, 4.5))
    ax.plot(df.n_rows, df.median_seconds, marker="o")
    ax.set_xscale("log")
    ax.set_yscale("log")
    ax.set_xlabel("Число строк")
    ax.set_ylabel("Медианное время, с")
    ax.set_title("Масштабирование SQL-нагрузки")
    save(fig, "scaling.png")


def main():
    if not EXPORTS.exists():
        print(f"Нет каталога {EXPORTS}. Сначала выполните SQL-экспорт.")
        return 2
    plot_aa()
    plot_controlled()
    plot_windows()
    plot_scaling()
    print("Построение графиков завершено. Отсутствующие CSV не имитировались.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
