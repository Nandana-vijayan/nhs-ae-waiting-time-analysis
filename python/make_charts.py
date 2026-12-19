"""
make_charts.py: build the README charts from the SQL reporting views.

    python python/make_charts.py      (run run_pipeline.py first)

All numbers come from views in nhs_ae_analysis.db. Python only draws.
Requires: matplotlib
"""
import sqlite3
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
DB = ROOT / "nhs_ae_analysis.db"
OUT = ROOT / "outputs" / "charts"

INK, INK2, GRID = "#191919", "#666666", "#e5e5e5"
BLUE, BLUE_LIGHT, GREY, CRITICAL = "#257de0", "#9dc8f7", "#9c9c9c", "#dc3c3d"

plt.rcParams.update({
    "font.family": "DejaVu Sans", "font.size": 10,
    "axes.edgecolor": GRID, "axes.labelcolor": INK2, "axes.titlecolor": INK,
    "axes.titlesize": 13, "axes.titleweight": "bold", "axes.titlelocation": "left",
    "xtick.color": INK2, "ytick.color": INK2,
    "axes.spines.top": False, "axes.spines.right": False,
    "axes.grid": True, "grid.color": GRID, "grid.linewidth": 0.8,
    "figure.dpi": 150, "savefig.bbox": "tight", "savefig.facecolor": "white",
})


def q(conn, sql):
    return conn.execute(sql).fetchall()


def targets(conn):
    return dict(q(conn, "SELECT target_code, pct_within_4h FROM ref_target"))


def target_line(ax, value, label, axis="x"):
    line = ax.axvline if axis == "x" else ax.axhline
    line(value, color=INK, linewidth=1, linestyle=(0, (4, 3)), zorder=2.5)
    if axis == "x":
        ax.text(value, 1.01, label, transform=ax.get_xaxis_transform(),
                ha="center", va="bottom", fontsize=8.5, color=INK)
    else:
        ax.text(1.0, value, f" {label}", transform=ax.get_yaxis_transform(),
                ha="left", va="center", fontsize=8.5, color=INK)


def chart_regions(conn, t):
    rows = q(conn, "SELECT region, pct_within4h_all FROM vw_region_summary ORDER BY pct_within4h_all")
    eng = q(conn, "SELECT ROUND(100.0*SUM(within4h_all)/SUM(att_all),2) FROM vw_provider_metrics")[0][0]
    fig, ax = plt.subplots(figsize=(9, 4.6))
    labels, vals = zip(*rows)
    bars = ax.barh(labels, vals, color=BLUE, height=0.6, zorder=2)
    for b, v in zip(bars, vals):
        ax.text(v - 0.4, b.get_y() + b.get_height() / 2, f"{v:.1f}%", va="center", ha="right",
                color="white", fontsize=9, fontweight="bold")
    target_line(ax, t["OPERATIONAL_2025_26"], "78% target")
    target_line(ax, t["OPERATIONAL_2026_27"], "82% target")
    ax.axvline(eng, color=INK2, linewidth=1, zorder=1)
    ax.text(eng, 1.01, f"England {eng:.1f}%", transform=ax.get_xaxis_transform(),
            ha="center", va="bottom", fontsize=8.5, color=INK2)
    ax.set_xlim(60, 85)
    ax.grid(axis="y", visible=False)
    ax.set_xlabel("% of A&E patients (all types) seen within 4 hours, June 2026")
    ax.set_title("No NHS England region meets the 78% operational target", pad=22)
    fig.savefig(OUT / "01_regional_4hr_performance.png")
    plt.close(fig)


