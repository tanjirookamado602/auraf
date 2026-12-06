"""AURAF M4 acceptance gates from results/m4_token_guard/api_ab_comparison.csv.

Pairs every `with_token_guard` row with the `without_token_guard` baseline of
the same conversation, provider and model, then checks the gates in
docs/AURAF_MILESTONES_2_3_4.md section 5.3:

* token estimation error   mean |est - api| / api <= 5 %   (all rows)
* budget compliance        estimated_prompt_tokens <= budget_tokens, 100 %
* token & cost savings     >= 40 % on long histories (baseline >= 2,000 tokens)
* quality retention        mean quality drop <= 0.05

Coverage (>= 80 %) and `dart analyze` are checked by the test suite, not here.

    python3 analysis/m3_m4_reports/check_m4_gates.py [--csv FILE] [--report FILE] [--strict]
"""
from __future__ import annotations

import argparse
import csv
import statistics
import sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_CSV = ROOT / "results/m4_token_guard/api_ab_comparison.csv"
DEFAULT_REPORT = ROOT / "analysis/m3_m4_reports/m4_gate_report.md"

HEADER = [
    "conversation_id", "turn_count", "provider_id", "model_id", "strategy", "budget_tokens",
    "mode", "estimated_prompt_tokens", "api_reported_prompt_tokens", "estimation_error_pct",
    "completion_tokens", "input_cost_usd", "quality_score", "latency_ms",
]
WITH, WITHOUT = "with_token_guard", "without_token_guard"
MAX_ESTIMATION_ERROR_PCT = 5.0
MIN_SAVINGS = 0.40
MAX_QUALITY_DROP = 0.05
LONG_HISTORY_TOKENS = 2000


def _num(value: str) -> float | None:
    value = (value or "").strip()
    return float(value) if value else None


def load(path: Path) -> list[dict]:
    with open(path, newline="", encoding="utf-8") as f:
        reader = csv.DictReader(f)
        if reader.fieldnames != HEADER:
            raise ValueError(f"{path}: header does not match the 14-column M4 schema:\n"
                             f"  expected {','.join(HEADER)}\n  found    {','.join(reader.fieldnames or [])}")
        rows = list(reader)
    for r in rows:
        for k in HEADER[5:6] + HEADER[7:]:
            r[k] = _num(r[k])
        if r["mode"] not in (WITH, WITHOUT):
            raise ValueError(f"{path}: unknown mode {r['mode']!r}")
    return rows


def evaluate(rows: list[dict]) -> dict:
    # Estimation error: recomputed from the token columns, every row.
    errors = [abs(r["estimated_prompt_tokens"] - r["api_reported_prompt_tokens"])
              / r["api_reported_prompt_tokens"] * 100
              for r in rows
              if r["estimated_prompt_tokens"] is not None and r["api_reported_prompt_tokens"]]
    errors_by_provider: dict[str, list[float]] = defaultdict(list)
    for r in rows:
        if r["estimated_prompt_tokens"] is not None and r["api_reported_prompt_tokens"]:
            errors_by_provider[r["provider_id"]].append(
                abs(r["estimated_prompt_tokens"] - r["api_reported_prompt_tokens"])
                / r["api_reported_prompt_tokens"] * 100)

    guarded = [r for r in rows if r["mode"] == WITH]
    over_budget = [r for r in guarded
                   if r["budget_tokens"] is not None and r["estimated_prompt_tokens"] is not None
                   and r["estimated_prompt_tokens"] > r["budget_tokens"]]

    base: dict[tuple, list[dict]] = defaultdict(list)
    for r in rows:
        if r["mode"] == WITHOUT:
            base[(r["conversation_id"], r["provider_id"], r["model_id"])].append(r)

    def mean_of(rs, key):
        values = [r[key] for r in rs if r[key] is not None]
        return statistics.fmean(values) if values else None

    cells: dict[tuple, dict] = defaultdict(lambda: defaultdict(list))
    unpaired = 0
    for r in guarded:
        b = base.get((r["conversation_id"], r["provider_id"], r["model_id"]))
        if not b:
            unpaired += 1
            continue
        full_tokens = mean_of(b, "api_reported_prompt_tokens")
        full_cost = mean_of(b, "input_cost_usd")
        full_quality = mean_of(b, "quality_score")
        cell = cells[(r["provider_id"], r["strategy"], int(r["budget_tokens"] or 0))]
        if full_tokens and full_tokens >= LONG_HISTORY_TOKENS and r["api_reported_prompt_tokens"]:
            cell["token_saving"].append(1 - r["api_reported_prompt_tokens"] / full_tokens)
            if full_cost and r["input_cost_usd"] is not None:
                cell["cost_saving"].append(1 - r["input_cost_usd"] / full_cost)
        if full_quality is not None and r["quality_score"] is not None:
            cell["quality_full"].append(full_quality)
            cell["quality_guarded"].append(r["quality_score"])

    summary = []
    for (provider, strategy, budget), c in sorted(cells.items()):
        qf = statistics.fmean(c["quality_full"]) if c["quality_full"] else None
        qg = statistics.fmean(c["quality_guarded"]) if c["quality_guarded"] else None
        summary.append({
            "provider": provider, "strategy": strategy, "budget": budget,
            "n": len(c["quality_guarded"]) or len(c["token_saving"]),
            "token_saving": statistics.fmean(c["token_saving"]) if c["token_saving"] else None,
            "cost_saving": statistics.fmean(c["cost_saving"]) if c["cost_saving"] else None,
            "quality_full": qf, "quality_guarded": qg,
            "quality_drop": None if qf is None or qg is None else qf - qg,
        })

    all_token = [s for c in cells.values() for s in c["token_saving"]]
    all_cost = [s for c in cells.values() for s in c["cost_saving"]]
    q_full = [q for c in cells.values() for q in c["quality_full"]]
    q_guard = [q for c in cells.values() for q in c["quality_guarded"]]
    gates = {
        "estimation_error": _gate(statistics.fmean(errors) if errors else None,
                                  lambda v: v <= MAX_ESTIMATION_ERROR_PCT,
                                  f"mean |error| <= {MAX_ESTIMATION_ERROR_PCT}%"),
        "budget_compliance": _gate(
            (1 - len(over_budget) / len(guarded)) * 100 if guarded else None,
            lambda v: v == 100.0, "100% of guarded prompts within budget"),
        "token_savings": _gate(statistics.fmean(all_token) * 100 if all_token else None,
                               lambda v: v >= MIN_SAVINGS * 100,
                               f">= {MIN_SAVINGS:.0%} fewer prompt tokens (long histories)"),
        "cost_savings": _gate(statistics.fmean(all_cost) * 100 if all_cost else None,
                              lambda v: v >= MIN_SAVINGS * 100,
                              f">= {MIN_SAVINGS:.0%} lower input cost (long histories)"),
        "quality_retention": _gate(
            statistics.fmean(q_full) - statistics.fmean(q_guard) if q_full else None,
            lambda v: v <= MAX_QUALITY_DROP, f"mean quality drop <= {MAX_QUALITY_DROP}"),
    }
    return {
        "rows": len(rows), "guarded": len(guarded), "unpaired": unpaired,
        "errors": errors, "errors_by_provider": dict(errors_by_provider),
        "over_budget": over_budget, "cells": summary, "gates": gates,
    }


