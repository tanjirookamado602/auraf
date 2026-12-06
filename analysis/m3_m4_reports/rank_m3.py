"""AURAF M3 ranking: raw runs -> results/m3_model_comparison/ranked_comparison.csv.

1. Loads every raw-run file (cloud from benchmark_harness/lib/runners/cloud_apis,
   on-device from benchmark_harness/lib/runners/local_runtimes).
2. Scores each answer with quality_scorer.py (same scorer for both).
3. Aggregates per candidate (runtime/provider, model, quantization, device).
4. Disqualifies candidates per the M3 protocol (docs/AURAF_MILESTONES_2_3_4.md 4.1).
5. Min-max normalises within each pool (on-device per phone, cloud) and
   applies the weights of section 4.2.
6. Writes the strict 18-column CSV, the per-run scores, the locked winners
   (JSON) and a Markdown leaderboard.

    python3 analysis/m3_m4_reports/rank_m3.py            # default paths
    python3 analysis/m3_m4_reports/rank_m3.py --raw a.jsonl --raw b.csv
"""
from __future__ import annotations

import argparse
import csv
import datetime as dt
import json
import statistics
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from quality_scorer import DEFAULT_SUITE, load_raw_runs, load_suite, score_run  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
RESULTS = ROOT / "results/m3_model_comparison"
REPORTS = ROOT / "analysis/m3_m4_reports"

HEADER = [
    "rank", "candidate_id", "placement", "runtime_or_provider", "model_id", "quantization",
    "device_model", "prompts_evaluated", "mean_ttft_ms", "mean_tokens_per_sec",
    "peak_memory_mb", "mean_energy_mah", "peak_temp_celsius", "mean_cost_usd",
    "mean_quality_score", "weighted_score", "disqualified", "notes",
]

EPSILON = 1e-9
TIE_TOLERANCE = 0.005
THERMAL_CRITICAL_C = 42.0
MAX_FAILURE_RATE = 0.20
DISQUALIFYING_STATUSES = {"oom", "load_failed", "thermal_violation", "timeout"}

# metric -> (weight, True if higher is better). Section 4.2.
WEIGHTS = {
    "device": {
        "mean_quality_score": (0.35, True),
        "mean_tokens_per_sec": (0.20, True),
        "mean_ttft_ms": (0.15, False),
        "peak_memory_mb": (0.15, False),
        "mean_energy_mah": (0.15, False),
    },
    "cloud": {
        "mean_quality_score": (0.35, True),
        "mean_cost_usd": (0.25, False),
        "mean_ttft_ms": (0.20, False),
        "mean_tokens_per_sec": (0.15, True),
        "mean_energy_mah": (0.05, False),
    },
}
SHORT = {
    "mean_quality_score": "quality", "mean_tokens_per_sec": "tokens/s",
    "mean_ttft_ms": "TTFT", "peak_memory_mb": "memory", "mean_energy_mah": "energy",
    "mean_cost_usd": "cost",
}


def _mean(values):
    values = [v for v in values if v is not None]
    return statistics.fmean(values) if values else None


def _max(values):
    values = [v for v in values if v is not None]
    return max(values) if values else None


