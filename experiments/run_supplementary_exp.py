"""
Supplementary Phase 2B Experiment Runner for Graduation Thesis Completeness:
  1. EXP-05 B4 (`EXP05_I4B_MoveRestrict_Disinf`): Combines movement restriction (-50% visits/day)
     with biosecurity disinfection (c_bio = 0.85), completing all strategies B0..B6 in the thesis
     specification (30 CRN replicates + 40 LHS robustness replicates = 70 runs).
  2. EXP-04B (Operational & Structural Risk Factors, 15 scenarios x 30 CRN = 450 runs):
     Directly tests the thesis advisor's specific sensitivity questions at 60 days:
       - Stocking density (PIGS_PER_PEN in {10, 20, 30}) vs visit frequency (visits_per_day in {1, 2, 3})
       - Visit duration inside pens (visit_duration_min in {2, 6, 15} min)
       - Workforce size (NUM_FARMERS in {1, 2, 4}) under Unzoned Serpentine (c_bio=0.50) vs Zoned (c_bio=0.00)
       - Farm scale (NUM_PENS in {10, 20, 25, 40}) on outbreak speed and spatial spread (c_bio=0.50)

Total: 520 isolated GAMA headless runs (~10-11 min on 6 cores).
"""

from __future__ import annotations

import argparse
import json
import time
from pathlib import Path
from typing import Any

from gama_runner import REPO_ROOT, run_gama_batch
from run_experiments import (
    RESULTS_ROOT,
    final_step_for,
    generate_lhs_samples,
    make_base_params,
)


def build_exp05_b4_sims(reps: int = 30, robust_k: int = 40, step_min: int = 60) -> tuple[list[dict[str, Any]], Path]:
    exp_dir = RESULTS_ROOT / "EXP05"
    csv_dir = exp_dir / "csv"
    csv_dir.mkdir(parents=True, exist_ok=True)
    f_step = final_step_for(60, step_min)

    b4_overrides = dict(
        farmer_movement_policy="serpentine",
        visits_per_day=1.0,
        biosecurity_compliance=0.85,
        disinfection_efficacy=0.90,
        detection_mode="none",
    )

    sims: list[dict[str, Any]] = []
    sim_id = 1
    # Part A: 30 CRN replicates matching EXP05 seed scheme (50000 + s)
    for s in range(1, reps + 1):
        p = make_base_params(
            "EXP05_I4B_MoveRestrict_Disinf",
            s,
            csv_dir,
            num_pens=25,
            pens_per_row=5,
            sim_days=60,
            step_min=step_min,
        )
        p.update(b4_overrides)
        sims.append({"id": sim_id, "seed": 50000 + s, "final_step": f_step, "params": p})
        sim_id += 1

    # Part B: 40 LHS Robustness replicates matching EXP05 seed scheme (60000 + k)
    lhs_robust = generate_lhs_samples(robust_k, rng_seed=202605)
    uncertain_keys = [
        "beta_within", "beta_between", "mean_latent_days", "mean_infectious_days",
        "case_fatality_rate", "p_pickup", "p_drop", "fomite_decay_per_visit", "env_decay_rate",
    ]
    for k_idx, lvec in enumerate(lhs_robust, 1):
        unc_subset = {k: lvec[k] for k in uncertain_keys}
        p = make_base_params(
            "EXP05_I4B_MoveRestrict_Disinf_ROB",
            k_idx,
            csv_dir,
            num_pens=25,
            pens_per_row=5,
            sim_days=60,
            step_min=step_min,
        )
        p.update(unc_subset)
        p.update(b4_overrides)
        sims.append({"id": sim_id, "seed": 60000 + k_idx, "final_step": f_step, "params": p})
        sim_id += 1

    return sims, exp_dir


