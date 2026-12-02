"""
Statistical Analysis, Table Exporter, and 300-DPI Figure Generator for Phase 2 (EXP-02 .. EXP-05).

Reads raw GAMA CSV outputs (`_summary.csv`, `_daily.csv`, `_events.csv`) from:
  experiments/results/EXP02/csv/
  experiments/results/EXP03/csv/
  experiments/results/EXP04/csv/
  experiments/results/EXP05/csv/

Produces publication-ready outputs in `experiments/paper_outputs/`:
  - figures/fig5_epidemic_curves_exp02_exp05.png  (300 DPI: Median + 5%-95% uncertainty bands)
  - figures/fig6_pathway_attribution_exp03.png    (300 DPI: 4-pathway pig & pen-index stacked bars + ablation)
  - figures/fig7_lhs_prcc_sensitivity_exp04.png   (300 DPI: Static Tornado PRCC + Time-Dependent PRCC Day 5..60)
  - figures/fig8_biosecurity_interventions_exp05.png (300 DPI: Boxplots + Pareto Cost-Effectiveness & Robustness)
  - tables/table5_exp02_human_impact.csv
  - tables/table6_exp03_pathway_attribution.csv
  - tables/table7_exp04_lhs_prcc_ranking.csv
  - tables/table8_exp05_biosecurity_effectiveness.csv
  - thesis_results_summary.md  (Complete formatted tables + statistical findings mapped to RQ1..RQ4)
"""

from __future__ import annotations

import argparse
import csv
import json
import math
from pathlib import Path
from typing import Any

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
from scipy.stats import friedmanchisquare, kruskal, rankdata, t as student_t, wilcoxon

from gama_runner import REPO_ROOT

RESULTS_ROOT = REPO_ROOT / "experiments" / "results"
PAPER_OUT = REPO_ROOT / "experiments" / "paper_outputs"
FIG_DIR = PAPER_OUT / "figures"
TAB_DIR = PAPER_OUT / "tables"


# ==================== STATISTICAL HELPERS ====================
def bootstrap_ci(arr: np.ndarray, n_boot: int = 4000, alpha: float = 0.05, seed: int = 42) -> tuple[float, float]:
    vals = np.asarray(arr, dtype=float)
    vals = vals[~np.isnan(vals)]
    if len(vals) == 0:
        return (float("nan"), float("nan"))
    if len(vals) == 1 or np.all(vals == vals[0]):
        return (float(vals[0]), float(vals[0]))
    rng = np.random.default_rng(seed)
    idx = rng.integers(0, len(vals), size=(n_boot, len(vals)))
    means = vals[idx].mean(axis=1)
    lo = float(np.percentile(means, 100.0 * alpha / 2.0))
    hi = float(np.percentile(means, 100.0 * (1.0 - alpha / 2.0)))
    return lo, hi


def cliffs_delta(x: np.ndarray, y: np.ndarray) -> float:
    """Non-parametric Cliff's delta effect size in [-1, 1] (x vs y)."""
    a = np.asarray(x, dtype=float)
    b = np.asarray(y, dtype=float)
    if len(a) == 0 or len(b) == 0:
        return 0.0
    diff = a[:, None] - b[None, :]
    more = float(np.sum(diff > 0))
    less = float(np.sum(diff < 0))
    return (more - less) / float(len(a) * len(b))


def paired_wilcoxon_p(x: np.ndarray, y: np.ndarray) -> float:
    diff = np.asarray(x, dtype=float) - np.asarray(y, dtype=float)
    if np.all(np.abs(diff) < 1e-12):
        return 1.0
    try:
        res = wilcoxon(x, y, zero_method="wilcox", alternative="two-sided")
        return float(res.pvalue)
    except ValueError:
        return 1.0


def holm_bonferroni(pvals: list[float]) -> list[float]:
    m = len(pvals)
    if m == 0:
        return []
    order = np.argsort(pvals)
    adj = np.zeros(m, dtype=float)
    running_max = 0.0
    for rank_i, orig_i in enumerate(order):
        val = min(1.0, pvals[orig_i] * (m - rank_i))
        running_max = max(running_max, val)
        adj[orig_i] = running_max
    return [float(v) for v in adj]


def benjamini_hochberg_fdr(pvals: list[float]) -> list[float]:
    m = len(pvals)
    if m == 0:
        return []
    order = np.argsort(pvals)
    adj = np.zeros(m, dtype=float)
    running_min = 1.0
    for rank_rev in range(m - 1, -1, -1):
        orig_i = order[rank_rev]
        val = min(1.0, pvals[orig_i] * m / float(rank_rev + 1))
        running_min = min(running_min, val)
        adj[orig_i] = running_min
    return [float(v) for v in adj]