def aggregate(runs: list[dict], suite: dict) -> list[dict]:
    groups: dict[tuple, list[dict]] = {}
    for run in runs:
        key = (run["placement"], run["runtime_or_provider"], run["model_id"],
               run["quantization"], run.get("device_model") or "unknown")
        groups.setdefault(key, []).append(run)

    suite_ids = set(suite["by_id"])
    candidates = []
    for (placement, runtime, model, quant, device), rows in sorted(groups.items()):
        unknown = sorted({r["prompt_id"] for r in rows} - suite_ids)
        rows = [r for r in rows if r["prompt_id"] in suite_ids]
        ok = [r for r in rows if r["status"] == "ok"]
        notes: list[str] = []
        reasons: list[str] = []
        if unknown:
            notes.append(f"ignored {len(unknown)} prompt(s) not in suite")

        statuses: dict[str, int] = {}
        for r in rows:
            statuses[r["status"]] = statuses.get(r["status"], 0) + 1
        for status in sorted(DISQUALIFYING_STATUSES & statuses.keys()):
            reasons.append(f"{status} x{statuses[status]}")
        peak_temp = _max(r.get("peak_temp_celsius") for r in rows)
        if peak_temp is not None and peak_temp > THERMAL_CRITICAL_C and \
                "thermal_violation" not in statuses:
            reasons.append(f"peak {peak_temp:.1f} C > {THERMAL_CRITICAL_C} C")
        failures = len(rows) - len(ok)
        if rows and failures / len(rows) > MAX_FAILURE_RATE:
            reasons.append(f"{failures}/{len(rows)} runs failed")
        elif failures:
            notes.append(f"{failures} failed run(s) scored 0")
        attempted = {r["prompt_id"] for r in rows}
        if attempted != suite_ids:
            reasons.append(f"incomplete: {len(attempted)}/{len(suite_ids)} prompts")

        qualities = [score_run(r, suite) for r in rows]
        candidates.append({
            "candidate_id": rows[0]["candidate_id"] if rows else f"{runtime}/{model}",
            "placement": placement,
            "runtime_or_provider": runtime,
            "model_id": model,
            "quantization": quant,
            "device_model": device,
            "prompts_evaluated": len({r["prompt_id"] for r in ok}),
            "runs": len(rows),
            "mean_ttft_ms": _mean(r.get("ttft_ms") for r in ok),
            "mean_tokens_per_sec": _mean(r.get("tokens_per_sec") for r in ok),
            "peak_memory_mb": _max(r.get("peak_memory_mb") for r in rows),
            "mean_energy_mah": _mean(r.get("energy_mah") for r in ok),
            "peak_temp_celsius": peak_temp,
            "mean_cost_usd": (_mean(r.get("cost_usd") for r in ok)
                              if placement == "cloud" else 0.0),
            # Failed runs count as 0: unreliable candidates must not look good.
            "mean_quality_score": _mean(qualities) if qualities else 0.0,
            "disqualified": 1 if reasons else 0,
            "notes": (["disqualified: " + ", ".join(reasons)] if reasons else []) + notes,
        })
    return candidates


def pool_key(c: dict) -> tuple:
    return ("device", c["device_model"]) if c["placement"] == "device" else ("cloud", "")


def score_pool(pool: list[dict]) -> None:
    """Weighted min-max score; sorts the pool in place and assigns ranks."""
    placement = pool[0]["placement"]
    weights = WEIGHTS["device" if placement == "device" else "cloud"]
    qualified = [c for c in pool if not c["disqualified"]]

    # A metric nobody in the pool measured (e.g. energy for laptop cloud
    # runs) is dropped and its weight shared out over the others.
    usable = {m: w for m, w in weights.items()
              if qualified and all(c[m] is not None for c in qualified)}
    dropped = sorted(set(weights) - set(usable))
    total = sum(w for w, _ in usable.values()) or 1.0

    for c in pool:
        c["weighted_score"] = 0.0
        if dropped and not c["disqualified"]:
            c["notes"].append("not measured: " + ", ".join(SHORT[m] for m in dropped)
                              + " (weight redistributed)")
    for metric, (weight, higher_better) in usable.items():
        values = [c[metric] for c in qualified]
        lo, hi = min(values), max(values)
        for c in qualified:
            if hi == lo:
                norm = 1.0  # no spread: the metric does not separate anyone
            elif higher_better:
                norm = (c[metric] - lo) / (hi - lo + EPSILON)
            else:
                norm = (hi - c[metric]) / (hi - lo + EPSILON)
            c["weighted_score"] += weight / total * norm

    secondary = "mean_energy_mah" if placement == "device" else "mean_cost_usd"
    pool.sort(key=lambda c: -c["weighted_score"])

    def better(a: dict, b: dict) -> bool:
        """Tie-break for scores within TIE_TOLERANCE: quality, then energy/cost."""
        if a["mean_quality_score"] != b["mean_quality_score"]:
            return a["mean_quality_score"] > b["mean_quality_score"]
        x, y = a.get(secondary), b.get(secondary)
        return x is not None and (y is None or x < y)

    changed = True
    while changed:  # bubble pass: only neighbours within the tolerance swap
        changed = False
        for i in range(len(pool) - 1):
            a, b = pool[i], pool[i + 1]
            if a["disqualified"] or b["disqualified"]:
                continue
            if abs(a["weighted_score"] - b["weighted_score"]) <= TIE_TOLERANCE and better(b, a):
                pool[i], pool[i + 1] = b, a
                changed = True
    for i, c in enumerate(pool, 1):
        c["rank"] = i
    if qualified:
        pool[0]["notes"].insert(0, "WINNER" if placement == "device" else "WINNER (cloud #1)")
        if placement == "cloud" and len(qualified) > 1 and not pool[1]["disqualified"]:
            pool[1]["notes"].insert(0, "RUNNER-UP (cloud #2)")