def _gate(value, ok, rule):
    return {"value": value, "rule": rule,
            "status": "NO DATA" if value is None else ("PASS" if ok(value) else "FAIL")}


def _f(v, d=2, suffix=""):
    return "n/a" if v is None else f"{v:.{d}f}{suffix}"


def report(result: dict, source: Path) -> str:
    g = result["gates"]
    lines = [
        "# M4 token_guard acceptance gates", "",
        f"Source: `{source}`: {result['rows']} rows, {result['guarded']} guarded"
        + (f", {result['unpaired']} without a baseline (ignored)" if result["unpaired"] else ""),
        "",
        "| Gate | Rule | Measured | Result |", "|:--|:--|--:|:--|",
        f"| Token estimation error | {g['estimation_error']['rule']} | "
        f"{_f(g['estimation_error']['value'], 2, '%')} | {g['estimation_error']['status']} |",
        f"| Budget compliance | {g['budget_compliance']['rule']} | "
        f"{_f(g['budget_compliance']['value'], 1, '%')} | {g['budget_compliance']['status']} |",
        f"| Token savings | {g['token_savings']['rule']} | "
        f"{_f(g['token_savings']['value'], 1, '%')} | {g['token_savings']['status']} |",
        f"| Cost savings | {g['cost_savings']['rule']} | "
        f"{_f(g['cost_savings']['value'], 1, '%')} | {g['cost_savings']['status']} |",
        f"| Quality retention | {g['quality_retention']['rule']} | "
        f"{_f(g['quality_retention']['value'], 3)} | {g['quality_retention']['status']} |",
        "| Unit-test coverage | >= 80% lines, 0 analyzer issues | see `flutter test --coverage` | - |",
        "", "## Estimation error by provider", "",
        "| provider | n | mean abs % | max abs % |", "|:--|--:|--:|--:|",
    ]
    for provider, errs in sorted(result["errors_by_provider"].items()):
        lines.append(f"| {provider} | {len(errs)} | {statistics.fmean(errs):.2f} | {max(errs):.2f} |")
    lines += ["", "## Savings and quality by provider, strategy and budget", "",
              "| provider | strategy | budget | n | token saving | cost saving | "
              "quality full | quality guarded | drop |",
              "|:--|:--|--:|--:|--:|--:|--:|--:|--:|"]
    for c in result["cells"]:
        lines.append(
            f"| {c['provider']} | {c['strategy']} | {c['budget']} | {c['n']} | "
            f"{_f(c['token_saving'] and c['token_saving'] * 100, 1, '%')} | "
            f"{_f(c['cost_saving'] and c['cost_saving'] * 100, 1, '%')} | "
            f"{_f(c['quality_full'], 3)} | {_f(c['quality_guarded'], 3)} | "
            f"{_f(c['quality_drop'], 3)} |")
    if result["over_budget"]:
        lines += ["", "## Over-budget prompts", ""]
        for r in result["over_budget"][:20]:
            lines.append(f"- {r['conversation_id']} {r['provider_id']} {r['strategy']}: "
                         f"{r['estimated_prompt_tokens']:.0f} > {r['budget_tokens']:.0f}")
    return "\n".join(lines) + "\n"


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--csv", type=Path, default=DEFAULT_CSV)
    ap.add_argument("--report", type=Path, default=DEFAULT_REPORT)
    ap.add_argument("--strict", action="store_true", help="exit 1 if any gate fails")
    args = ap.parse_args(argv)
    if not args.csv.exists():
        print(f"error: {args.csv} not found (Assad's A/B run writes it)", file=sys.stderr)
        return 1
    result = evaluate(load(args.csv))
    text = report(result, args.csv)
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(text, encoding="utf-8")
    for name, g in result["gates"].items():
        print(f"{g['status']:8s} {name:18s} {g['rule']}  (measured: {g['value']})")
    print(f"\nwrote {args.report}")
    failed = any(g["status"] == "FAIL" for g in result["gates"].values())
    return 1 if args.strict and failed else 0


if __name__ == "__main__":
    sys.exit(main())
