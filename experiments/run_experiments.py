"""
Unified Reproducible Experiment Runner for Multi-Pen ASF Research (EXP-02, EXP-03, EXP-04, EXP-05).

Executes statistically rigorous Monte Carlo (Common Random Numbers - CRN) and Latin Hypercube
Sampling (LHS) campaigns using isolated GAMA Headless JVMs via `gama_runner.py`.

Profiles:
  - `--profile thesis` (default): Fast local graduation-thesis campaign (~1,300 runs, ~10-15 min on 6 cores)
      * EXP-02: 9 human movement & compliance scenarios x 30 CRN replicates (20 pens, 60 days) = 270 runs
      * EXP-03: 5 pathway ablations x 2 scales (10 & 25 pens) x 30 CRN replicates (60 days)  = 300 runs
      * EXP-04: 100 stratified LHS vectors (11 params) x 3 replicates (25 pens, 60 days)     = 300 runs
      * EXP-05: 9 biosecurity/PLF strategies x 30 CRN + Top 4 x 40 LHS robustness (25 pens)  = 430 runs
  - `--profile paper`: Full Q1 international journal campaign (~4,500+ runs; ideal for OpenStack/AWS)
      * EXP-02: 9 scenarios x 50 CRN = 450 runs
      * EXP-03: 5 ablations x 3 scales (10, 25, 50 pens) x 50 CRN = 750 runs
      * EXP-04: 250 LHS x 10 replicates = 2,500 runs
      * EXP-05: 9 strategies x 50 CRN + Top 4 x 100 LHS robustness = 850 runs

Time-step justification:
  - EXP-01 Test 5 formally proved statistical invariance across dt in {1, 15, 60} min (KW p = 0.9227).
  - Running headless batches at `sim_step_minutes = epi_step_minutes = 60` yields 100% equivalent
    epidemiological distributions at ~4x higher throughput than 15-min steps.
"""

from __future__ import annotations

import argparse
import csv
import json
import time
from pathlib import Path
from typing import Any

import numpy as np
from scipy.stats import qmc, triang

from gama_runner import REPO_ROOT, run_gama_batch

RESULTS_ROOT = REPO_ROOT / "experiments" / "results"


# ==================== BASELINE PARAMETER TEMPLATE ====================
def make_base_params(
    scenario: str,
    seed: int,
    csv_dir: Path,
    *,
    num_pens: int = 20,
    pens_per_row: int = 5,
    sim_days: int = 60,
    step_min: int = 60,
) -> dict[str, Any]:
    return {
        "headless_mode": True,
        "enable_csv_export": True,
        "scenario_name": scenario,
        "output_dir": str(csv_dir.resolve()).replace("\\", "/"),
        "run_seed": seed,
        "NUM_PENS": num_pens,
        "PENS_PER_ROW": pens_per_row,
        "PIGS_PER_PEN": 20,
        "initial_infected_pen": 1,
        "initial_infected_pen_str": "",
        "initial_infected_pigs": 1,
        "SIM_DAYS": sim_days,
        "sim_step_minutes": step_min,
        "epi_step_minutes": step_min,
        "enable_pig_movement_sim": False,
        # ASF Genotype II (Georgia 2007/1) peer-reviewed baseline
        "beta_within": 1.05,
        "beta_between": 0.46,
        "beta_env": 0.12,
        "mean_latent_days": 4.0,
        "mean_infectious_days": 5.0,
        "latent_shape_k": 16,
        "infectious_shape_k": 16,
        "exponential_waiting_times": False,
        "case_fatality_rate": 0.95,
        "immunity_days": 365.0,
        "carcass_removal_hours": 12.0,
        "carcass_infectivity_weight": 0.25,
        "env_shed_rate": 0.30,
        "env_decay_rate": 0.15,
        # 4 transmission pathway switches
        "enable_direct_pathway": True,
        "enable_wall_pathway": True,
        "enable_human_pathway": True,
        "enable_env_pathway": True,
        # Mechanistic Farmer & Biosecurity defaults
        "NUM_FARMERS": 2,
        "farmer_movement_policy": "serpentine",
        "visits_per_day": 2.0,
        "visit_duration_min": 6,
        "p_pickup": 0.40,
        "p_drop": 0.30,
        "fomite_decay_per_visit": 0.25,
        "fomite_decay_per_day": 0.50,
        "biosecurity_compliance": 0.0,
        "disinfection_efficacy": 0.90,
        # Early detection & isolation
        "detection_mode": "none",
        "plf_dfi_drop_threshold": 0.15,
        "mortality_detect_threshold": 2,
        "detection_response_delay_days": 0,
        "isolate_blocks_wall": True,
    }