def rank(candidates: list[dict]) -> list[dict]:
    pools: dict[tuple, list[dict]] = {}
    for c in candidates:
        pools.setdefault(pool_key(c), []).append(c)
    ordered = []
    for key in sorted(pools, key=lambda k: (k[0] != "device", k[1])):
        score_pool(pools[key])
        ordered.extend(pools[key])
    return ordered


def _fmt(value, digits: int) -> str:
    if value is None:
        return ""
    if isinstance(value, float):
        return f"{value:.{digits}f}"
    return str(value)


def write_csv(path: Path, ranked: list[dict]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(HEADER)
        for c in ranked:
            w.writerow([
                c["rank"], c["candidate_id"], c["placement"], c["runtime_or_provider"],
                c["model_id"], c["quantization"], c["device_model"], c["prompts_evaluated"],
                _fmt(c["mean_ttft_ms"], 2), _fmt(c["mean_tokens_per_sec"], 3),
                _fmt(c["peak_memory_mb"], 2), _fmt(c["mean_energy_mah"], 4),
                _fmt(c["peak_temp_celsius"], 2), _fmt(c["mean_cost_usd"], 8),
                _fmt(c["mean_quality_score"], 4), _fmt(c["weighted_score"], 4),
                c["disqualified"], "; ".join(c["notes"]),
            ])


def write_scored_runs(path: Path, runs: list[dict], suite: dict) -> None:
    with open(path, "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["candidate_id", "device_model", "prompt_id", "eval_type", "repetition",
                    "status", "quality_score", "response_text"])
        for r in runs:
            prompt = suite["by_id"].get(r["prompt_id"])
            w.writerow([r["candidate_id"], r.get("device_model"), r["prompt_id"],
                        prompt["eval_type"] if prompt else "", r.get("repetition"),
                        r["status"], score_run(r, suite), r.get("response_text", "")])


def winners(ranked: list[dict], suite: dict) -> dict:
    def entry(c: dict) -> dict:
        return {k: c[k] for k in ("candidate_id", "runtime_or_provider", "model_id",
                                  "quantization", "device_model", "weighted_score",
                                  "mean_quality_score", "mean_ttft_ms",
                                  "mean_tokens_per_sec", "mean_energy_mah",
                                  "mean_cost_usd")}
    on_device = {c["device_model"]: entry(c) for c in ranked
                 if c["placement"] == "device" and c["rank"] == 1 and not c["disqualified"]}
    cloud = [entry(c) for c in ranked
             if c["placement"] == "cloud" and c["rank"] <= 2 and not c["disqualified"]]
    return {
        "generated_at": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"),
        "suite_id": suite.get("suite_id"),
        "prompts": len(suite["by_id"]),
        "on_device_per_phone": on_device,
        "cloud_top2": cloud,
        "note": "Locked for M5-M8 once both team members approve this file.",
    }