def build_exp04b_sims(reps: int = 30, step_min: int = 60) -> tuple[list[dict[str, Any]], Path]:
    exp_dir = RESULTS_ROOT / "EXP04B"
    csv_dir = exp_dir / "csv"
    csv_dir.mkdir(parents=True, exist_ok=True)
    f_step = final_step_for(60, step_min)

    # All operational/structural perturbations anchored at realistic moderate compliance (c_bio=0.50)
    # to avoid ceiling saturation and cleanly measure factor sensitivity; plus Zoned 1F/2F/4F at c_bio=0.00.
    scenarios: list[tuple[str, dict[str, Any]]] = [
        # Reference point (20 pens, 20 pigs/pen, 2F, Serpentine, c_bio=0.50, 2 visits/day, 6 min/visit)
        ("EXP04B_Ref_P20_F2_V2_D6_N20", dict(NUM_PENS=20, PIGS_PER_PEN=20, NUM_FARMERS=2, farmer_movement_policy="serpentine", biosecurity_compliance=0.50, visits_per_day=2.0, visit_duration_min=6)),
        # 1. Stocking Density (PIGS_PER_PEN in {10, 20, 30})
        ("EXP04B_Density_10pigs", dict(NUM_PENS=20, PIGS_PER_PEN=10, NUM_FARMERS=2, farmer_movement_policy="serpentine", biosecurity_compliance=0.50, visits_per_day=2.0, visit_duration_min=6)),
        ("EXP04B_Density_30pigs", dict(NUM_PENS=20, PIGS_PER_PEN=30, NUM_FARMERS=2, farmer_movement_policy="serpentine", biosecurity_compliance=0.50, visits_per_day=2.0, visit_duration_min=6)),
        # 2. Visit Frequency (visits_per_day in {1.0, 2.0, 3.0})
        ("EXP04B_Freq_1visit", dict(NUM_PENS=20, PIGS_PER_PEN=20, NUM_FARMERS=2, farmer_movement_policy="serpentine", biosecurity_compliance=0.50, visits_per_day=1.0, visit_duration_min=6)),
        ("EXP04B_Freq_3visits", dict(NUM_PENS=20, PIGS_PER_PEN=20, NUM_FARMERS=2, farmer_movement_policy="serpentine", biosecurity_compliance=0.50, visits_per_day=3.0, visit_duration_min=6)),
        # 3. Visit Duration (visit_duration_min in {2, 6, 15} min)
        ("EXP04B_Dur_2min", dict(NUM_PENS=20, PIGS_PER_PEN=20, NUM_FARMERS=2, farmer_movement_policy="serpentine", biosecurity_compliance=0.50, visits_per_day=2.0, visit_duration_min=2)),
        ("EXP04B_Dur_15min", dict(NUM_PENS=20, PIGS_PER_PEN=20, NUM_FARMERS=2, farmer_movement_policy="serpentine", biosecurity_compliance=0.50, visits_per_day=2.0, visit_duration_min=15)),
        # 4. Number of Farmers under Unzoned Serpentine (c_bio=0.50): 1F vs 2F vs 4F
        ("EXP04B_Serp_1F", dict(NUM_PENS=20, PIGS_PER_PEN=20, NUM_FARMERS=1, farmer_movement_policy="serpentine", biosecurity_compliance=0.50, visits_per_day=2.0, visit_duration_min=6)),
        ("EXP04B_Serp_4F", dict(NUM_PENS=20, PIGS_PER_PEN=20, NUM_FARMERS=4, farmer_movement_policy="serpentine", biosecurity_compliance=0.50, visits_per_day=2.0, visit_duration_min=6)),
        # 5. Number of Farmers under Zoned Biosecurity (c_bio=0.00): 1F vs 2F vs 4F
        ("EXP04B_Zoned_1F", dict(NUM_PENS=20, PIGS_PER_PEN=20, NUM_FARMERS=1, farmer_movement_policy="zoned", biosecurity_compliance=0.00, visits_per_day=2.0, visit_duration_min=6)),
        ("EXP04B_Zoned_2F", dict(NUM_PENS=20, PIGS_PER_PEN=20, NUM_FARMERS=2, farmer_movement_policy="zoned", biosecurity_compliance=0.00, visits_per_day=2.0, visit_duration_min=6)),
        ("EXP04B_Zoned_4F", dict(NUM_PENS=20, PIGS_PER_PEN=20, NUM_FARMERS=4, farmer_movement_policy="zoned", biosecurity_compliance=0.00, visits_per_day=2.0, visit_duration_min=6)),
        # 6. Farm Scale (NUM_PENS in {10, 20, 25, 40}) at c_bio=0.50, Serpentine
        ("EXP04B_Scale_10pens", dict(NUM_PENS=10, PIGS_PER_PEN=20, NUM_FARMERS=2, farmer_movement_policy="serpentine", biosecurity_compliance=0.50, visits_per_day=2.0, visit_duration_min=6)),
        ("EXP04B_Scale_25pens", dict(NUM_PENS=25, PIGS_PER_PEN=20, NUM_FARMERS=2, farmer_movement_policy="serpentine", biosecurity_compliance=0.50, visits_per_day=2.0, visit_duration_min=6)),
        ("EXP04B_Scale_40pens", dict(NUM_PENS=40, PIGS_PER_PEN=20, NUM_FARMERS=2, farmer_movement_policy="serpentine", biosecurity_compliance=0.50, visits_per_day=2.0, visit_duration_min=6)),
    ]

    sims: list[dict[str, Any]] = []
    sim_id = 1
    for scen_name, overrides in scenarios:
        n_pens = int(overrides.get("NUM_PENS", 20))
        for s in range(1, reps + 1):
            p = make_base_params(
                scen_name,
                s,
                csv_dir,
                num_pens=n_pens,
                pens_per_row=5,
                sim_days=60,
                step_min=step_min,
            )
            p.update(overrides)
            sims.append({"id": sim_id, "seed": 70000 + s, "final_step": f_step, "params": p})
            sim_id += 1

    meta = {
        "exp": "EXP04B",
        "reps": reps,
        "step_min": step_min,
        "scenarios": [name for name, _ in scenarios],
    }
    (exp_dir / "manifest.json").write_text(json.dumps(meta, indent=2), encoding="utf-8")
    return sims, exp_dir