def final_step_for(sim_days: int, step_min: int) -> int:
    return int(sim_days * 1440 // step_min) + 1


# ==================== EXP-02: HUMAN MOVEMENT & COMPLIANCE (RQ1, RQ2) ====================
def build_exp02_sims(reps: int, step_min: int = 60) -> tuple[list[dict[str, Any]], Path]:
    exp_dir = RESULTS_ROOT / "EXP02"
    csv_dir = exp_dir / "csv"
    csv_dir.mkdir(parents=True, exist_ok=True)

    scenarios: list[tuple[str, dict[str, Any]]] = [
        ("EXP02_B1_NoHuman", dict(NUM_FARMERS=0, farmer_movement_policy="none", enable_human_pathway=False)),
        ("EXP02_M1_Serpentine_c00", dict(NUM_FARMERS=2, farmer_movement_policy="serpentine", biosecurity_compliance=0.00)),
        ("EXP02_M2_Random_c00", dict(NUM_FARMERS=2, farmer_movement_policy="random", biosecurity_compliance=0.00)),
        ("EXP02_M3_BioOrdered_c00", dict(NUM_FARMERS=2, farmer_movement_policy="biosecurity_ordered", biosecurity_compliance=0.00)),
        ("EXP02_M4_Zoned2F_c00", dict(NUM_FARMERS=2, farmer_movement_policy="zoned", biosecurity_compliance=0.00)),
        ("EXP02_M5_Serp_c25", dict(NUM_FARMERS=2, farmer_movement_policy="serpentine", biosecurity_compliance=0.25)),
        ("EXP02_M6_Serp_c50", dict(NUM_FARMERS=2, farmer_movement_policy="serpentine", biosecurity_compliance=0.50)),
        ("EXP02_M7_Serp_c75", dict(NUM_FARMERS=2, farmer_movement_policy="serpentine", biosecurity_compliance=0.75)),
        ("EXP02_M8_Serp_c95", dict(NUM_FARMERS=2, farmer_movement_policy="serpentine", biosecurity_compliance=0.95)),
    ]

    sims: list[dict[str, Any]] = []
    sim_id = 1
    f_step = final_step_for(60, step_min)
    for scen_name, overrides in scenarios:
        for s in range(1, reps + 1):
            p = make_base_params(scen_name, s, csv_dir, num_pens=20, pens_per_row=5, sim_days=60, step_min=step_min)
            p.update(overrides)
            sims.append({"id": sim_id, "seed": 1000 + s, "final_step": f_step, "params": p})
            sim_id += 1

    meta = {"exp": "EXP02", "reps": reps, "step_min": step_min, "scenarios": [x[0] for x in scenarios]}
    (exp_dir / "manifest.json").write_text(json.dumps(meta, indent=2), encoding="utf-8")
    return sims, exp_dir


# ==================== EXP-03: PATHWAY ABLATION & ATTRIBUTION (RQ2) ====================
def build_exp03_sims(reps: int, scales: list[int], step_min: int = 60) -> tuple[list[dict[str, Any]], Path]:
    exp_dir = RESULTS_ROOT / "EXP03"
    csv_dir = exp_dir / "csv"
    csv_dir.mkdir(parents=True, exist_ok=True)

    ablations: list[tuple[str, dict[str, Any]]] = [
        ("P1_DirectOnly", dict(enable_direct_pathway=True, enable_wall_pathway=False, enable_human_pathway=False, enable_env_pathway=False, farmer_movement_policy="none", NUM_FARMERS=0)),
        ("P2_Direct_Wall", dict(enable_direct_pathway=True, enable_wall_pathway=True, enable_human_pathway=False, enable_env_pathway=False, farmer_movement_policy="none", NUM_FARMERS=0)),
        ("P3_Direct_Human", dict(enable_direct_pathway=True, enable_wall_pathway=False, enable_human_pathway=True, enable_env_pathway=False, farmer_movement_policy="serpentine", biosecurity_compliance=0.30)),
        ("P4_Direct_Wall_Human", dict(enable_direct_pathway=True, enable_wall_pathway=True, enable_human_pathway=True, enable_env_pathway=False, farmer_movement_policy="serpentine", biosecurity_compliance=0.30)),
        ("P5_Full_4Pathways", dict(enable_direct_pathway=True, enable_wall_pathway=True, enable_human_pathway=True, enable_env_pathway=True, farmer_movement_policy="serpentine", biosecurity_compliance=0.30)),
    ]

    sims: list[dict[str, Any]] = []
    scenario_list: list[str] = []
    sim_id = 1
    f_step = final_step_for(60, step_min)

    for n_pens in scales:
        n_farmers_scale = 1 if n_pens <= 10 else (2 if n_pens <= 25 else 4)
        for ab_name, overrides in ablations:
            scen_name = f"EXP03_N{n_pens}_{ab_name}"
            scenario_list.append(scen_name)
            for s in range(1, reps + 1):
                p = make_base_params(scen_name, s, csv_dir, num_pens=n_pens, pens_per_row=5, sim_days=60, step_min=step_min)
                p["NUM_FARMERS"] = n_farmers_scale
                p.update(overrides)
                sims.append({"id": sim_id, "seed": 2000 + s, "final_step": f_step, "params": p})
                sim_id += 1

    meta = {"exp": "EXP03", "reps": reps, "scales": scales, "step_min": step_min, "scenarios": scenario_list}
    (exp_dir / "manifest.json").write_text(json.dumps(meta, indent=2), encoding="utf-8")
    return sims, exp_dir


# ==================== LHS SAMPLER (11 UNCERTAIN PARAMETERS, TABLE 3) ====================
LHS_PARAM_SPECS: list[tuple[str, str, tuple[float, ...]]] = [
    ("beta_within", "triangular", (0.60, 1.05, 1.85)),
    ("beta_between", "triangular", (0.15, 0.46, 0.80)),
    ("mean_latent_days", "uniform", (3.0, 6.0)),
    ("mean_infectious_days", "uniform", (3.5, 7.0)),
    ("case_fatality_rate", "uniform", (0.85, 1.00)),
    ("p_pickup", "uniform", (0.10, 0.80)),
    ("p_drop", "uniform", (0.05, 0.70)),
    ("fomite_decay_per_visit", "uniform", (0.05, 0.60)),
    ("visits_per_day", "uniform", (1.0, 4.0)),
    ("biosecurity_compliance", "uniform", (0.00, 1.00)),
    ("env_decay_rate", "uniform", (0.05, 0.35)),
]


def generate_lhs_samples(k_samples: int, rng_seed: int = 2026) -> list[dict[str, float]]:
    sampler = qmc.LatinHypercube(d=len(LHS_PARAM_SPECS), seed=rng_seed)
    unit = sampler.random(n=k_samples)  # shape (k_samples, 11) in [0, 1)
    samples: list[dict[str, float]] = []
    for i in range(k_samples):
        row: dict[str, float] = {}
        for j, (name, dist_type, bounds) in enumerate(LHS_PARAM_SPECS):
            u = float(unit[i, j])
            if dist_type == "uniform":
                lo, hi = bounds
                val = lo + u * (hi - lo)
            elif dist_type == "triangular":
                lo, mode, hi = bounds
                c = (mode - lo) / (hi - lo)
                val = float(triang.ppf(u, c=c, loc=lo, scale=hi - lo))
            else:
                raise ValueError(f"Unsupported distribution: {dist_type}")
            row[name] = round(val, 4)
        samples.append(row)
    return samples


# ==================== EXP-04: GLOBAL SENSITIVITY ANALYSIS (LHS + PRCC, RQ4) ====================
def build_exp04_sims(k_samples: int, reps_per_sample: int, step_min: int = 60) -> tuple[list[dict[str, Any]], Path]:
    exp_dir = RESULTS_ROOT / "EXP04"
    csv_dir = exp_dir / "csv"
    csv_dir.mkdir(parents=True, exist_ok=True)

    lhs_rows = generate_lhs_samples(k_samples, rng_seed=202604)
    lhs_csv = exp_dir / "lhs_design_matrix.csv"
    fieldnames = ["lhs_id"] + [spec[0] for spec in LHS_PARAM_SPECS]
    with lhs_csv.open("w", newline="", encoding="utf-8") as fh:
        writer = csv.DictWriter(fh, fieldnames=fieldnames)
        writer.writeheader()
        for idx, row in enumerate(lhs_rows, 1):
            writer.writerow({"lhs_id": idx, **row})

    sims: list[dict[str, Any]] = []
    sim_id = 1
    f_step = final_step_for(60, step_min)
    for lhs_idx, param_vec in enumerate(lhs_rows, 1):
        scen_name = f"EXP04_LHS{lhs_idx:03d}"
        for r in range(1, reps_per_sample + 1):
            p = make_base_params(scen_name, r, csv_dir, num_pens=25, pens_per_row=5, sim_days=60, step_min=step_min)
            p["NUM_FARMERS"] = 2
            p["farmer_movement_policy"] = "serpentine"
            p["detection_mode"] = "none"
            p.update(param_vec)
            sims.append({"id": sim_id, "seed": 40000 + lhs_idx * 100 + r, "final_step": f_step, "params": p})
            sim_id += 1

    meta = {
        "exp": "EXP04",
        "k_samples": k_samples,
        "reps_per_sample": reps_per_sample,
        "step_min": step_min,
        "params": [spec[0] for spec in LHS_PARAM_SPECS],
    }
    (exp_dir / "manifest.json").write_text(json.dumps(meta, indent=2), encoding="utf-8")
    return sims, exp_dir


# ==================== EXP-05: BIOSECURITY INTERVENTIONS & ROBUSTNESS (RQ3) ====================
EXP05_STRATEGIES: list[tuple[str, float, dict[str, Any]]] = [
    # (name, relative_cost_units, parameter_overrides)
    ("EXP05_B2_Uncontrolled", 0.0, dict(NUM_FARMERS=2, farmer_movement_policy="serpentine", visits_per_day=2.0, biosecurity_compliance=0.00, detection_mode="none")),
    ("EXP05_I1_MoveRestrict", 1.0, dict(NUM_FARMERS=2, farmer_movement_policy="serpentine", visits_per_day=1.0, biosecurity_compliance=0.00, detection_mode="none")),
    ("EXP05_I2_PenZoning2F", 2.0, dict(NUM_FARMERS=2, farmer_movement_policy="zoned", visits_per_day=2.0, biosecurity_compliance=0.00, detection_mode="none")),
    ("EXP05_I3_Dedicated5F", 4.0, dict(NUM_FARMERS=5, farmer_movement_policy="zoned", visits_per_day=2.0, biosecurity_compliance=0.00, detection_mode="none")),
    ("EXP05_I4_Disinf_c85", 2.5, dict(NUM_FARMERS=2, farmer_movement_policy="serpentine", visits_per_day=2.0, biosecurity_compliance=0.85, disinfection_efficacy=0.90, detection_mode="none")),
    ("EXP05_I5_Iso_Mortality", 2.0, dict(NUM_FARMERS=2, farmer_movement_policy="serpentine", visits_per_day=2.0, biosecurity_compliance=0.00, detection_mode="mortality", mortality_detect_threshold=2, detection_response_delay_days=1)),
    ("EXP05_I6_Iso_PLF_DFI", 3.0, dict(NUM_FARMERS=2, farmer_movement_policy="serpentine", visits_per_day=2.0, biosecurity_compliance=0.00, detection_mode="plf_dfi", plf_dfi_drop_threshold=0.15, mortality_detect_threshold=2, detection_response_delay_days=0)),
    ("EXP05_I7_Comb_Standard", 5.5, dict(NUM_FARMERS=2, farmer_movement_policy="zoned", visits_per_day=2.0, biosecurity_compliance=0.85, disinfection_efficacy=0.90, detection_mode="mortality", mortality_detect_threshold=2, detection_response_delay_days=1)),
    ("EXP05_I8_Comb_SmartPLF", 6.5, dict(NUM_FARMERS=2, farmer_movement_policy="zoned", visits_per_day=2.0, biosecurity_compliance=0.85, disinfection_efficacy=0.90, detection_mode="plf_dfi", plf_dfi_drop_threshold=0.15, mortality_detect_threshold=2, detection_response_delay_days=0)),
]

ROBUSTNESS_STRATEGIES = [
    "EXP05_B2_Uncontrolled",
    "EXP05_I2_PenZoning2F",
    "EXP05_I4_Disinf_c85",
    "EXP05_I7_Comb_Standard",
    "EXP05_I8_Comb_SmartPLF",
]


def build_exp05_sims(reps: int, robust_k: int, step_min: int = 60) -> tuple[list[dict[str, Any]], Path]:
    exp_dir = RESULTS_ROOT / "EXP05"
    csv_dir = exp_dir / "csv"
    csv_dir.mkdir(parents=True, exist_ok=True)

    sims: list[dict[str, Any]] = []
    sim_id = 1
    f_step = final_step_for(60, step_min)

    # Part A: Baseline CRN comparison across all 9 strategies (25 pens, 5x5, 60 days)
    for scen_name, _cost, overrides in EXP05_STRATEGIES:
        for s in range(1, reps + 1):
            p = make_base_params(scen_name, s, csv_dir, num_pens=25, pens_per_row=5, sim_days=60, step_min=step_min)
            p.update(overrides)
            sims.append({"id": sim_id, "seed": 5000 + s, "final_step": f_step, "params": p})
            sim_id += 1

    # Part B: Uncertainty Robustness Evaluation across K LHS biological & human-vector parameter sets
    # Keep each strategy's policy/compliance/detection overrides intact while varying uncertain epi/fomite params!
    lhs_robust = generate_lhs_samples(robust_k, rng_seed=202605)
    strat_map = {name: ov for name, _c, ov in EXP05_STRATEGIES}
    uncertain_keys = [
        "beta_within", "beta_between", "mean_latent_days", "mean_infectious_days",
        "case_fatality_rate", "p_pickup", "p_drop", "fomite_decay_per_visit", "env_decay_rate",
    ]
    for k_idx, lvec in enumerate(lhs_robust, 1):
        unc_subset = {k: lvec[k] for k in uncertain_keys}
        for s_name in ROBUSTNESS_STRATEGIES:
            rob_scen = f"{s_name}_ROB"
            p = make_base_params(rob_scen, k_idx, csv_dir, num_pens=25, pens_per_row=5, sim_days=60, step_min=step_min)
            p.update(unc_subset)
            p.update(strat_map[s_name])
            sims.append({"id": sim_id, "seed": 60000 + k_idx, "final_step": f_step, "params": p})
            sim_id += 1

    meta = {
        "exp": "EXP05",
        "reps": reps,
        "robust_k": robust_k,
        "step_min": step_min,
        "strategies": [{"name": n, "cost": c} for n, c, _ in EXP05_STRATEGIES],
        "robustness_strategies": ROBUSTNESS_STRATEGIES,
    }
    (exp_dir / "manifest.json").write_text(json.dumps(meta, indent=2), encoding="utf-8")
    return sims, exp_dir


def main() -> None:
    parser = argparse.ArgumentParser(description="Run Phase 2 ASF scientific experiments (EXP-02..05).")
    parser.add_argument(
        "--exp",
        nargs="+",
        default=["ALL"],
        choices=["ALL", "EXP02", "EXP03", "EXP04", "EXP05"],
        help="Experiment(s) to run (default: ALL)",
    )
    parser.add_argument(
        "--profile",
        default="thesis",
        choices=["thesis", "paper"],
        help="thesis (~1,300 runs, local PC) or paper (~4,550 runs, Cloud cluster)",
    )
    parser.add_argument("--hpc", type=int, default=6, help="Number of parallel isolated GAMA JVMs (default: 6)")
    parser.add_argument("--step-min", type=int, default=60, help="Headless tick step in minutes (default: 60; verified in EXP-01 T5)")
    parser.add_argument("--force", action="store_true", help="Re-run even if _summary.csv already exists")
    args = parser.parse_args()

    selected = ["EXP02", "EXP03", "EXP04", "EXP05"] if "ALL" in args.exp else args.exp

    if args.profile == "thesis":
        r_crn, scales, k_lhs, r_lhs, k_rob = 30, [10, 25], 100, 3, 40
    else:
        r_crn, scales, k_lhs, r_lhs, k_rob = 50, [10, 25, 50], 250, 10, 100

    t_all = time.perf_counter()
    for exp_id in selected:
        print(f"\n==================== {exp_id} (profile={args.profile}, hpc={args.hpc}, dt={args.step_min}m) ====================")
        if exp_id == "EXP02":
            sims, exp_dir = build_exp02_sims(reps=r_crn, step_min=args.step_min)
        elif exp_id == "EXP03":
            sims, exp_dir = build_exp03_sims(reps=r_crn, scales=scales, step_min=args.step_min)
        elif exp_id == "EXP04":
            sims, exp_dir = build_exp04_sims(k_samples=k_lhs, reps_per_sample=r_lhs, step_min=args.step_min)
        elif exp_id == "EXP05":
            sims, exp_dir = build_exp05_sims(reps=r_crn, robust_k=k_rob, step_min=args.step_min)
        else:
            continue

        res = run_gama_batch(
            sims,
            exp_dir / "_work",
            hpc_threads=args.hpc,
            xmx_mb=2048,
            skip_existing=not args.force,
            timeout_per_shard_sec=3600,
            verbose=True,
        )
        if res["returncode"] != 0:
            raise RuntimeError(f"{exp_id} failed with returncode={res['returncode']}")

    print(f"\n=== ALL SELECTED EXPERIMENTS COMPLETED in {(time.perf_counter() - t_all):.1f}s ===")


if __name__ == "__main__":
    main()