def write_markdown(path: Path, ranked: list[dict], win: dict, sources: list[Path]) -> None:
    lines = [
        "# M3 leaderboard",
        "",
        f"Generated {win['generated_at']} from {', '.join(p.name for p in sources)} "
        f"(suite `{win['suite_id']}`, {win['prompts']} prompts). "
        "Weights: docs/AURAF_MILESTONES_2_3_4.md section 4.2.",
        "",
    ]
    for placement, title in (("device", "On-device pool (per phone)"), ("cloud", "Cloud pool")):
        rows = [c for c in ranked if c["placement"] == placement]
        if not rows:
            lines += [f"## {title}", "", "_No runs yet._", ""]
            continue
        lines += [f"## {title}", "",
                  "| # | candidate | device | quality | TTFT ms | tok/s | energy mAh | "
                  "cost $/req | score | notes |",
                  "|--:|:--|:--|--:|--:|--:|--:|--:|--:|:--|"]
        for c in rows:
            lines.append(
                f"| {c['rank']} | `{c['candidate_id']}` | {c['device_model']} | "
                f"{_fmt(c['mean_quality_score'], 3)} | {_fmt(c['mean_ttft_ms'], 0)} | "
                f"{_fmt(c['mean_tokens_per_sec'], 1)} | {_fmt(c['mean_energy_mah'], 3) or 'n/a'} | "
                f"{_fmt(c['mean_cost_usd'], 6)} | {_fmt(c['weighted_score'], 3)} | "
                f"{'; '.join(c['notes'])} |")
        lines.append("")
    path.write_text("\n".join(lines), encoding="utf-8")


def default_raw_files() -> list[Path]:
    return sorted(p for p in RESULTS.glob("*raw_runs*")
                  if p.suffix in (".jsonl", ".csv"))


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--raw", action="append", type=Path,
                    help="raw-run file (repeatable); default: results/m3_model_comparison/*raw_runs*")
    ap.add_argument("--suite", type=Path, default=DEFAULT_SUITE)
    ap.add_argument("--out", type=Path, default=RESULTS / "ranked_comparison.csv")
    ap.add_argument("--scored-runs", type=Path, default=RESULTS / "scored_runs.csv")
    ap.add_argument("--winners", type=Path, default=REPORTS / "m3_locked_winners.json")
    ap.add_argument("--report", type=Path, default=REPORTS / "m3_leaderboard.md")
    args = ap.parse_args(argv)

    sources = args.raw or default_raw_files()
    if not sources:
        print(f"error: no raw-run files in {RESULTS} (run the cloud suite and/or the "
              "local runtimes first)", file=sys.stderr)
        return 1
    suite = load_suite(args.suite)
    runs: list[dict] = []
    for path in sources:
        loaded = load_raw_runs(path)
        print(f"loaded {len(loaded):4d} runs from {path}")
        runs.extend(loaded)
    if not runs:
        print("error: the raw-run files are empty", file=sys.stderr)
        return 1

    ranked = rank(aggregate(runs, suite))
    write_csv(args.out, ranked)
    write_scored_runs(args.scored_runs, runs, suite)
    win = winners(ranked, suite)
    args.winners.parent.mkdir(parents=True, exist_ok=True)
    args.winners.write_text(json.dumps(win, indent=2) + "\n", encoding="utf-8")
    write_markdown(args.report, ranked, win, sources)

    print(f"\n{'rank':>4}  {'candidate':<42} {'device':<16} {'quality':>7} {'score':>6}  notes")
    for c in ranked:
        print(f"{c['rank']:>4}  {c['candidate_id']:<42.42} {c['device_model']:<16.16} "
              f"{c['mean_quality_score']:7.3f} {c['weighted_score']:6.3f}  "
              f"{'; '.join(c['notes'])}")
    print(f"\nwrote {args.out}\n      {args.scored_runs}\n      {args.winners}\n      {args.report}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
