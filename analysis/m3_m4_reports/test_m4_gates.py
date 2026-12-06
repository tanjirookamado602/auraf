"""Unit tests for check_m4_gates.py (python3 -m unittest)."""
from __future__ import annotations

import csv
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_m4_gates as gates  # noqa: E402


def row(conv, provider, mode, est, api, cost, quality, strategy="head_tail", budget=1024):
    return {"conversation_id": conv, "turn_count": "30", "provider_id": provider,
            "model_id": "m", "strategy": strategy if mode == gates.WITH else "none",
            "budget_tokens": budget if mode == gates.WITH else "", "mode": mode,
            "estimated_prompt_tokens": est, "api_reported_prompt_tokens": api,
            "estimation_error_pct": round((est - api) / api * 100, 3), "completion_tokens": 100,
            "input_cost_usd": cost, "quality_score": quality, "latency_ms": 900}


class GateTest(unittest.TestCase):
    def run_gates(self, rows):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d, "ab.csv")
            with open(path, "w", newline="") as f:
                w = csv.DictWriter(f, fieldnames=gates.HEADER)
                w.writeheader()
                w.writerows(rows)
            result = gates.evaluate(gates.load(path))
            self.assertIn("Token estimation error", gates.report(result, path))
            return result

    def test_all_pass(self):
        rows = []
        for i in range(4):
            rows += [row(f"c{i}", "openai", gates.WITHOUT, 4100, 4000, 4e-4, 0.90),
                     row(f"c{i}", "openai", gates.WITH, 1000, 980, 9.8e-5, 0.88)]
        g = self.run_gates(rows)["gates"]
        self.assertEqual({k: v["status"] for k, v in g.items()},
                         dict.fromkeys(g, "PASS"))
        self.assertAlmostEqual(g["token_savings"]["value"], 75.5)

    def test_failures_are_detected(self):
        rows = [row("c", "gemini", gates.WITHOUT, 3000, 2500, 3e-4, 0.9),   # 20 % error
                row("c", "gemini", gates.WITH, 1100, 1900, 2.2e-4, 0.7)]    # over budget, small saving
        g = self.run_gates(rows)["gates"]
        self.assertEqual(g["estimation_error"]["status"], "FAIL")
        self.assertEqual(g["budget_compliance"]["status"], "FAIL")
        self.assertEqual(g["token_savings"]["status"], "FAIL")
        self.assertEqual(g["quality_retention"]["status"], "FAIL")

    def test_short_histories_do_not_count_for_savings(self):
        rows = [row("c", "groq", gates.WITHOUT, 800, 800, 1e-5, 0.9),
                row("c", "groq", gates.WITH, 700, 700, 9e-6, 0.9)]
        self.assertEqual(self.run_gates(rows)["gates"]["token_savings"]["status"], "NO DATA")

    def test_bad_header_is_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d, "ab.csv")
            path.write_text("a,b\n1,2\n")
            with self.assertRaises(ValueError):
                gates.load(path)


if __name__ == "__main__":
    unittest.main()
