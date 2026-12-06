"""Unit tests for the M3 scorer and ranking (python3 -m unittest, stdlib only)."""
from __future__ import annotations

import csv
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import quality_scorer as qs  # noqa: E402
import rank_m3  # noqa: E402

SUITE = qs.load_suite()


class ScorerTest(unittest.TestCase):
    def test_exact_match(self):
        refs = ["Canberra"]
        self.assertEqual(qs.exact_match("Canberra.", refs), 1.0)
        self.assertEqual(qs.exact_match("**Canberra**", refs), 1.0)
        self.assertEqual(qs.exact_match("The capital of Australia is Canberra.", refs), 1.0)
        self.assertEqual(qs.exact_match("Sydney", refs), 0.0)
        self.assertEqual(qs.exact_match("", refs), 0.0)
        long = "Many people think it is Sydney or Melbourne, but in fact the answer is Canberra"
        self.assertEqual(qs.exact_match(long, refs), 0.0)
        self.assertEqual(qs.exact_match("Hash table", ["hash map", "hash table"]), 1.0)
        self.assertEqual(qs.exact_match("Answer: Na", ["Na"]), 1.0)

    def test_numeric(self):
        self.assertEqual(qs.numeric("12.5", "12.5"), 1.0)
        self.assertEqual(qs.numeric("It lasts 12.5 hours.", "12.5"), 1.0)
        self.assertEqual(qs.numeric("$0.0006", "0.0006"), 1.0)
        self.assertEqual(qs.numeric("6e-4", "0.0006"), 1.0)
        self.assertEqual(qs.numeric("(129 - 1) / 4 = 32", "32"), 1.0)
        self.assertEqual(qs.numeric("Answer: 5,050", "5050"), 1.0)
        self.assertEqual(qs.numeric("0.0007", "0.0006"), 0.0)
        self.assertEqual(qs.numeric("no idea", "4"), 0.0)
        self.assertEqual(qs.numeric("−3", "-3"), 1.0)

    def test_token_f1(self):
        self.assertEqual(qs.token_f1("Mali-G57 MC2", ["Mali-G57 MC2"]), 1.0)
        # 'Mali-G57 MC2' -> mali g57 mc2; 'the Mali GPU' -> mali gpu: P=1/2, R=1/3.
        self.assertAlmostEqual(qs.token_f1("the Mali GPU", ["Mali-G57 MC2"]), 0.4)
        f1 = qs.token_f1("time to the first token", ["time to first token"])
        self.assertEqual(f1, 1.0)  # articles are ignored
        self.assertAlmostEqual(qs.token_f1("time to token", ["time to first token"]),
                               2 * 1 * 0.75 / 1.75)

    def test_rouge_and_rubric(self):
        self.assertEqual(qs.rouge_l_f1("a b c d", "a b c d"), 1.0)
        self.assertEqual(qs.rouge_l_f1("x y", "a b"), 0.0)
        rubric = [["heat", "thermal"], ["throttl"], ["cool"]]
        self.assertAlmostEqual(qs.rubric_coverage("Thermal throttling slows it", rubric), 2 / 3)
        self.assertEqual(qs.rubric_rouge("anything", "ref", []), qs.rouge_l_f1("anything", "ref"))

    def test_every_reference_scores_full_marks(self):
        """Suite integrity: each reference answer must satisfy its own prompt."""
        for prompt in SUITE["prompts"]:
            with self.subTest(prompt=prompt["id"]):
                self.assertAlmostEqual(qs.score_response(prompt, prompt["reference_answer"]), 1.0)

    def test_failed_and_unknown_runs(self):
        self.assertEqual(qs.score_run({"prompt_id": "em_01", "status": "timeout",
                                       "response_text": "Canberra"}, SUITE), 0.0)
        self.assertIsNone(qs.score_run({"prompt_id": "nope", "status": "ok"}, SUITE))

    def test_load_raw_runs_jsonl_and_csv(self):
        with tempfile.TemporaryDirectory() as d:
            j = Path(d, "x_raw_runs.jsonl")
            j.write_text(json.dumps({"placement": "cloud", "runtime_or_provider": "openai",
                                     "model_id": "m", "prompt_id": "em_01",
                                     "energy_mah": None, "ttft_ms": 10}) + "\n\n")
            row = qs.load_raw_runs(j)[0]
            self.assertEqual(row["candidate_id"], "openai/m")
            self.assertEqual(row["quantization"], "none")
            self.assertIsNone(row["energy_mah"])
            c = Path(d, "local_raw_runs.csv")
            c.write_text("placement,runtime_or_provider,model_id,quantization,prompt_id,"
                         "repetition,ttft_ms,energy_mah\n"
                         "device,llama.cpp,gemma,Q4_K_M,em_01,2,55.5,\n")
            row = qs.load_raw_runs(c)[0]
            self.assertEqual(row["candidate_id"], "llama.cpp/gemma/Q4_K_M")
            self.assertEqual(row["repetition"], 2)
            self.assertEqual(row["ttft_ms"], 55.5)
            self.assertIsNone(row["energy_mah"])


