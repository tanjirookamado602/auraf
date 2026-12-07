# M3 leaderboard

Generated 2026-12-07T10:03:31+00:00 from cloud_raw_runs.jsonl, local_raw_runs.jsonl, local_raw_runs.csv (suite `auraf_m3_v1`, 28 prompts). Weights: docs/AURAF_MILESTONES_2_3_4.md section 4.2.

## On-device pool (per phone)

| # | candidate | device | quality | TTFT ms | tok/s | energy mAh | cost $/req | score | notes |
|--:|:--|:--|--:|--:|--:|--:|--:|--:|:--|
| 1 | `llama3_2_1b_q4_llamacpp` | TECNO_MOBILE_LIMITED_TECNO_CH7n_Android_12 | 0.550 | 1629 | 7.2 | 0.716 | 0.000000 | 0.567 | WINNER |
| 2 | `qwen2_5_1_5b_q4_llamacpp` | TECNO_MOBILE_LIMITED_TECNO_CH7n_Android_12 | 0.583 | 2011 | 6.6 | 1.108 | 0.000000 | 0.546 |  |
| 3 | `llama3_2_1b_q8_llamacpp` | TECNO_MOBILE_LIMITED_TECNO_CH7n_Android_12 | 0.551 | 1154 | 4.8 | 1.291 | 0.000000 | 0.170 |  |

## Cloud pool

| # | candidate | device | quality | TTFT ms | tok/s | energy mAh | cost $/req | score | notes |
|--:|:--|:--|--:|--:|--:|--:|--:|--:|:--|
| 1 | `tokenharbor/deepseek-v4.1-flash:free` | host:linux | 0.880 | 1629 | 1092.7 | n/a | 0.000000 | 0.717 | WINNER (cloud #1); not measured: energy (weight redistributed) |
| 2 | `tokenharbor/mimo-v2.6-flash:free` | host:linux | 0.897 | 2547 | 16331.4 | n/a | 0.000000 | 0.632 | RUNNER-UP (cloud #2); not measured: energy (weight redistributed) |
| 3 | `groq/openai/gpt-oss-120b` | host:linux | 0.142 | 473 | 6932094.4 | n/a | 0.000049 | 0.368 | not measured: energy (weight redistributed) |
| 4 | `groq/llama-3.1-8b-instant` | host:linux | 0.000 |  |  | n/a |  | 0.000 | disqualified: 84/84 runs failed |