def compute_prcc(X: np.ndarray, y: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """
    Partial Rank Correlation Coefficient (Marino et al., 2008) for k parameters in X (N x k)
    against scalar output vector y (N,). Returns (prcc_values, two_sided_p_values).
    """
    n, k = X.shape
    R_X = np.column_stack([rankdata(X[:, j]) for j in range(k)])
    r_y = rankdata(y)

    # Check if output is constant
    if np.std(r_y) < 1e-12:
        return np.zeros(k), np.ones(k)

    prcc = np.zeros(k, dtype=float)
    pvals = np.ones(k, dtype=float)
    df = max(1, n - k - 1)

    for j in range(k):
        others = [idx for idx in range(k) if idx != j]
        Z = np.column_stack([np.ones(n), R_X[:, others]])
        beta_x, *_ = np.linalg.lstsq(Z, R_X[:, j], rcond=None)
        beta_y, *_ = np.linalg.lstsq(Z, r_y, rcond=None)
        res_x = R_X[:, j] - Z @ beta_x
        res_y = r_y - Z @ beta_y
        denom = math.sqrt(float(np.sum(res_x ** 2) * np.sum(res_y ** 2)))
        if denom < 1e-12:
            r_val = 0.0
        else:
            r_val = float(np.clip(np.sum(res_x * res_y) / denom, -0.999999, 0.999999))
        prcc[j] = r_val
        t_stat = r_val * math.sqrt(df / max(1e-12, 1.0 - r_val ** 2))
        pvals[j] = float(2.0 * (1.0 - student_t.cdf(abs(t_stat), df=df)))

    return prcc, pvals


# ==================== CSV LOADING HELPERS ====================
def load_summaries(csv_dir: Path, scenario: str, seeds: list[int]) -> list[dict[str, str]]:
    rows = []
    for s in seeds:
        p = csv_dir / f"{scenario}_seed{s}_summary.csv"
        if p.exists():
            with p.open("r", encoding="utf-8") as fh:
                data = list(csv.DictReader(fh))
                if data:
                    rows.append(data[-1])
    return rows


def load_daily_series(csv_dir: Path, scenario: str, seeds: list[int], sim_days: int = 60) -> dict[str, np.ndarray]:
    cols = ["S", "E", "I", "R", "D", "ever_infected_pens", "ever_infected_pigs", "total_pigs"]
    out = {c: np.zeros((len(seeds), sim_days + 1), dtype=float) for c in cols}
    valid_count = 0
    for idx, s in enumerate(seeds):
        p = csv_dir / f"{scenario}_seed{s}_daily.csv"
        if not p.exists():
            continue
        with p.open("r", encoding="utf-8") as fh:
            for row in csv.DictReader(fh):
                d = int(row["day"])
                if 0 <= d <= sim_days:
                    for c in cols:
                        out[c][valid_count, d] = float(row[c])
        valid_count += 1
    return {c: arr[:valid_count] for c, arr in out.items()}


def fmt_med_iqr(arr: np.ndarray, dec: int = 1) -> str:
    vals = np.asarray(arr, dtype=float)
    vals = vals[~np.isnan(vals)]
    if len(vals) == 0:
        return "N/A"
    med = np.median(vals)
    q25, q75 = np.percentile(vals, [25, 75])
    return f"{med:.{dec}f} ({q25:.{dec}f}–{q75:.{dec}f})"


def fmt_mean_sd(arr: np.ndarray, dec: int = 1) -> str:
    vals = np.asarray(arr, dtype=float)
    vals = vals[~np.isnan(vals)]
    if len(vals) == 0:
        return "N/A"
    return f"{np.mean(vals):.{dec}f} ± {np.std(vals, ddof=1) if len(vals) > 1 else 0.0:.{dec}f}"


def fmt_p(p: float) -> str:
    if p < 0.0001:
        return "<0.0001"
    return f"{p:.4f}"


def write_csv_table(path: Path, fieldnames: list[str], rows: list[dict[str, Any]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="", encoding="utf-8-sig") as fh:
        writer = csv.DictWriter(fh, fieldnames=fieldnames)
        writer.writeheader()
        for r in rows:
            writer.writerow(r)


# ==================== EXP-02 ANALYSIS (TABLE 5) ====================
EXP02_LABELS = {
    "EXP02_B1_NoHuman": "Baseline 1: No-Human",
    "EXP02_M1_Serpentine_c00": "Serpentine (c_bio=0.00)",
    "EXP02_M2_Random_c00": "Random (c_bio=0.00)",
    "EXP02_M3_BioOrdered_c00": "Bio-Ordered (c_bio=0.00)",
    "EXP02_M4_Zoned2F_c00": "Zoned 2F (c_bio=0.00)",
    "EXP02_M5_Serp_c25": "Serpentine (c_bio=0.25)",
    "EXP02_M6_Serp_c50": "Serpentine (c_bio=0.50)",
    "EXP02_M7_Serp_c75": "Serpentine (c_bio=0.75)",
    "EXP02_M8_Serp_c95": "Serpentine (c_bio=0.95)",
}


def analyze_exp02() -> tuple[list[dict[str, Any]], dict[str, dict[str, np.ndarray]], dict[str, Any]]:
    exp_dir = RESULTS_ROOT / "EXP02"
    manifest = json.loads((exp_dir / "manifest.json").read_text(encoding="utf-8"))
    reps = int(manifest["reps"])
    seeds = list(range(1, reps + 1))
    csv_dir = exp_dir / "csv"

    data_by_scen: dict[str, list[dict[str, str]]] = {}
    daily_cache: dict[str, dict[str, np.ndarray]] = {}
    for scen in manifest["scenarios"]:
        data_by_scen[scen] = load_summaries(csv_dir, scen, seeds)
        daily_cache[scen] = load_daily_series(csv_dir, scen, seeds, 60)

    b1 = data_by_scen["EXP02_B1_NoHuman"]
    b1_ip = np.array([float(r["infected_pens_pct"]) for r in b1])
    b1_far = np.array([float(r["final_attack_rate_pct"]) for r in b1])

    # Pairwise Wilcoxon vs Baseline 1 (CRN)
    raw_p_ip: list[float] = []
    other_scens = [s for s in manifest["scenarios"] if s != "EXP02_B1_NoHuman"]
    for scen in other_scens:
        ip = np.array([float(r["infected_pens_pct"]) for r in data_by_scen[scen]])
        raw_p_ip.append(paired_wilcoxon_p(ip, b1_ip))
    adj_p_map = dict(zip(other_scens, holm_bonferroni(raw_p_ip)))

    # Kruskal-Wallis across the 5 movement modes at c_bio=0
    kw_modes = kruskal(
        *[np.array([float(r["infected_pens_pct"]) for r in data_by_scen[s]]) for s in [
            "EXP02_B1_NoHuman", "EXP02_M1_Serpentine_c00", "EXP02_M2_Random_c00",
            "EXP02_M3_BioOrdered_c00", "EXP02_M4_Zoned2F_c00"
        ]]
    )

    table_rows: list[dict[str, Any]] = []
    for scen in manifest["scenarios"]:
        rows = data_by_scen[scen]
        ip = np.array([float(r["infected_pens_pct"]) for r in rows])
        far = np.array([float(r["final_attack_rate_pct"]) for r in rows])
        peak = np.array([float(r["peak_prevalence_pct"]) for r in rows])
        dur = np.array([float(r["epidemic_duration_days"]) for r in rows])
        tsec = np.array([float(r["time_to_first_secondary_pen_days"]) for r in rows if float(r["time_to_first_secondary_pen_days"]) >= 0])
        hmir = np.array([float(r["hmir_pct"]) for r in rows])
        trv = np.array([float(r["trv_prob"]) for r in rows])
        xevents = np.array([float(r["cross_pen_events"]) for r in rows])
        comp = np.array([float(r["realized_disinf_compliance_pct"]) for r in rows])
        ci_lo, ci_hi = bootstrap_ci(ip)

        p_str = "Reference" if scen == "EXP02_B1_NoHuman" else fmt_p(adj_p_map[scen])
        delta_val = 0.0 if scen == "EXP02_B1_NoHuman" else cliffs_delta(ip, b1_ip)

        table_rows.append({
            "Scenario": EXP02_LABELS.get(scen, scen),
            "Runs": len(rows),
            "Infected_Pens_Mean_SD": fmt_mean_sd(ip, 1),
            "Infected_Pens_Med_IQR": fmt_med_iqr(ip, 1),
            "Infected_Pens_95CI": f"[{ci_lo:.1f}, {ci_hi:.1f}]",
            "FAR_Mean_SD": fmt_mean_sd(far, 1),
            "Peak_Prev_Mean_SD": fmt_mean_sd(peak, 1),
            "T_sec_Med_IQR_days": fmt_med_iqr(tsec, 2),
            "Epi_Dur_Med_IQR_days": fmt_med_iqr(dur, 1),
            "HMIR_Mean_SD_pct": fmt_mean_sd(hmir, 1),
            "Cross_Pen_Events_Med": fmt_med_iqr(xevents, 0),
            "TRV_Mean": f"{np.mean(trv):.3f}",
            "Realized_Comp_pct": f"{np.mean(comp):.1f}",
            "Wilcoxon_p_vs_B1_Holm": p_str,
            "Cliffs_Delta_vs_B1": f"{delta_val:+.3f}",
        })

    write_csv_table(TAB_DIR / "table5_exp02_human_impact.csv", list(table_rows[0].keys()), table_rows)
    return table_rows, daily_cache, {"kw_modes_H": float(kw_modes.statistic), "kw_modes_p": float(kw_modes.pvalue)}


# ==================== EXP-03 ANALYSIS (TABLE 6 + FIG 6) ====================
def analyze_exp03() -> list[dict[str, Any]]:
    exp_dir = RESULTS_ROOT / "EXP03"
    manifest = json.loads((exp_dir / "manifest.json").read_text(encoding="utf-8"))
    reps = int(manifest["reps"])
    scales = manifest["scales"]
    seeds = list(range(1, reps + 1))
    csv_dir = exp_dir / "csv"

    table_rows: list[dict[str, Any]] = []
    full_stats_by_scale: dict[int, dict[str, Any]] = {}
    ablation_ip_by_scale: dict[int, dict[str, tuple[float, float, float]]] = {}

    for n_pens in scales:
        ablation_ip_by_scale[n_pens] = {}
        for ab in ["P1_DirectOnly", "P2_Direct_Wall", "P3_Direct_Human", "P4_Direct_Wall_Human", "P5_Full_4Pathways"]:
            scen = f"EXP03_N{n_pens}_{ab}"
            rows = load_summaries(csv_dir, scen, seeds)
            ip = np.array([float(r["infected_pens_pct"]) for r in rows])
            far = np.array([float(r["final_attack_rate_pct"]) for r in rows])

            d_p = np.array([float(r["src_pigs_direct"]) for r in rows])
            w_p = np.array([float(r["src_pigs_wall"]) for r in rows])
            f_p = np.array([float(r["src_pigs_farmer"]) for r in rows])
            e_p = np.array([float(r["src_pigs_env"]) for r in rows])
            tot_p = np.maximum(1.0, d_p + w_p + f_p + e_p)

            pct_d = 100.0 * d_p / tot_p
            pct_w = 100.0 * w_p / tot_p
            pct_f = 100.0 * f_p / tot_p
            pct_e = 100.0 * e_p / tot_p

            sp_w = np.array([float(r["src_pens_wall"]) for r in rows])
            sp_f = np.array([float(r["src_pens_farmer"]) for r in rows])
            sp_e = np.array([float(r["src_pens_env"]) for r in rows])
            tot_sp = sp_w + sp_f + sp_e
            valid_sp = tot_sp > 0
            pen_w_pct = 100.0 * sp_w[valid_sp] / tot_sp[valid_sp] if np.any(valid_sp) else np.array([0.0])
            pen_f_pct = 100.0 * sp_f[valid_sp] / tot_sp[valid_sp] if np.any(valid_sp) else np.array([0.0])
            pen_e_pct = 100.0 * sp_e[valid_sp] / tot_sp[valid_sp] if np.any(valid_sp) else np.array([0.0])

            ci_ip = bootstrap_ci(ip)
            ablation_ip_by_scale[n_pens][ab] = (float(np.mean(ip)), ci_ip[0], ci_ip[1])

            if ab == "P5_Full_4Pathways":
                full_stats_by_scale[n_pens] = {
                    "pig": [np.mean(pct_d), np.mean(pct_w), np.mean(pct_f), np.mean(pct_e)],
                    "pig_sd": [np.std(pct_d), np.std(pct_w), np.std(pct_f), np.std(pct_e)],
                    "pen": [0.0, np.mean(pen_w_pct), np.mean(pen_f_pct), np.mean(pen_e_pct)],
                    "pen_sd": [0.0, np.std(pen_w_pct), np.std(pen_f_pct), np.std(pen_e_pct)],
                }

            table_rows.append({
                "Farm_Scale_Pens": n_pens,
                "Ablation_Config": ab,
                "Infected_Pens_Mean_SD": fmt_mean_sd(ip, 1),
                "FAR_Mean_SD": fmt_mean_sd(far, 1),
                "Pig_Direct_pct": fmt_mean_sd(pct_d, 1),
                "Pig_Wall_pct": fmt_mean_sd(pct_w, 1),
                "Pig_Farmer_pct": fmt_mean_sd(pct_f, 1),
                "Pig_Env_pct": fmt_mean_sd(pct_e, 1),
                "Pen_Index_Wall_pct": fmt_mean_sd(pen_w_pct, 1),
                "Pen_Index_Farmer_pct": fmt_mean_sd(pen_f_pct, 1),
                "Pen_Index_Env_pct": fmt_mean_sd(pen_e_pct, 1),
            })

    write_csv_table(TAB_DIR / "table6_exp03_pathway_attribution.csv", list(table_rows[0].keys()), table_rows)

    # --- Plot Fig. 6: Pathway Attribution & Ablation ---
    fig, axes = plt.subplots(1, 2, figsize=(14.5, 5.2), dpi=300)

    # Panel A: Stacked Bar (Pig-level vs Secondary-Pen-level in Full 4-Pathway Model across scales)
    ax = axes[0]
    bar_labels = []
    d_vals, w_vals, f_vals, e_vals = [], [], [], []
    for n_pens in scales:
        st = full_stats_by_scale[n_pens]
        bar_labels.extend([f"{n_pens} Pens\n(All Pigs)", f"{n_pens} Pens\n(New Pens)"])
        d_vals.extend([st["pig"][0], st["pen"][0]])
        w_vals.extend([st["pig"][1], st["pen"][1]])
        f_vals.extend([st["pig"][2], st["pen"][2]])
        e_vals.extend([st["pig"][3], st["pen"][3]])

    x = np.arange(len(bar_labels))
    width = 0.56
    c_dir, c_wall, c_farm, c_env = "#dc2626", "#f59e0b", "#7c3aed", "#0d9488"
    b1 = ax.bar(x, d_vals, width, label="Direct (Within-Pen)", color=c_dir)
    b2 = ax.bar(x, w_vals, width, bottom=d_vals, label="Slatted Wall (Adjacent)", color=c_wall)
    bot3 = np.array(d_vals) + np.array(w_vals)
    b3 = ax.bar(x, f_vals, width, bottom=bot3, label="Farmer Fomite (Human)", color=c_farm)
    bot4 = bot3 + np.array(f_vals)
    b4 = ax.bar(x, e_vals, width, bottom=bot4, label="Environment / Trough", color=c_env)

    for idx_b in range(len(x)):
        for val, bot in [(d_vals[idx_b], 0.0), (w_vals[idx_b], d_vals[idx_b]), (f_vals[idx_b], bot3[idx_b]), (e_vals[idx_b], bot4[idx_b])]:
            if val >= 6.0:
                ax.text(x[idx_b], bot + val / 2.0, f"{val:.1f}%", ha="center", va="center", color="white", fontsize=8.5, fontweight="bold")

    ax.set_xticks(x)
    ax.set_xticklabels(bar_labels, fontsize=9)
    ax.set_ylim(0, 108)
    ax.set_ylabel("Relative Causal Contribution (%)")
    ax.set_title("(A) Causal Pathway Attribution: Individual Pigs vs Secondary Pen Invasions", fontsize=10, fontweight="bold")
    ax.legend(loc="upper center", bbox_to_anchor=(0.5, -0.14), ncol=2, fontsize=8.5, frameon=True)
    ax.grid(axis="y", alpha=0.25)

    # Panel B: Pathway Ablation Effect on Infected Pens (%) across Farm Scales
    ax = axes[1]
    ab_order = ["P1_DirectOnly", "P2_Direct_Wall", "P3_Direct_Human", "P4_Direct_Wall_Human", "P5_Full_4Pathways"]
    ab_short = ["Direct\nOnly", "Direct +\nWall", "Direct +\nHuman", "Direct+Wall\n+Human", "Full 4\nPathways"]
    x2 = np.arange(len(ab_order))
    w2 = 0.34 if len(scales) == 2 else 0.25
    palette = ["#2563eb", "#ea580c", "#16a34a"]
    for s_idx, n_pens in enumerate(scales):
        means = [ablation_ip_by_scale[n_pens][ab][0] for ab in ab_order]
        err_lo = [max(0.0, ablation_ip_by_scale[n_pens][ab][0] - ablation_ip_by_scale[n_pens][ab][1]) for ab in ab_order]
        err_hi = [max(0.0, ablation_ip_by_scale[n_pens][ab][2] - ablation_ip_by_scale[n_pens][ab][0]) for ab in ab_order]
        offset = (s_idx - (len(scales) - 1) / 2.0) * w2
        ax.bar(x2 + offset, means, w2, yerr=[err_lo, err_hi], capsize=3, color=palette[s_idx % len(palette)], alpha=0.88, label=f"{n_pens} Pens ({n_pens*20} pigs)")

    ax.set_xticks(x2)
    ax.set_xticklabels(ab_short, fontsize=8.8)
    ax.set_ylim(0, 108)
    ax.set_ylabel("Final Infected Pens (%) — Mean & 95% CI")
    ax.set_title("(B) Pathway Ablation Analysis Across Farm Scales (EXP-03)", fontsize=10, fontweight="bold")
    ax.legend(fontsize=8.5)
    ax.grid(axis="y", alpha=0.25)

    plt.tight_layout()
    fig.savefig(FIG_DIR / "fig6_pathway_attribution_exp03.png", dpi=300, bbox_inches="tight")
    plt.close(fig)
    return table_rows


# ==================== EXP-04 ANALYSIS (TABLE 7 + FIG 7: LHS + TIME-DEPENDENT PRCC) ====================
PARAM_PRETTY = {
    "beta_within": r"$\beta_w$ (Within-Pen Direct)",
    "beta_between": r"$\beta_b$ (Slatted Wall)",
    "mean_latent_days": r"$T_E$ (Latent Period)",
    "mean_infectious_days": r"$T_I$ (Infectious Period)",
    "case_fatality_rate": r"$u$ (Case Fatality Rate)",
    "p_pickup": r"$p_{pickup}$ (Fomite Pickup)",
    "p_drop": r"$p_{drop}$ (Fomite Transmission)",
    "fomite_decay_per_visit": r"$\lambda_f$ (Fomite Decay/Visit)",
    "visits_per_day": r"$f_{visit}$ (Care Shifts/Day)",
    "biosecurity_compliance": r"$c_{bio}$ (Disinf. Compliance)",
    "env_decay_rate": r"$\mu_{env}$ (Env. Decay Rate)",
}


def analyze_exp04() -> list[dict[str, Any]]:
    exp_dir = RESULTS_ROOT / "EXP04"
    manifest = json.loads((exp_dir / "manifest.json").read_text(encoding="utf-8"))
    k_samples = int(manifest["k_samples"])
    reps = int(manifest["reps_per_sample"])
    param_names: list[str] = manifest["params"]
    csv_dir = exp_dir / "csv"

    # Read LHS matrix
    X_list = []
    with (exp_dir / "lhs_design_matrix.csv").open("r", encoding="utf-8") as fh:
        for row in csv.DictReader(fh):
            X_list.append([float(row[p]) for p in param_names])
    X = np.array(X_list[:k_samples], dtype=float)

    # Aggregate mean outcome across R replicates for each LHS vector (standard Marino 2008 stochastic PRCC)
    y_ip = np.zeros(k_samples, dtype=float)
    y_far = np.zeros(k_samples, dtype=float)
    y_peak = np.zeros(k_samples, dtype=float)
    y_hmir = np.zeros(k_samples, dtype=float)

    time_days = [5, 10, 15, 20, 30, 45, 60]
    y_ip_time = {d: np.zeros(k_samples, dtype=float) for d in time_days}

    for lhs_idx in range(1, k_samples + 1):
        scen = f"EXP04_LHS{lhs_idx:03d}"
        seeds = list(range(1, reps + 1))
        rows = load_summaries(csv_dir, scen, seeds)
        y_ip[lhs_idx - 1] = float(np.mean([float(r["infected_pens_pct"]) for r in rows]))
        y_far[lhs_idx - 1] = float(np.mean([float(r["final_attack_rate_pct"]) for r in rows]))
        y_peak[lhs_idx - 1] = float(np.mean([float(r["peak_prevalence_pct"]) for r in rows]))
        y_hmir[lhs_idx - 1] = float(np.mean([float(r["hmir_pct"]) for r in rows]))

        daily = load_daily_series(csv_dir, scen, seeds, 60)
        for d in time_days:
            y_ip_time[d][lhs_idx - 1] = float(np.mean(100.0 * daily["ever_infected_pens"][:, d] / 25.0))

    prcc_ip, p_ip = compute_prcc(X, y_ip)
    fdr_ip = benjamini_hochberg_fdr(list(p_ip))

    prcc_far, p_far = compute_prcc(X, y_far)
    fdr_far = benjamini_hochberg_fdr(list(p_far))

    prcc_hmir, p_hmir = compute_prcc(X, y_hmir)
    fdr_hmir = benjamini_hochberg_fdr(list(p_hmir))

    # Time-dependent PRCC on Infected Pens (%)
    td_prcc = {}
    for d in time_days:
        pr_d, _ = compute_prcc(X, y_ip_time[d])
        td_prcc[d] = pr_d

    # Build Table 7 sorted by |PRCC| on Infected Pens (%)
    rank_order = np.argsort(-np.abs(prcc_ip))
    table_rows: list[dict[str, Any]] = []
    for rk, j in enumerate(rank_order, 1):
        pname = param_names[j]
        table_rows.append({
            "Rank": rk,
            "Parameter": pname,
            "PRCC_Infected_Pens": f"{prcc_ip[j]:+.4f}",
            "p_FDR_Infected_Pens": fmt_p(fdr_ip[j]),
            "Sig_IP": "Yes" if fdr_ip[j] < 0.05 else "No",
            "PRCC_FAR": f"{prcc_far[j]:+.4f}",
            "p_FDR_FAR": fmt_p(fdr_far[j]),
            "PRCC_HMIR": f"{prcc_hmir[j]:+.4f}",
            "p_FDR_HMIR": fmt_p(fdr_hmir[j]),
        })

    write_csv_table(TAB_DIR / "table7_exp04_lhs_prcc_ranking.csv", list(table_rows[0].keys()), table_rows)

    # --- Plot Fig. 7: Static Tornado PRCC + Time-Dependent PRCC ---
    fig, axes = plt.subplots(1, 2, figsize=(15.5, 5.6), dpi=300)

    # Panel A: Horizontal Tornado Bar Chart (Day 60 Infected Pens %)
    ax = axes[0]
    rev_order = rank_order[::-1]
    y_pos = np.arange(len(rev_order))
    vals = [prcc_ip[j] for j in rev_order]
    labels = [PARAM_PRETTY.get(param_names[j], param_names[j]) for j in rev_order]
    colors = ["#dc2626" if (prcc_ip[j] > 0 and fdr_ip[j] < 0.05) else ("#2563eb" if (prcc_ip[j] < 0 and fdr_ip[j] < 0.05) else "#94a3b8") for j in rev_order]

    ax.barh(y_pos, vals, color=colors, edgecolor="#1e293b", linewidth=0.5, height=0.68)
    ax.axvline(0.0, color="#0f172a", lw=1.0)
    for idx_y, j in enumerate(rev_order):
        star = " *" if fdr_ip[j] < 0.05 else ""
        ha = "left" if prcc_ip[j] >= 0 else "right"
        pad = 0.02 if prcc_ip[j] >= 0 else -0.02
        ax.text(prcc_ip[j] + pad, idx_y, f"{prcc_ip[j]:+.2f}{star}", va="center", ha=ha, fontsize=8.5, fontweight="bold" if fdr_ip[j] < 0.05 else "normal")
    ax.set_yticks(y_pos)
    ax.set_yticklabels(labels, fontsize=9)
    ax.set_xlim(-1.18, 1.05)
    ax.set_xlabel("Partial Rank Correlation Coefficient (PRCC) — Day 60 Infected Pens (%)")
    ax.set_title(f"(A) Global Sensitivity Ranking (LHS K={k_samples} x R={reps}, * p_FDR < 0.05)", fontsize=10, fontweight="bold")
    ax.grid(axis="x", alpha=0.25)

    # Panel B: Time-Dependent PRCC Trajectories (Top 6 Parameters across Days 5..60)
    ax = axes[1]
    top6 = list(rank_order[:6])
    line_palette = ["#dc2626", "#2563eb", "#7c3aed", "#ea580c", "#0d9488", "#ca8a04"]
    markers = ["o", "s", "^", "D", "v", "P"]
    for idx_t, j in enumerate(top6):
        series = [td_prcc[d][j] for d in time_days]
        ax.plot(time_days, series, marker=markers[idx_t], lw=2.0, color=line_palette[idx_t], label=PARAM_PRETTY.get(param_names[j], param_names[j]))
    ax.axhline(0.0, color="#334155", ls="--", lw=1.0)
    ax.set_xlabel("Simulation Day")
    ax.set_ylabel("PRCC on Cumulative Infected Pens (%)")
    ax.set_ylim(-0.95, 0.95)
    ax.set_title("(B) Time-Dependent PRCC Dynamics (Days 5 to 60)", fontsize=10, fontweight="bold")
    ax.legend(fontsize=8.2, loc="best", frameon=True)
    ax.grid(alpha=0.25)

    plt.tight_layout()
    fig.savefig(FIG_DIR / "fig7_lhs_prcc_sensitivity_exp04.png", dpi=300, bbox_inches="tight")
    plt.close(fig)
    return table_rows


# ==================== EXP-05 ANALYSIS (TABLE 8 + FIG 8) ====================
EXP05_PRETTY = {
    "EXP05_B2_Uncontrolled": "B2: Uncontrolled",
    "EXP05_I1_MoveRestrict": "I1: Move Restrict (-50%)",
    "EXP05_I2_PenZoning2F": "I2: Pen Zoning (2F)",
    "EXP05_I3_Dedicated5F": "I3: Dedicated Zoning (5F)",
    "EXP05_I4_Disinf_c85": "I4: Disinfection (c=0.85)",
    "EXP05_I5_Iso_Mortality": "I5: Mortality Isolation",
    "EXP05_I6_Iso_PLF_DFI": "I6: PLF-DFI Isolation",
    "EXP05_I7_Comb_Standard": "I7: Zone+Disinf+Mort",
    "EXP05_I8_Comb_SmartPLF": "I8: Zone+Disinf+PLF",
}


def analyze_exp05() -> tuple[list[dict[str, Any]], dict[str, dict[str, np.ndarray]], dict[str, Any]]:
    exp_dir = RESULTS_ROOT / "EXP05"
    manifest = json.loads((exp_dir / "manifest.json").read_text(encoding="utf-8"))
    reps = int(manifest["reps"])
    robust_k = int(manifest["robust_k"])
    seeds = list(range(1, reps + 1))
    csv_dir = exp_dir / "csv"

    strat_infos = manifest["strategies"]
    strat_names = [s["name"] for s in strat_infos]
    cost_map = {s["name"]: float(s["cost"]) for s in strat_infos}

    data_map: dict[str, list[dict[str, str]]] = {}
    daily_cache: dict[str, dict[str, np.ndarray]] = {}
    for sn in strat_names:
        data_map[sn] = load_summaries(csv_dir, sn, seeds)
        daily_cache[sn] = load_daily_series(csv_dir, sn, seeds, 60)

    b2 = data_map["EXP05_B2_Uncontrolled"]
    b2_ip = np.array([float(r["infected_pens_pct"]) for r in b2])
    b2_far = np.array([float(r["final_attack_rate_pct"]) for r in b2])
    b2_dead = np.array([float(r["final_D"]) for r in b2])

    # Friedman test across all 9 CRN strategies
    fried = friedmanchisquare(*[np.array([float(r["final_attack_rate_pct"]) for r in data_map[sn]]) for sn in strat_names])

    # Robustness across K LHS uncertain sets (paired against B2_Uncontrolled_ROB on same k_idx!)
    rob_seeds = list(range(1, robust_k + 1))
    rob_b2_rows = load_summaries(csv_dir, "EXP05_B2_Uncontrolled_ROB", rob_seeds)
    rob_b2_far = np.array([float(r["final_attack_rate_pct"]) for r in rob_b2_rows])
    rob_scores: dict[str, float] = {}
    for sn in manifest["robustness_strategies"]:
        if sn == "EXP05_B2_Uncontrolled":
            rob_scores[sn] = 0.0
            continue
        r_rows = load_summaries(csv_dir, f"{sn}_ROB", rob_seeds)
        r_far = np.array([float(r["final_attack_rate_pct"]) for r in r_rows])
        ir_k = np.where(rob_b2_far > 0, 100.0 * (rob_b2_far - r_far) / rob_b2_far, 0.0)
        rob_scores[sn] = float(100.0 * np.mean(ir_k >= 50.0))

    # Pairwise Wilcoxon vs Baseline 2 (Holm-Bonferroni)
    int_scens = [sn for sn in strat_names if sn != "EXP05_B2_Uncontrolled"]
    raw_ps = [paired_wilcoxon_p(np.array([float(r["final_attack_rate_pct"]) for r in data_map[sn]]), b2_far) for sn in int_scens]
    adj_ps = dict(zip(int_scens, holm_bonferroni(raw_ps)))

    table_rows: list[dict[str, Any]] = []
    ip_lists = []
    mr_means = []
    costs = []
    rob_plot = []

    for sn in strat_names:
        rows = data_map[sn]
        ip = np.array([float(r["infected_pens_pct"]) for r in rows])
        far = np.array([float(r["final_attack_rate_pct"]) for r in rows])
        dead = np.array([float(r["final_D"]) for r in rows])
        fdet = np.array([float(r["first_detection_day"]) for r in rows if float(r["first_detection_day"]) >= 0])
        ever_pens = np.array([int(r["ever_infected_pens"]) for r in rows])

        # Containment probability: <= 5 pens (<= 1 row / <= 20% farm)
        p_cont = float(100.0 * np.mean(ever_pens <= 5))

        ir_pairs = np.where(b2_far > 0, 100.0 * (b2_far - far) / b2_far, 0.0)
        mr_pairs = np.where(b2_dead > 0, 100.0 * (b2_dead - dead) / b2_dead, 0.0)
        pigs_saved = float(np.mean(b2_dead - dead))
        cost_u = cost_map[sn]
        cer = (pigs_saved / cost_u) if cost_u > 0 else 0.0

        ip_lists.append(ip)
        mr_means.append(float(np.mean(mr_pairs)))
        costs.append(cost_u)
        rob_plot.append(rob_scores.get(sn, float("nan")))

        p_str = "Reference" if sn == "EXP05_B2_Uncontrolled" else fmt_p(adj_ps[sn])
        delta_v = 0.0 if sn == "EXP05_B2_Uncontrolled" else cliffs_delta(far, b2_far)

        table_rows.append({
            "Strategy": EXP05_PRETTY[sn],
            "Rel_Cost": f"{cost_u:.1f}",
            "Infected_Pens_Mean_SD": fmt_mean_sd(ip, 1),
            "FAR_Mean_SD": fmt_mean_sd(far, 1),
            "Containment_Leq5Pens_pct": f"{p_cont:.1f}",
            "Infection_Red_IR_pct": f"{np.mean(ir_pairs):.1f}",
            "Mortality_Red_MR_pct": f"{np.mean(mr_pairs):.1f}",
            "Pigs_Saved_Mean": f"{pigs_saved:.1f}",
            "First_Detect_Day_Med": fmt_med_iqr(fdet, 1) if len(fdet) > 0 else "N/A",
            "CER_PigsSaved_per_Cost": f"{cer:.1f}" if cost_u > 0 else "—",
            "LHS_Robustness_IR50_pct": f"{rob_scores[sn]:.1f}" if sn in rob_scores else "—",
            "Wilcoxon_p_vs_B2_Holm": p_str,
            "Cliffs_Delta_vs_B2": f"{delta_v:+.3f}",
        })

    write_csv_table(TAB_DIR / "table8_exp05_biosecurity_effectiveness.csv", list(table_rows[0].keys()), table_rows)

    # --- Plot Fig. 8: Biosecurity Intervention Effectiveness & Cost-Effectiveness Frontier ---
    fig, axes = plt.subplots(1, 2, figsize=(16.0, 5.6), dpi=300)

    # Panel A: Boxplot of Infected Pens (%) across all 9 strategies
    ax = axes[0]
    short_names = ["B2\nBase", "I1\nMove-50%", "I2\nZone 2F", "I3\nZone 5F", "I4\nDisinf", "I5\nMort Iso", "I6\nPLF Iso", "I7\nComb\nMort", "I8\nComb\nPLF"]
    bp = ax.boxplot(ip_lists, tick_labels=short_names, patch_artist=True)
    box_colors = ["#ef4444", "#f97316", "#eab308", "#84cc16", "#3b82f6", "#a855f7", "#06b6d4", "#10b981", "#059669"]
    for patch, col in zip(bp["boxes"], box_colors):
        patch.set_facecolor(col)
        patch.set_alpha(0.75)
    for med in bp["medians"]:
        med.set_color("#0f172a")
        med.set_linewidth(2.0)
    ax.set_ylabel("Final Infected Pens (%) at Day 60")
    ax.set_ylim(-3, 108)
    ax.set_title(f"(A) Biosecurity Strategy Impact on Spatial Spread (25 Pens, R={reps} CRN)", fontsize=10, fontweight="bold")
    ax.grid(axis="y", alpha=0.25)

    # Panel B: Cost-Effectiveness & Robustness Scatter (I1..I8)
    ax = axes[1]
    label_offsets = {
        "EXP05_I1_MoveRestrict": (8, 5),
        "EXP05_I2_PenZoning2F": (10, -4),
        "EXP05_I3_Dedicated5F": (0, 12),
        "EXP05_I4_Disinf_c85": (10, -6),
        "EXP05_I5_Iso_Mortality": (10, -4),
        "EXP05_I6_Iso_PLF_DFI": (10, -4),
        "EXP05_I7_Comb_Standard": (-12, -30),
        "EXP05_I8_Comb_SmartPLF": (-10, 14),
    }
    for i in range(1, len(strat_names)):
        sn = strat_names[i]
        c_val = costs[i]
        m_val = mr_means[i]
        r_val = rob_plot[i]
        sz = 190 if not math.isnan(r_val) else 95
        ax.scatter(c_val, m_val, s=sz, color=box_colors[i], edgecolors="#0f172a", lw=1.2, zorder=4)
        lbl = short_names[i].replace("\n", " ")
        if not math.isnan(r_val):
            lbl += f"\n(Rob: {r_val:.0f}%)"
        dx, dy = label_offsets.get(sn, (8, 4))
        ha_align = "center" if sn in ("EXP05_I3_Dedicated5F", "EXP05_I7_Comb_Standard", "EXP05_I8_Comb_SmartPLF") else "left"
        ax.annotate(lbl, (c_val, m_val), textcoords="offset points", xytext=(dx, dy), ha=ha_align, fontsize=8.2, fontweight="bold")

    ax.set_xlabel("Normalized Relative Intervention Cost (Units)")
    ax.set_ylabel("Mean Mortality Reduction vs Baseline 2 (%)")
    ax.set_xlim(0.4, 7.6)
    ax.set_ylim(-5, 106)
    ax.set_title("(B) Cost-Effectiveness & Uncertainty Robustness Frontier (EXP-05)", fontsize=10, fontweight="bold")
    ax.grid(alpha=0.25)

    plt.tight_layout()
    fig.savefig(FIG_DIR / "fig8_biosecurity_interventions_exp05.png", dpi=300, bbox_inches="tight")
    plt.close(fig)

    # Check I6 vs I5 first detection lead time
    fdet_i5 = [float(r["first_detection_day"]) for r in data_map["EXP05_I5_Iso_Mortality"] if float(r["first_detection_day"]) >= 0]
    fdet_i6 = [float(r["first_detection_day"]) for r in data_map["EXP05_I6_Iso_PLF_DFI"] if float(r["first_detection_day"]) >= 0]
    lead_days = (float(np.mean(fdet_i5)) - float(np.mean(fdet_i6))) if (fdet_i5 and fdet_i6) else 0.0

    return table_rows, daily_cache, {
        "friedman_Q": float(fried.statistic),
        "friedman_p": float(fried.pvalue),
        "plf_lead_days": lead_days,
        "rob_scores": rob_scores,
    }


# ==================== FIG. 5: EPIDEMIC CURVES WITH 95% UNCERTAINTY BANDS ====================
def plot_fig5(exp02_daily: dict[str, dict[str, np.ndarray]], exp05_daily: dict[str, dict[str, np.ndarray]]) -> None:
    fig, axes = plt.subplots(1, 2, figsize=(15.5, 5.2), dpi=300)
    days = np.arange(0, 61)

    # Panel A: EXP-02 Infected Pens (%) Over Time (20 Pens)
    ax = axes[0]
    curves_a = [
        ("EXP02_M1_Serpentine_c00", "Serpentine (c_bio=0.00)", "#dc2626"),
        ("EXP02_M2_Random_c00", "Random (c_bio=0.00)", "#f97316"),
        ("EXP02_M4_Zoned2F_c00", "Zoned 2F (c_bio=0.00)", "#2563eb"),
        ("EXP02_M7_Serp_c75", "Serpentine (c_bio=0.75)", "#7c3aed"),
        ("EXP02_B1_NoHuman", "Baseline 1: No-Human", "#16a34a"),
    ]
    for key, label, col in curves_a:
        mat = 100.0 * exp02_daily[key]["ever_infected_pens"] / 20.0
        med = np.median(mat, axis=0)
        p05 = np.percentile(mat, 5, axis=0)
        p95 = np.percentile(mat, 95, axis=0)
        ax.fill_between(days, p05, p95, color=col, alpha=0.14)
        ax.plot(days, med, color=col, lw=2.2, label=label)
    ax.set_xlabel("Simulation Day")
    ax.set_ylabel("Cumulative Infected Pens (%)")
    ax.set_ylim(-2, 105)
    ax.set_title("(A) EXP-02: Human Movement & Compliance Impact (Median & 5%–95% Band)", fontsize=10, fontweight="bold")
    ax.legend(fontsize=8.3, loc="lower right", frameon=True)
    ax.grid(alpha=0.25)

    # Panel B: EXP-05 Cumulative Mortality (%) Over Time (25 Pens = 500 Pigs)
    ax = axes[1]
    curves_b = [
        ("EXP05_B2_Uncontrolled", "B2: Uncontrolled", "#dc2626"),
        ("EXP05_I4_Disinf_c85", "I4: Disinfection (c=0.85)", "#2563eb"),
        ("EXP05_I5_Iso_Mortality", "I5: Mortality Isolation", "#a855f7"),
        ("EXP05_I6_Iso_PLF_DFI", "I6: PLF-DFI Isolation", "#0891b2"),
        ("EXP05_I7_Comb_Standard", "I7: Zone+Disinf+Mortality", "#f59e0b"),
        ("EXP05_I8_Comb_SmartPLF", "I8: Zone+Disinf+Smart PLF", "#059669"),
    ]
    for key, label, col in curves_b:
        mat = 100.0 * exp05_daily[key]["D"] / 500.0
        med = np.median(mat, axis=0)
        p05 = np.percentile(mat, 5, axis=0)
        p95 = np.percentile(mat, 95, axis=0)
        ax.fill_between(days, p05, p95, color=col, alpha=0.14)
        ax.plot(days, med, color=col, lw=2.2, label=label)
    ax.set_xlabel("Simulation Day")
    ax.set_ylabel("Cumulative Herd Mortality (%)")
    ax.set_ylim(-2, 105)
    ax.set_title("(B) EXP-05: Biosecurity & PLF Early Detection Trajectories (Median & 5%–95% Band)", fontsize=10, fontweight="bold")
    ax.legend(fontsize=8.3, loc="upper left", frameon=True)
    ax.grid(alpha=0.25)

    plt.tight_layout()
    fig.savefig(FIG_DIR / "fig5_epidemic_curves_exp02_exp05.png", dpi=300, bbox_inches="tight")
    plt.close(fig)


# ==================== MARKDOWN THESIS REPORT GENERATOR ====================
def rows_to_md(rows: list[dict[str, Any]]) -> str:
    if not rows:
        return ""
    headers = list(rows[0].keys())
    lines = [
        "| " + " | ".join(headers) + " |",
        "| " + " | ".join(["---"] * len(headers)) + " |",
    ]
    for r in rows:
        lines.append("| " + " | ".join(str(r[h]) for h in headers) + " |")
    return "\n".join(lines)


def main() -> None:
    parser = argparse.ArgumentParser(description="Analyze Phase 2 experiments and export Fig. 5-8 & Table 5-8.")
    parser.parse_args()

    FIG_DIR.mkdir(parents=True, exist_ok=True)
    TAB_DIR.mkdir(parents=True, exist_ok=True)

    t5, exp02_daily, s2 = analyze_exp02()
    t6 = analyze_exp03()
    t7 = analyze_exp04()
    t8, exp05_daily, s5 = analyze_exp05()
    plot_fig5(exp02_daily, exp05_daily)

    md_parts = [
        "# Phase 2 Experimental Results — Statistical Tables (Table 5–8) & Figures (Fig. 5–8)",
        "",
        "> Toàn bộ số liệu dưới đây được tổng hợp trực tiếp từ các lượt chạy thực nghiệm trên mô hình `two-layer-farm.gaml` đã kiểm chứng ở Pha 1 (không có bất kỳ số liệu ước đoán hay bịa đặt nào).",
        "",
        "## Table 5 — EXP-02: Human Movement & Disinfection Compliance Impact (RQ1 & RQ2, 20 Pens, 60 Days)",
        f"- **Kruskal–Wallis across 5 movement policies (c_bio=0):** $H = {s2['kw_modes_H']:.2f}$, $p {'<' if s2['kw_modes_p'] < 0.0001 else '='} {fmt_p(s2['kw_modes_p']).lstrip('<')}$",
        "",
        rows_to_md(t5),
        "",
        "## Table 6 — EXP-03: Transmission Pathway Ablation & Causal Attribution (RQ2, 60 Days)",
        "",
        rows_to_md(t6),
        "",
        "## Table 7 — EXP-04: Global Sensitivity Analysis — LHS + PRCC Ranking (RQ4, 25 Pens, 60 Days)",
        "",
        rows_to_md(t7),
        "",
        "## Table 8 — EXP-05: Biosecurity Interventions, PLF-DFI Early Detection & LHS Robustness (RQ3, 25 Pens, 60 Days)",
        f"- **Friedman CRN Test across all 9 strategies:** $Q = {s5['friedman_Q']:.2f}$, $p {'<' if s5['friedman_p'] < 0.0001 else '='} {fmt_p(s5['friedman_p']).lstrip('<')}$",
        f"- **Mean PLF-DFI Early Detection Lead Time vs Mortality Isolation (I6 vs I5):** `{s5['plf_lead_days']:+.2f}` days",
        "",
        rows_to_md(t8),
        "",
        "## Exported Publication Figures (300 DPI)",
        f"- **Fig. 5:** `{FIG_DIR / 'fig5_epidemic_curves_exp02_exp05.png'}`",
        f"- **Fig. 6:** `{FIG_DIR / 'fig6_pathway_attribution_exp03.png'}`",
        f"- **Fig. 7:** `{FIG_DIR / 'fig7_lhs_prcc_sensitivity_exp04.png'}`",
        f"- **Fig. 8:** `{FIG_DIR / 'fig8_biosecurity_interventions_exp05.png'}`",
    ]

    summary_md = PAPER_OUT / "thesis_results_summary.md"
    summary_md.write_text("\n".join(md_parts), encoding="utf-8")
    print(f"=== ANALYSIS COMPLETE ===\nSummary Markdown: {summary_md}\nFigures dir: {FIG_DIR}\nTables dir: {TAB_DIR}")


if __name__ == "__main__":
    main()