def main() -> None:
    parser = argparse.ArgumentParser(description="Run supplementary EXP-05 (B4) and EXP-04B thesis batches.")
    parser.add_argument("--hpc", type=int, default=6)
    parser.add_argument("--step-min", type=int, default=60)
    args = parser.parse_args()

    t0 = time.perf_counter()

    print("\n==================== EXP05_B4 (MoveRestrict + Disinf, 70 runs) ====================")
    sims_b4, dir_b4 = build_exp05_b4_sims(reps=30, robust_k=40, step_min=args.step_min)
    res_b4 = run_gama_batch(sims_b4, dir_b4 / "_work_b4", hpc_threads=args.hpc, xmx_mb=2048, skip_existing=True, verbose=True)
    if res_b4["returncode"] != 0:
        raise RuntimeError(f"EXP05_B4 failed: {res_b4}")

    print("\n==================== EXP04B (Operational & Structural Risk Factors, 450 runs) ====================")
    sims_4b, dir_4b = build_exp04b_sims(reps=30, step_min=args.step_min)
    res_4b = run_gama_batch(sims_4b, dir_4b / "_work", hpc_threads=args.hpc, xmx_mb=2048, skip_existing=True, verbose=True)
    if res_4b["returncode"] != 0:
        raise RuntimeError(f"EXP04B failed: {res_4b}")

    print(f"\n=== SUPPLEMENTARY EXPERIMENTS COMPLETED in {(time.perf_counter() - t0):.1f}s ===")


if __name__ == "__main__":
    main()
