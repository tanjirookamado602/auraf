"""Reference-based quality scoring for AURAF M3/M4 (standard library only).

Every answer, cloud or on-device, is scored the same way against the fixed
prompt suite (benchmark_harness/assets/prompts/m3_prompt_suite.json):

* exact_match  - 1 if the normalised answer equals the reference or an alias,
                 or is a short answer that contains it; else 0.
* numeric      - 1 if the final number is within tolerance of the reference.
* token_f1     - SQuAD-style token F1, best over reference and aliases.
* rubric_rouge - 0.5 * ROUGE-L F1 vs. the reference
                 + 0.5 * share of rubric points covered.

Failed runs (status != "ok") score 0. Scores are in [0, 1].

    python3 quality_scorer.py --suite SUITE.json RAW.jsonl [RAW2.csv ...]
"""
from __future__ import annotations

import argparse
import csv
import json
import math
import re
import string
import sys
from pathlib import Path

DEFAULT_SUITE = (Path(__file__).resolve().parents[2]
                 / "benchmark_harness/assets/prompts/m3_prompt_suite.json")

_ARTICLES = re.compile(r"\b(a|an|the)\b")
_PUNCT = set(string.punctuation) | {"“", "”", "‘", "’", "…", "–", "—"}
_NUMBER = re.compile(r"[-−]?\d[\d,]*(?:\.\d+)?(?:[eE][-+]?\d+)?|[-−]?\.\d+")
_ANSWER_TAG = re.compile(r"(?:final answer|answer)\s*[:=]\s*", re.IGNORECASE)


# --------------------------------------------------------------------------
# Normalisation
# --------------------------------------------------------------------------
def normalize(text: str) -> str:
    """Lower-case, drop punctuation and articles, collapse whitespace."""
    text = text.lower().replace("_", " ")
    text = "".join(" " if ch in _PUNCT else ch for ch in text)
    text = _ARTICLES.sub(" ", text)
    return " ".join(text.split())


def tokens(text: str) -> list[str]:
    return normalize(text).split()


def extract_answer(response: str) -> str:
    """The part of a response that carries the answer: the text after the
    last "Answer:" tag if there is one, without markdown emphasis."""
    text = response.strip()
    tags = list(_ANSWER_TAG.finditer(text))
    if tags:
        text = text[tags[-1].end():]
    return text.replace("**", "").replace("`", "").strip()


# --------------------------------------------------------------------------
# Metrics
# --------------------------------------------------------------------------
def exact_match(response: str, references: list[str]) -> float:
    answer = tokens(extract_answer(response))
    if not answer:
        return 0.0
    for ref in references:
        ref_toks = tokens(ref)
        if not ref_toks:
            continue
        if answer == ref_toks:
            return 1.0
        # A short sentence that contains the answer ("The capital is Canberra").
        if len(answer) <= len(ref_toks) + 8 and _contains(answer, ref_toks):
            return 1.0
    return 0.0


def _contains(haystack: list[str], needle: list[str]) -> bool:
    n = len(needle)
    return any(haystack[i:i + n] == needle for i in range(len(haystack) - n + 1))


def parse_number(text: str) -> float | None:
    """Last number in the text (commas and a leading $ allowed)."""
    found = _NUMBER.findall(extract_answer(text).replace("−", "-"))
    for raw in reversed(found):
        try:
            return float(raw.replace(",", "").replace("−", "-"))
        except ValueError:
            continue
    return None


def numeric(response: str, reference: str, rel_tol: float = 1e-3,
            abs_tol: float = 1e-9) -> float:
    value = parse_number(response)
    target = float(reference)
    if value is None or not math.isfinite(value):
        return 0.0
    return 1.0 if abs(value - target) <= max(abs_tol, rel_tol * abs(target)) else 0.0


def token_f1(response: str, references: list[str]) -> float:
    pred = tokens(extract_answer(response))
    best = 0.0
    for ref in references:
        gold = tokens(ref)
        if not pred or not gold:
            best = max(best, float(pred == gold))
            continue
        common: dict[str, int] = {}
        for t in gold:
            common[t] = common.get(t, 0) + 1
        overlap = 0
        for t in pred:
            if common.get(t, 0) > 0:
                overlap += 1
                common[t] -= 1
        if overlap == 0:
            continue
        precision, recall = overlap / len(pred), overlap / len(gold)
        best = max(best, 2 * precision * recall / (precision + recall))
    return best


def rouge_l_f1(response: str, reference: str) -> float:
    a, b = tokens(response), tokens(reference)
    if not a or not b:
        return 0.0
    prev = [0] * (len(b) + 1)
    for x in a:
        cur = [0] * (len(b) + 1)
        for j, y in enumerate(b, 1):
            cur[j] = prev[j - 1] + 1 if x == y else max(prev[j], cur[j - 1])
        prev = cur
    lcs = prev[-1]
    if lcs == 0:
        return 0.0
    precision, recall = lcs / len(a), lcs / len(b)
    return 2 * precision * recall / (precision + recall)