def make_runs(placement, runtime, model, quant="none", device="PhoneA", *, answer="ref",
              ttft=100.0, tps=20.0, mem=None, energy=None, cost=None, temp=None,
              status="ok", reps=1):
    runs = []
    for rep in range(1, reps + 1):
        for p in SUITE["prompts"]:
            text = p["reference_answer"] if answer == "ref" else answer
            runs.append({
                "placement": placement, "runtime_or_provider": runtime, "model_id": model,
                "quantization": quant, "device_model": device, "prompt_id": p["id"],
                "repetition": rep, "status": status(p) if callable(status) else status,
                "response_text": text, "ttft_ms": ttft, "tokens_per_sec": tps,
                "peak_memory_mb": mem, "energy_mah": energy, "cost_usd": cost,
                "peak_temp_celsius": temp,
                "candidate_id": f"{runtime}/{model}" + ("" if quant == "none" else f"/{quant}"),
            })
    return runs


class RankingTest(unittest.TestCase):
    def ranked(self, runs):
        return rank_m3.rank(rank_m3.aggregate(runs, SUITE))

    def test_device_pool_weights_and_disqualification(self):
        runs = (
            make_runs("device", "llama.cpp", "gemma-2-2b", "Q4_K_M", ttft=800, tps=10,
                      mem=1500, energy=3.0)
            + make_runs("device", "litert-lm", "gemma-2-2b", "int4", ttft=600, tps=12,
                        mem=1200, energy=2.5, answer="wrong")
            + make_runs("device", "llama.cpp", "phi-3-mini", "Q8_0", ttft=500, tps=15,
                        mem=3000, energy=2.0, status=lambda p: "oom" if p["id"] == "nu_01" else "ok")
        )
        ranked = self.ranked(runs)
        by_id = {c["candidate_id"]: c for c in ranked}
        oom = by_id["llama.cpp/phi-3-mini/Q8_0"]
        self.assertEqual(oom["disqualified"], 1)
        self.assertEqual(oom["weighted_score"], 0.0)
        self.assertIn("oom x1", oom["notes"][0])
        best = by_id["llama.cpp/gemma-2-2b/Q4_K_M"]
        other = by_id["litert-lm/gemma-2-2b/int4"]
        # best has quality 1 vs ~0 (0.35), other wins tps/ttft/mem/energy (0.65).
        self.assertAlmostEqual(best["weighted_score"], 0.35, places=3)
        self.assertGreater(other["weighted_score"], best["weighted_score"])
        self.assertEqual([c["rank"] for c in ranked], [1, 2, 3])
        self.assertEqual(ranked[0]["notes"][0], "WINNER")
        self.assertEqual(ranked[-1]["candidate_id"], "llama.cpp/phi-3-mini/Q8_0")

    def test_pools_are_per_phone_and_cloud(self):
        runs = (make_runs("device", "llama.cpp", "m", "Q4_K_M", device="TECNO", mem=1, energy=1)
                + make_runs("device", "llama.cpp", "m", "Q4_K_M", device="vivo", mem=1, energy=1)
                + make_runs("cloud", "openai", "gpt-4o-mini", device="host:linux", cost=1e-4)
                + make_runs("cloud", "groq", "llama", device="host:linux", cost=1e-5, ttft=50))
        ranked = self.ranked(runs)
        self.assertEqual([(c["placement"], c["device_model"], c["rank"]) for c in ranked], [
            ("device", "TECNO", 1), ("device", "vivo", 1),
            ("cloud", "host:linux", 1), ("cloud", "host:linux", 2)])
        self.assertEqual(ranked[2]["candidate_id"], "groq/llama")  # cheaper and faster
        self.assertTrue(ranked[3]["notes"][0].startswith("RUNNER-UP"))
        # Energy was never measured for cloud: weight redistributed, noted.
        self.assertTrue(any("not measured: energy" in n for n in ranked[2]["notes"]))
        self.assertAlmostEqual(ranked[2]["weighted_score"], 1.0, places=4)

    def test_ties_prefer_quality_then_cost(self):
        def cand(cid, quality, cost):
            return {"candidate_id": cid, "placement": "cloud", "disqualified": 0, "notes": [],
                    "mean_quality_score": quality, "mean_cost_usd": cost,
                    "mean_ttft_ms": 100.0, "mean_tokens_per_sec": 20.0,
                    "mean_energy_mah": None}
        # A edges B by 0.000375 on score (0.25 x cost vs 0.35 x quality), which
        # is inside the 0.005 tie band, so B's higher quality decides.
        pool = [cand("A", 0.990, 0.0), cand("B", 1.000, 0.0155), cand("C", 0.0, 1.0)]
        rank_m3.score_pool(pool)
        self.assertLess(pool[1]["weighted_score"] - pool[0]["weighted_score"], 0.005)
        self.assertGreater(pool[1]["weighted_score"], pool[0]["weighted_score"])
        self.assertEqual([c["candidate_id"] for c in pool], ["B", "A", "C"])
        # Equal quality inside the band: lower cost wins.
        pool = [cand("X", 1.0, 0.0102), cand("Y", 1.0, 0.0101), cand("Z", 0.0, 1.0)]
        rank_m3.score_pool(pool)
        self.assertEqual([c["candidate_id"] for c in pool], ["Y", "X", "Z"])

    def test_failure_rate_and_incomplete_runs_disqualify(self):
        flaky = make_runs("cloud", "openai", "x", cost=1e-4,
                          status=lambda p: "http_error" if p["id"] < "f" else "ok")
        partial = [r for r in make_runs("cloud", "gemini", "y", cost=1e-4)
                   if r["prompt_id"] != "rr_06"]
        ranked = {c["candidate_id"]: c for c in self.ranked(flaky + partial)}
        self.assertEqual(ranked["openai/x"]["disqualified"], 1)
        self.assertIn("runs failed", ranked["openai/x"]["notes"][0])
        self.assertEqual(ranked["gemini/y"]["disqualified"], 1)
        self.assertIn("incomplete", ranked["gemini/y"]["notes"][0])

    def test_thermal_disqualification(self):
        ranked = self.ranked(make_runs("device", "llama.cpp", "hot", "Q8_0", mem=1, energy=1,
                                       temp=43.0))
        self.assertEqual(ranked[0]["disqualified"], 1)
        self.assertIn("peak 43.0 C", ranked[0]["notes"][0])

    def test_end_to_end_files(self):
        with tempfile.TemporaryDirectory() as d:
            d = Path(d)
            raw = d / "cloud_raw_runs.jsonl"
            raw.write_text("".join(json.dumps(r) + "\n" for r in
                                   make_runs("cloud", "openai", "gpt-4o-mini", cost=2e-4, reps=3)
                                   + make_runs("cloud", "anthropic", "claude-haiku-4-5",
                                               cost=8e-4, reps=3)))
            out, scored, win, md = d / "ranked.csv", d / "scored.csv", d / "w.json", d / "lb.md"
            code = rank_m3.main(["--raw", str(raw), "--out", str(out), "--scored-runs",
                                 str(scored), "--winners", str(win), "--report", str(md)])
            self.assertEqual(code, 0)
            with open(out, newline="") as f:
                rows = list(csv.reader(f))
            self.assertEqual(rows[0], rank_m3.HEADER)
            self.assertEqual(len(rows[0]), 18)
            self.assertTrue(all(len(r) == 18 for r in rows))
            self.assertEqual(rows[1][1], "openai/gpt-4o-mini")
            self.assertEqual(rows[1][7], str(len(SUITE["prompts"])))
            winners = json.loads(win.read_text())
            self.assertEqual([c["candidate_id"] for c in winners["cloud_top2"]],
                             ["openai/gpt-4o-mini", "anthropic/claude-haiku-4-5"])
            self.assertIn("Cloud pool", md.read_text())


if __name__ == "__main__":
    unittest.main()
