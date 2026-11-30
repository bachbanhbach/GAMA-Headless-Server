"""
Local GAMA Headless Batch Runner for Multi-Pen ASF Scientific Experiments (EXP-01 .. EXP-05).

Executes GAMA's native XML <Experiment_plan> across independent JVM workers (each running
`-hpc 1` in its own isolated OSGi workspace) to eliminate Eclipse/GAMA multi-thread race
deadlocks, with automatic resume (skips already-completed `_summary.csv` runs) and timeout safety.
"""

from __future__ import annotations

import shutil
import subprocess
import time
import xml.etree.ElementTree as ET
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path
from typing import Any

DEFAULT_GAMA_ROOT = Path(r"D:\GAMA Desktop\Gama")
REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_MODEL_PATH = REPO_ROOT / "src" / "models" / "two-layer-farm.gaml"
DEFAULT_EXPERIMENT = "TwoLayerFarmHeadless"


def _gaml_type_and_str(val: Any) -> tuple[str, str]:
    if isinstance(val, bool):
        return "BOOLEAN", "true" if val else "false"
    if isinstance(val, int):
        return "INT", str(val)
    if isinstance(val, float):
        return "FLOAT", f"{val:.10g}"
    return "STRING", str(val)


def _read_gama_ini_args(gama_root: Path) -> list[str]:
    ini_path = gama_root / "GAMA.ini"
    args: list[str] = []
    skipping = True
    for raw_line in ini_path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line:
            continue
        if skipping:
            if line == "-server":
                skipping = False
                args.append(line)
        elif not (
            line.startswith("-Xmx")
            or line.startswith("-Xms")
            or line.startswith("-Duse_global_preference_store=")
        ):
            args.append(line)
    args.append("-Duse_global_preference_store=false")
    return args


def build_experiment_plan_xml(
    simulations: list[dict[str, Any]],
    xml_path: Path,
    model_path: Path = DEFAULT_MODEL_PATH,
    experiment_name: str = DEFAULT_EXPERIMENT,
) -> Path:
    root = ET.Element("Experiment_plan")
    src_str = str(model_path.resolve())

    for sim in simulations:
        sim_el = ET.SubElement(
            root,
            "Simulation",
            {
                "experiment": experiment_name,
                "finalStep": str(int(sim["final_step"])),
                "id": str(sim["id"]),
                "seed": f"{float(sim['seed']):.1f}",
                "sourcePath": src_str,
            },
        )
        params_el = ET.SubElement(sim_el, "Parameters")
        for k, v in sim["params"].items():
            gtype, gval = _gaml_type_and_str(v)
            ET.SubElement(
                params_el,
                "Parameter",
                {"name": k, "type": gtype, "value": gval, "var": k},
            )
        ET.SubElement(sim_el, "Outputs")

    xml_path.parent.mkdir(parents=True, exist_ok=True)
    tree = ET.ElementTree(root)
    tree.write(xml_path, encoding="utf-8", xml_declaration=True)
    return xml_path


def _expected_summary_path(sim: dict[str, Any]) -> Path | None:
    params = sim.get("params", {})
    out_dir = params.get("output_dir")
    scen = params.get("scenario_name")
    seed = params.get("run_seed")
    if out_dir and scen is not None and seed is not None:
        return Path(str(out_dir)) / f"{scen}_seed{seed}_summary.csv"
    return None