def rubric_coverage(response: str, rubric: list[list[str]]) -> float:
    if not rubric:
        return 0.0
    text = response.lower()
    covered = sum(1 for point in rubric if any(stem.lower() in text for stem in point))
    return covered / len(rubric)


def rubric_rouge(response: str, reference: str, rubric: list[list[str]]) -> float:
    rouge = rouge_l_f1(response, reference)
    if not rubric:
        return rouge
    return 0.5 * rouge + 0.5 * rubric_coverage(response, rubric)


# --------------------------------------------------------------------------
# Suite-level scoring
# --------------------------------------------------------------------------
def load_suite(path: Path | str = DEFAULT_SUITE) -> dict:
    with open(path, encoding="utf-8") as f:
        suite = json.load(f)
    suite["by_id"] = {p["id"]: p for p in suite["prompts"]}
    return suite


def score_response(prompt: dict, response: str) -> float:
    refs = [prompt["reference_answer"], *prompt.get("aliases", [])]
    kind = prompt["eval_type"]
    if kind == "exact_match":
        return exact_match(response, refs)
    if kind == "numeric":
        return numeric(response, prompt["reference_answer"],
                       rel_tol=prompt.get("rel_tol", 1e-3),
                       abs_tol=prompt.get("abs_tol", 1e-9))
    if kind == "token_f1":
        return token_f1(response, refs)
    if kind == "rubric_rouge":
        return rubric_rouge(response, prompt["reference_answer"], prompt.get("rubric", []))
    raise ValueError(f"unknown eval_type {kind!r} for prompt {prompt['id']}")


def score_run(run: dict, suite: dict) -> float | None:
    """Quality of one raw run; None if its prompt is not in the suite."""
    prompt = suite["by_id"].get(run.get("prompt_id"))
    if prompt is None:
        return None
    if run.get("status", "ok") != "ok":
        return 0.0
    return round(score_response(prompt, run.get("response_text") or ""), 6)


# --------------------------------------------------------------------------
# Raw-run I/O (shared schema, see README.md)
# --------------------------------------------------------------------------
NUMERIC_FIELDS = {
    "repetition": int, "timestamp": int, "prompt_tokens": int, "completion_tokens": int,
    "ttft_ms": float, "total_latency_ms": float, "tokens_per_sec": float,
    "energy_mah": float, "peak_memory_mb": float, "peak_temp_celsius": float,
    "cost_usd": float,
}


def load_raw_runs(path: Path | str) -> list[dict]:
    """Rows of a .jsonl or .csv raw-run file, with numbers parsed and empty
    cells as None."""
    path = Path(path)
    rows: list[dict] = []
    if path.suffix == ".jsonl":
        with open(path, encoding="utf-8") as f:
            for n, line in enumerate(f, 1):
                if line.strip():
                    try:
                        rows.append(json.loads(line))
                    except json.JSONDecodeError as e:
                        raise ValueError(f"{path}:{n}: {e}") from e
    elif path.suffix == ".csv":
        with open(path, newline="", encoding="utf-8") as f:
            rows = list(csv.DictReader(f))
    else:
        raise ValueError(f"unsupported raw-run file {path} (use .jsonl or .csv)")
    for row in rows:
        for key, kind in NUMERIC_FIELDS.items():
            value = row.get(key)
            if value is None or (isinstance(value, str) and value.strip() == ""):
                row[key] = None
            else:
                row[key] = kind(float(value)) if kind is int else float(value)
        row.setdefault("quantization", "none")
        row["quantization"] = row.get("quantization") or "none"
        row.setdefault("status", "ok")
        if not row.get("candidate_id"):
            q = row["quantization"]
            base = f"{row['runtime_or_provider']}/{row['model_id']}"
            row["candidate_id"] = base if q == "none" else f"{base}/{q}"
    return rows


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("raw", nargs="+", help="raw-run .jsonl/.csv files")
    ap.add_argument("--suite", default=str(DEFAULT_SUITE))
    args = ap.parse_args(argv)
    suite = load_suite(args.suite)
    writer = csv.writer(sys.stdout)
    writer.writerow(["candidate_id", "device_model", "prompt_id", "repetition",
                     "status", "quality_score"])
    for path in args.raw:
        for run in load_raw_runs(path):
            writer.writerow([run["candidate_id"], run.get("device_model"), run["prompt_id"],
                             run.get("repetition"), run["status"], score_run(run, suite)])
    return 0


if __name__ == "__main__":
    sys.exit(main())
