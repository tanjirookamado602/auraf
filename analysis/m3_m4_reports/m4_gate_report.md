# M4 token_guard acceptance gates

Source: `/home/assassinaj602/Projects/New folder (4)/mee/SEMESTER/FYP/fyp-project/results/m4_token_guard/api_ab_comparison.csv`: 27 rows, 18 guarded

| Gate | Rule | Measured | Result |
|:--|:--|--:|:--|
| Token estimation error | mean |error| <= 5.0% | 2.80% | PASS |
| Budget compliance | 100% of guarded prompts within budget | 100.0% | PASS |
| Token savings | >= 40% fewer prompt tokens (long histories) | 69.7% | PASS |
| Cost savings | >= 40% lower input cost (long histories) | 69.7% | PASS |
| Quality retention | mean quality drop <= 0.05 | 0.000 | PASS |
| Unit-test coverage | >= 80% lines, 0 analyzer issues | see `flutter test --coverage` | - |

## Estimation error by provider

| provider | n | mean abs % | max abs % |
|:--|--:|--:|--:|
| groq | 9 | 4.51 | 7.77 |
| tokenharbor_deepseek | 9 | 1.98 | 3.58 |
| tokenharbor_mimo | 9 | 1.91 | 3.55 |

## Savings and quality by provider, strategy and budget

| provider | strategy | budget | n | token saving | cost saving | quality full | quality guarded | drop |
|:--|:--|--:|--:|--:|--:|--:|--:|--:|
| groq | extractive_summary | 768 | 3 | 67.5% | 67.5% | 0.650 | 0.650 | 0.000 |
| groq | head_tail | 768 | 3 | 68.4% | 68.4% | 0.650 | 0.650 | 0.000 |
| tokenharbor_deepseek | extractive_summary | 768 | 3 | 67.2% | 67.3% | 1.000 | 1.000 | 0.000 |
| tokenharbor_deepseek | head_tail | 768 | 3 | 68.5% | 68.5% | 1.000 | 1.000 | 0.000 |
| tokenharbor_mimo | extractive_summary | 768 | 3 | 72.9% | 72.9% | 1.000 | 1.000 | 0.000 |
| tokenharbor_mimo | head_tail | 768 | 3 | 73.7% | 73.8% | 1.000 | 1.000 | 0.000 |