def _run_single_jvm_shard(
    worker_idx: int,
    shard_sims: list[dict[str, Any]],
    work_root: Path,
    *,
    xmx_mb: int,
    gama_root: Path,
    model_path: Path,
    experiment_name: str,
    timeout_sec: int,
) -> dict[str, Any]:
    w_dir = work_root / f"worker_{worker_idx}"
    w_dir.mkdir(parents=True, exist_ok=True)
    plan_xml = w_dir / "experiment_plan.xml"
    gama_out_dir = w_dir / "gama_out"
    gama_out_dir.mkdir(parents=True, exist_ok=True)

    conf_dir = w_dir / "_gama_conf"
    ws_dir = w_dir / "_gama_ws"
    if not conf_dir.exists():
        shutil.copytree(
            gama_root / "headless" / "configuration",
            conf_dir,
            ignore=shutil.ignore_patterns("org.eclipse.osgi"),
        )
    ws_dir.mkdir(parents=True, exist_ok=True)

    build_experiment_plan_xml(
        simulations=shard_sims,
        xml_path=plan_xml,
        model_path=model_path,
        experiment_name=experiment_name,
    )

    launchers = list((gama_root / "plugins").glob("org.eclipse.equinox.launcher_*.jar"))
    if not launchers:
        raise FileNotFoundError(f"GAMA launcher jar not found in {gama_root / 'plugins'}")
    launcher_jar = launchers[0]
    java_exe = gama_root / "jdk" / "bin" / "java.exe"
    ini_args = _read_gama_ini_args(gama_root)
    install_uri = "file:/" + str(gama_root.resolve()).replace("\\", "/") + "/"

    # Always -hpc 1 per JVM shard so Eclipse/GAMA never deadlocks across internal threads
    cmd = [
        str(java_exe),
        "-cp",
        str(launcher_jar),
        "-Xms256m",
        f"-Xmx{xmx_mb}m",
        *ini_args,
        "-Djava.awt.headless=true",
        f"-Dosgi.install.area={install_uri}",
        "org.eclipse.equinox.launcher.Main",
        "-configuration",
        str(conf_dir),
        "-application",
        "gama.headless.product",
        "-data",
        str(ws_dir),
        "-hpc",
        "1",
        str(plan_xml),
        str(gama_out_dir),
    ]

    t0 = time.perf_counter()
    proc = subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout_sec,
    )
    elapsed = time.perf_counter() - t0
    return {
        "worker": worker_idx,
        "returncode": proc.returncode,
        "elapsed_sec": elapsed,
        "num_runs": len(shard_sims),
        "stdout": proc.stdout,
        "stderr": proc.stderr,
    }


def run_gama_batch(
    simulations: list[dict[str, Any]],
    work_root: Path,
    *,
    hpc_threads: int = 4,
    xmx_mb: int = 2048,
    gama_root: Path = DEFAULT_GAMA_ROOT,
    model_path: Path = DEFAULT_MODEL_PATH,
    experiment_name: str = DEFAULT_EXPERIMENT,
    skip_existing: bool = True,
    timeout_per_shard_sec: int = 1800,
    verbose: bool = True,
) -> dict[str, Any]:
    """
    Execute simulations in parallel using `hpc_threads` isolated GAMA JVMs (`-hpc 1` each).
    Automatically skips simulations whose `_summary.csv` already exists when `skip_existing=True`.
    """
    work_root = work_root.resolve()
    work_root.mkdir(parents=True, exist_ok=True)

    pending: list[dict[str, Any]] = []
    skipped = 0
    for sim in simulations:
        if skip_existing:
            sp = _expected_summary_path(sim)
            if sp is not None and sp.exists() and sp.stat().st_size > 100:
                skipped += 1
                continue
        pending.append(sim)

    if not pending:
        if verbose:
            print(f"[GAMA Batch] All {len(simulations)} runs already exist (skipped={skipped}).")
        return {"returncode": 0, "elapsed_sec": 0.0, "num_runs": 0, "skipped": skipped}

    n_workers = max(1, min(int(hpc_threads), len(pending)))
    # Round-robin sharding balances heavy & light runs evenly across workers
    shards: list[list[dict[str, Any]]] = [[] for _ in range(n_workers)]
    for idx, sim in enumerate(pending):
        shards[idx % n_workers].append(sim)

    t0 = time.perf_counter()
    results = []
    max_rc = 0

    with ThreadPoolExecutor(max_workers=n_workers) as pool:
        futs = [
            pool.submit(
                _run_single_jvm_shard,
                w_idx,
                shard,
                work_root,
                xmx_mb=xmx_mb,
                gama_root=gama_root,
                model_path=model_path,
                experiment_name=experiment_name,
                timeout_sec=timeout_per_shard_sec,
            )
            for w_idx, shard in enumerate(shards)
            if shard
        ]
        for fut in as_completed(futs):
            r = fut.result()
            results.append(r)
            if r["returncode"] != 0:
                max_rc = r["returncode"]
            if verbose:
                print(
                    f"  [Worker {r['worker']}] {r['num_runs']} runs finished in {r['elapsed_sec']:.1f}s (rc={r['returncode']})"
                )

    elapsed = time.perf_counter() - t0
    if verbose:
        print(
            f"[GAMA Batch] Completed {len(pending)} runs (skipped={skipped}) across {n_workers} isolated JVMs in {elapsed:.1f}s."
        )

    return {
        "returncode": max_rc,
        "elapsed_sec": elapsed,
        "num_runs": len(pending),
        "skipped": skipped,
        "workers": results,
    }