def chart_funnel(conn):
    rows = q(conn, """SELECT att_t1, pct_within4h_t1, england_pct, overdispersion_phi, funnel_status
                      FROM vw_funnel_plot""")
    p = rows[0][2] / 100
    phi = rows[0][3]
    fig, ax = plt.subplots(figsize=(9, 5.4))
    groups = {
        "Below 95% limit": ([r for r in rows if r[4][0] in "12"], CRITICAL, "v"),
        "Within expected variation": ([r for r in rows if r[4][0] == "3"], GREY, "o"),
        "Above 95% limit": ([r for r in rows if r[4][0] in "45"], BLUE, "^"),
    }
    for label, (pts, color, marker) in groups.items():
        ax.scatter([r[0] for r in pts], [r[1] for r in pts], s=34, color=color, marker=marker,
                   edgecolor="white", linewidth=1, label=f"{label} ({len(pts)})", zorder=3)
    n = list(range(1500, 37001, 250))
    for z, style in ((1.96, (0, (4, 3))), (3.09, "-")):
        lo = [100 * (p - z * (p * (1 - p) * phi / x) ** 0.5) for x in n]
        hi = [100 * (p + z * (p * (1 - p) * phi / x) ** 0.5) for x in n]
        lab = "95% limits" if z == 1.96 else "99.8% limits"
        ax.plot(n, lo, color=INK2, linewidth=1, linestyle=style, label=lab, zorder=2)
        ax.plot(n, hi, color=INK2, linewidth=1, linestyle=style, zorder=2)
    ax.axhline(100 * p, color=INK, linewidth=1)
    ax.text(36500, 100 * p + 0.8, f"England {100 * p:.1f}%", ha="right", fontsize=8.5, color=INK)
    ax.set_xlabel("Type 1 attendances in June 2026 (ED size)")
    ax.set_ylabel("% within 4 hours (Type 1)")
    ax.set_title("Funnel plot: Type 1 EDs vs England, adjusted for overdispersion", pad=10)
    ax.legend(frameon=False, fontsize=8.5, loc="lower right", ncol=2)
    fig.savefig(OUT / "02_funnel_plot_type1_eds.png")
    plt.close(fig)


def chart_pareto(conn):
    rows = q(conn, "SELECT cumulative_pct_providers, cumulative_pct_breaches FROM vw_breach_pareto ORDER BY breach_rank")
    x = [0] + [r[0] for r in rows]
    y = [0] + [r[1] for r in rows]
    fig, ax = plt.subplots(figsize=(8, 5))
    ax.plot(x, y, color=BLUE, linewidth=2, label="Actual concentration")
    ax.plot([0, 100], [0, 100], color=GREY, linewidth=1, linestyle=(0, (4, 3)), label="Perfectly even spread")
    for share in (50, 80):
        px = next(a for a, b in zip(x, y) if b >= share)
        ax.scatter([px], [share], s=50, color=BLUE, edgecolor="white", linewidth=2, zorder=3)
        ax.annotate(f"{px:.0f}% of EDs carry {share}% of breaches", (px, share),
                    xytext=(10, -14), textcoords="offset points", fontsize=9, color=INK)
    ax.set_xlim(0, 100)
    ax.set_ylim(0, 102)
    ax.set_xlabel("Cumulative % of Type 1 EDs (largest breach volume first)")
    ax.set_ylabel("Cumulative % of 4-hour breaches")
    ax.set_title("4-hour breaches are spread widely, not held by a few EDs")
    ax.legend(frameon=False, loc="lower right")
    fig.savefig(OUT / "03_breach_pareto.png")
    plt.close(fig)


def chart_scenarios(conn, t):
    rows = q(conn, "SELECT breach_reduction_pct, projected_pct_all_types FROM vw_target_scenarios ORDER BY 1")
    x, y = zip(*rows)
    fig, ax = plt.subplots(figsize=(8, 4.6))
    ax.plot(x, y, color=BLUE, linewidth=2, marker="o", markersize=6,
            markeredgecolor="white", markeredgewidth=1.5, zorder=3)
    target_line(ax, t["OPERATIONAL_2025_26"], "78%", axis="y")
    target_line(ax, t["OPERATIONAL_2026_27"], "82%", axis="y")
    for xv, yv in rows:
        if xv in (0, 15, 30):
            ax.annotate(f"{yv:.1f}%", (xv, yv), xytext=(-4, 9), textcoords="offset points",
                        ha="right", fontsize=9, color=INK)
    ax.set_xlabel("Reduction in 4-hour breaches at every provider (%)")
    ax.set_ylabel("Projected England % within 4h (all types)")
    ax.set_title("A 15% cut in breaches reaches 78%; 82% needs 30%")
    fig.savefig(OUT / "04_target_scenarios.png")
    plt.close(fig)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(DB)
    t = targets(conn)
    chart_regions(conn, t)
    chart_funnel(conn)
    chart_pareto(conn)
    chart_scenarios(conn, t)
    conn.close()
    print(f"Charts written to {OUT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
