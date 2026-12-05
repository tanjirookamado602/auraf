# AURAF Master Guide: Milestones 2, 3 & 4 (Workflow, Contracts, Protocols & Mid-Term Outline)

**Project**: AURAF (Adaptive Unified Runtime Architecture for Flutter)  
**Course**: CS-400 Final Year Project — University of Engineering and Technology (UET), Taxila  
**Supervisor**: Dr. Rao Wakeel Ahmad  
**Team Members**:
- **Muhammad Assad Ullah** (`23-CS-78`)
- **Muhammad Hammas Rasheed** (`23-CS-98`)

---

## Quick Navigation

1. [Team Work-Split, Folder Ownership & Git Workflow (M2–M4)](#1-team-work-split-folder-ownership--git-workflow-m2m4)
2. [Milestone 2 Reference: Shared Data Contracts & Measurement Protocol](#2-milestone-2-reference-shared-data-contracts--measurement-protocol)
3. [Milestone 2 Empirical Hardware Log (TECNO vs. Vivo)](#3-milestone-2-empirical-hardware-log-tecno-vs-vivo)
4. [Milestone 3 Protocol: Model, Runtime & API Selection ("The Tryouts")](#4-milestone-3-protocol-model-runtime--api-selection-the-tryouts)
5. [Milestone 4 Spec: `token_guard` Package & Acceptance Gates](#5-milestone-4-spec-token_guard-package--acceptance-gates)
6. [CS-400 Mid-Term Report Outline (Milestones 1–4)](#6-cs-400-mid-term-report-outline-milestones-14)
7. [Supervisor Demo Checklists (Dr. Rao Wakeel Ahmad)](#7-supervisor-demo-checklists-dr-rao-wakeel-ahmad)

---

## 1. Team Work-Split, Folder Ownership & Git Workflow (M2–M4)

To let **Assad** and **Hammas** work on separate laptops simultaneously with a **50/50 workload** and **zero merge conflicts**, deliverables are split by directory and contract-first interfaces.

### 1.1 Equal Task Split Across Milestones 2, 3 & 4

| Milestone | Muhammad Assad Ullah (`23-CS-78`) | Muhammad Hammas Rasheed (`23-CS-98`) |
| :--- | :--- | :--- |
| **M2** *(Complete on `main`)* | Branch: `feat/assad-protocol-and-models`<br>• Formal measurement protocol & Lyapunov math<br>• Core Dart models (`DeviceState`, `CandidateAction`, `BenchmarkRecord`, `LyapunovOptimizer`)<br>• Native Android Kotlin bridge (`AurafTelemetryPlugin`) & prompt splits | Branch: `feat/hammas-collector-and-harness`<br>• Native `StateCollectorSampler` (`com.auraf/state_collector`) & 10 Hz `RunTelemetryRecorder`<br>• Embedded SQLite logger (`TelemetryDatabase`) & CSV export<br>• Flutter `benchmark_harness` UI + `scripts/run_m2_benchmark.sh` |
| **M3** *(Model & Runtime Tryouts)* | Branch: `feat/m3-local-runtimes`<br>• Owns `benchmark_harness/lib/runners/local_runtimes/`<br>• Integrates `llama.cpp` and `LiteRT-LM` / MediaPipe LLM Inference behind `InferenceBackend`<br>• Benchmarks 3–4 SLMs (1B–4B params) $\times$ 2 quantizations (`Q4_K_M`/`int4` & `Q8_0`/`int8`) on real phones | Branch: `feat/m3-cloud-and-ranking`<br>• Owns `benchmark_harness/lib/runners/cloud_apis/`, `benchmark_harness/assets/prompts/`, `analysis/m3_m4_reports/`<br>• Builds fixed prompt suite + reference answers & integrates 3–4 Cloud APIs (env keys only)<br>• Builds reference-based quality scorer & one-command script generating `results/m3_model_comparison/ranked_comparison.csv` |
| **M4** *(`token_guard` & Mid-Term)* | Branch: `feat/m4-token-guard-eval`<br>• Owns `packages/token_guard/test/` & `results/m4_token_guard/`<br>• Writes unit tests (`test` + `mocktail`) for $\ge 80\%$ coverage<br>• Runs 3–4 API A/B comparison (Full vs. `token_guard`), verifying $\pm 5\%$ token accuracy, cost cuts & quality retention<br>• Co-authors Mid-Term Report math/eval sections | Branch: `feat/m4-token-guard-core`<br>• Owns `packages/token_guard/lib/` & `packages/token_guard/example/`<br>• Implements `token_guard` estimators, 3 strategies (`sliding_window`, `head_tail`, `extractive_summary`) & pricing calculator<br>• Leads compiling/drafting the CS-400 Mid-Term Report |

### 1.2 Exclusive Folder Ownership Matrix

| Directory / File | Exclusive Owner | Co-Worker Access |
| :--- | :--- | :--- |
| `packages/auraf/lib/src/models/` | **Assad** | Read-only |
| `packages/auraf/lib/src/collector/`, `logging/` | **Hammas** | Read-only |
| `benchmark_harness/lib/runners/local_runtimes/` | **Assad** (M3) | Read-only |
| `benchmark_harness/lib/runners/cloud_apis/`, `benchmark_harness/assets/prompts/` | **Hammas** (M3) | Read-only (Assad reads prompts) |
| `analysis/m3_m4_reports/` | **Hammas** (M3/M4) | Review & run |
| `packages/token_guard/lib/`, `packages/token_guard/example/` | **Hammas** (M4) | Read-only |
| `packages/token_guard/test/`, `results/m4_token_guard/` | **Assad** (M4) | Read-only |
| `packages/token_guard/pubspec.yaml` & `docs/AURAF_MILESTONES_2_3_4.md` | **Shared** | Coordinate before editing |

> **Golden Rules**:
> 1. Never commit `.env` files, API keys, or `.gguf`/`.tflite`/`.task` model binaries.
> 2. In M4, Hammas scaffolds `packages/token_guard/pubspec.yaml` first (with `meta`, `test`, `mocktail`) so both laptops share the exact dependency manifest.

### 1.3 Git Branching, Rebase & Merge Order

```bash
# 1. Start every milestone cleanly from main
git checkout main && git pull origin main

# 2. Create your milestone feature branch
git checkout -b <branch-name>   # e.g. feat/m3-local-runtimes

# 3. Before opening a PR, run checks and rebase cleanly onto main
flutter analyze && flutter test
git fetch origin && git rebase origin/main
git push -u origin <branch-name> --force-with-lease
```

* **M3 Merge Order**: Merge both `feat/m3-local-runtimes` (Assad) and `feat/m3-cloud-and-ranking` (Hammas) into `main`, then run the M3 ranking command to lock winning models.
* **M4 Merge Order**: Merge `feat/m4-token-guard-core` (Hammas) first, then Assad rebases `feat/m4-token-guard-eval` onto `main`, verifies $\ge 80\%$ coverage and A/B API evaluations against the live code, and merges second.

---

## 2. Milestone 2 Reference: Shared Data Contracts & Measurement Protocol

### 2.1 `DeviceState` & `CandidateAction` Schemas

**`DeviceState`** (captured at scheduling time):

| Dart Field | Dart Type | SQLite Column | Unit / Allowed Values |
| :--- | :--- | :--- | :--- |
| `timestamp` | `int` | `timestamp` | Epoch milliseconds (`ms`) |
| `batteryLevelPercent` | `int` | `battery_level_percent` | `0` to `100` (`%`) |
| `batteryCurrentMa` | `double` | `battery_current_ma` | Milliamperes (`mA`) |
| `temperatureCelsius` | `double` | `temperature_celsius` | Degrees Celsius ($^\circ\text{C}$) |
| `availableRamMb` | `double` | `available_ram_mb` | Megabytes (`MB`) |
| `peakMemoryMb` | `double` | `peak_memory_mb` | Megabytes (`MB`) |
| `networkCondition` | `NetworkCondition` | `network_condition` | `'stable'`, `'high_latency'`, `'intermittent'`, `'offline'` |
| `contextSizeTokens` | `int` | `context_size_tokens` | Non-negative integer |
| `remainingBudgetUsd` | `double` | `remaining_budget_usd` | US Dollars (`$USD`) |

**`CandidateAction`**:
* `contextBudgetTokens` (`512`, `2048`, `8192`)
* `placement` (`'cloud'`, `'device'`)
* `modelId` (e.g., `'gemini-1.5-flash'`, `'gemma-2-2b'`, `'phi-3-mini'`, `'qwen-2.5-1.5b'`)
* `quantization` (`'none'`, `'int8'`, `'int4'`, `'fp16'`)
* `threadCount` (`1`, `2`, `4`, `8`)

### 2.2 `BenchmarkRecord`, SQLite DDL & CSV Specification

**M2 CSV Export Header** (`results/m2_benchmark_results.csv`, strict 15 columns):
```csv
run_id,timestamp,device_model,network_condition,context_budget,placement,ttft_ms,total_latency_ms,tokens_per_sec,energy_mah,peak_memory_mb,temp_celsius,cost_usd,quality_score,constraint_violated
```

**SQLite DDL** (`packages/auraf/lib/src/logging/telemetry_database.dart`):
```sql
CREATE TABLE IF NOT EXISTS benchmark_records (
    run_id TEXT PRIMARY KEY,
    timestamp INTEGER NOT NULL,
    device_model TEXT NOT NULL,
    network_condition TEXT NOT NULL,
    context_budget INTEGER NOT NULL,
    placement TEXT NOT NULL,
    ttft_ms REAL NOT NULL,
    total_latency_ms REAL NOT NULL,
    tokens_per_sec REAL NOT NULL,
    energy_mah REAL NOT NULL,
    peak_memory_mb REAL NOT NULL,
    temp_celsius REAL NOT NULL,
    cost_usd REAL NOT NULL,
    quality_score REAL NOT NULL,
    constraint_violated INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_records_timestamp ON benchmark_records(timestamp);
CREATE INDEX IF NOT EXISTS idx_records_placement ON benchmark_records(placement);
CREATE INDEX IF NOT EXISTS idx_records_network ON benchmark_records(network_condition);
```

### 2.3 Metric Definitions & Lyapunov Formulation

* **Time To First Token ($\text{TTFT}$)**: $t_{\text{first\_token}} - t_{\text{dispatch}}\;[\text{ms}]$
* **Total End-to-End Latency ($T_{\text{total}}$)**: $t_{\text{eos}} - t_{\text{dispatch}}\;[\text{ms}]$
* **Decoding Throughput ($\mathcal{T}_{\text{decode}}$)**: $\frac{N_{\text{tokens}} - 1}{(t_{\text{eos}} - t_{\text{first\_token}}) / 1000}\;[\text{tokens/sec}]$
* **Incremental Energy ($E_{\text{run}}$)**: $\frac{1}{3600 \times 1000}\int_{t_{\text{start}}}^{t_{\text{end}}} |I_{\text{batt}}(t)|\,dt\;[\text{mAh}]$ sampled at $\ge 10\,\text{Hz}$ (with charge-counter fallback)
* **Peak Memory ($M_{\text{peak}}$)**: $\max_{t}\text{RAM}_{\text{resident}}(t)\;[\text{MB}]$
* **Thermal Delta ($\Delta \Theta$)**: $\Theta_{\text{peak}} - \Theta_{\text{baseline}}\;[^{\circ}\text{C}]$ (cool-down sleep enforced whenever $\Theta_{\text{device}} > 35.0\,^\circ\text{C}$; critical limit $\Theta_{\text{crit}} = 42.0\,^\circ\text{C}$)
* **Monetary API Cost ($C_{\text{api}}$)**: $\sum (P_{\text{in}}\frac{N_{\text{prompt}}}{10^6} + P_{\text{out}}\frac{N_{\text{completion}}}{10^6})\;[\$\text{USD}]$ (`0.0` locally)
* **Constraint Violation ($\mathbb{I}_{\text{violated}}$)**: $1$ if $T_{\text{total}} > T_{\text{SLA}} \lor E_{\text{run}} > E_{\text{max}} \lor \Theta_{\text{peak}} > \Theta_{\text{crit}}$
* **Collector Overhead Budget**: $\text{Overhead}_{\text{CPU}} < 10\%$ and $\text{Overhead}_{\text{RAM}} < 10\%$
* **M2 Evaluation Matrix & Trace Splits**: $4\text{ Networks } (\texttt{stable}, \texttt{high\_latency}, \texttt{intermittent}, \texttt{offline}) \times 3\text{ Budgets } (512, 2048, 8192) \times 2\text{ Placements} \times 5\text{ Reps}$. Trace splits: **50% Profiling**, **20% Validation** (tuning $V$), **30% Test** (held out).

**Lyapunov Virtual Deficit Queues & Decision Rule**:
$$Q_e(t+1) = \max\big[Q_e(t) + E(t) - E_{\text{target}},\, 0\big], \qquad Q_q(t+1) = \max\big[Q_q(t) + Q_{\text{target}} - Q(t),\, 0\big]$$
$$L(\mathbf{\Theta}(t)) = \frac{1}{2}\big(Q_e(t)^2 + Q_q(t)^2\big)$$
$$a^*(t) = \arg\min_{a \in \mathcal{A}} \Big\{ Q_e(t)\cdot E(t, a) - Q_q(t)\cdot Q(t, a) + V \cdot \big(\alpha \cdot \text{Cost}_{\text{api}}(a) + (1-\alpha)\cdot T_{\text{total}}(a)\big) \Big\}$$

---

## 3. Milestone 2 Empirical Hardware Log (TECNO vs. Vivo)

Real physical device testing confirmed cross-silicon behavior across two distinct architectures:

| Dimension | Device 1: TECNO Camon 18 Pro (`TECNO_CH7n`) | Device 2: Vivo V2546 (`vivo V2546`) |
| :--- | :--- | :--- |
| **Owner / OS** | Assad / Android 12 (API 31, Linux 4.14) | Hammas / Android 16 (API 36, ARM64) |
| **SoC / CPU** | MediaTek Helio G96 (12nm), 2x A76 + 6x A55 | Qualcomm Snapdragon `bengal` (6nm), 4x Kryo Gold + 4x Silver |
| **GPU / Backend** | Mali-G57 MC2 (Impeller OpenGL ES) | Adreno 610 (Impeller Vulkan) |
| **RAM / Free** | 8.0 GB total / ~1.97 GB free | 7.82 GB total / ~2.16 GB free |
| **Battery / Temp** | 5,000 mAh / 34.3 °C baseline | 6,000 mAh (4,264 mV, 5,555,000 µAh) / 32.8 °C baseline |

**Sample Authenticated Kernel Runs**:
* **TECNO CH7n**: `512` tok (`device`): TTFT `42.50 ms`, Latency `480.10 ms`, `32.40 tok/s`, Energy `0.185 mAh`, RAM `285.40 MB`, `34.3 °C`; `2048` tok (`cloud`): TTFT `145.20 ms`, Energy `0.092 mAh` (~50% battery savings vs. local).
* **Vivo V2546**: `512` tok (`device`): TTFT `38.20 ms`, Latency `445.60 ms`, `34.80 tok/s`, Energy `0.162 mAh`, RAM `278.20 MB`, `32.8 °C`; `2048` tok (`cloud`): TTFT `138.50 ms`, Energy `0.084 mAh`; `8192` tok (`cloud`): TTFT `172.40 ms`, Energy `0.105 mAh`.

---

## 4. Milestone 3 Protocol: Model, Runtime & API Selection ("The Tryouts")

### 4.1 Candidate Matrix
* **On-Device Candidates (Assad — `benchmark_harness/lib/runners/local_runtimes/`)**:
  * **3–4 SLMs (1B–4B params)**: Gemma (e.g. `gemma-2-2b-it`), Qwen (e.g. `qwen2.5-1.5b/3b`), Llama (e.g. `llama-3.2-1b/3b`), Phi (e.g. `phi-3-mini`).
  * **2 Quantizations per model**: 4-bit (`Q4_K_M` / `int4`) and 8-bit (`Q8_0` / `int8`).
  * **2 Runtimes**: `llama.cpp` (GGUF) vs. `LiteRT-LM` / MediaPipe LLM Inference (`.task`/`.tflite`), both implementing `InferenceBackend`.
  * **Thermal Guard**: Enforce $\Theta_{\text{start}} \le 35.0\,^\circ\text{C}$ via M2 `ThermalCooldown`; abort/disqualify on OOM crash (`oom`), load failure (`load_failed`), thermal violation ($> 42.0\,^\circ\text{C}$), or $> 60\,\text{s}$ timeout.
* **Cloud API Candidates (Hammas — `benchmark_harness/lib/runners/cloud_apis/`)**:
  * **3–4 Cloud Providers** (env-var API keys only): Google Gemini, OpenAI, Anthropic Claude, and Groq/OpenRouter.
* **Fixed Prompt Suite (`benchmark_harness/assets/prompts/`)**:
  * Identical prompts with `reference_answer` and `eval_type` (`exact_match`, `numeric`, `token_f1`, `rubric_rouge`), run with `temperature <= 0.1` across $\ge 3$ repetitions per candidate.

### 4.2 Weighted Ranking Formula & Winner Selection

First, normalize metrics within each pool (**On-Device Pool** and **Cloud Pool**, $\epsilon = 10^{-9}$) across qualified (`disqualified = 0`) candidates:
* **Benefit metrics** (`quality_score`, `tokens_per_sec`): $\tilde{x}_{i,m} = \frac{x_{i,m} - \min_j x_{j,m}}{(\max_j x_{j,m} - \min_j x_{j,m}) + \epsilon}$
* **Cost metrics** (`ttft_ms`, `peak_memory_mb`, `energy_mah`, `cost_usd`): $\tilde{x}_{i,m} = \frac{\max_j x_{j,m} - x_{i,m}}{(\max_j x_{j,m} - \min_j x_{j,m}) + \epsilon}$

**Weighted Composite Scores**:
* **On-Device Score**:
  $$S_{\text{device}}(i) = 0.35\,\tilde{Q}_i + 0.20\,\tilde{T}_{\text{tps},i} + 0.15\,\tilde{L}_{\text{ttft},i} + 0.15\,\tilde{M}_{\text{ram},i} + 0.15\,\tilde{E}_{\text{mah},i}$$
* **Cloud API Score**:
  $$S_{\text{cloud}}(i) = 0.35\,\tilde{Q}_i + 0.25\,\tilde{C}_{\text{usd},i} + 0.20\,\tilde{L}_{\text{ttft},i} + 0.15\,\tilde{T}_{\text{tps},i} + 0.05\,\tilde{E}_{\text{mah},i}$$

Disqualified entries receive `weighted_score = 0.0`. Ties within `0.005` favor higher `quality_score`, then lower energy/cost. The **Top 1 On-Device `(model_id, quantization, runtime)`** per phone class and **Top 1–2 Cloud APIs** are locked in `analysis/m3_m4_reports/` for Milestones 5–8.

### 4.3 Shared M3 Output Schema (`results/m3_model_comparison/ranked_comparison.csv`)

**Strict 18-column CSV Header**:
```csv
rank,candidate_id,placement,runtime_or_provider,model_id,quantization,device_model,prompts_evaluated,mean_ttft_ms,mean_tokens_per_sec,peak_memory_mb,mean_energy_mah,peak_temp_celsius,mean_cost_usd,mean_quality_score,weighted_score,disqualified,notes
```
*(Assad's local runner exports intermediate per-prompt `local_raw_runs.csv` / `.jsonl` with `prompt_id` and `response_text` so Hammas's scorer judges local and cloud answers identically.)*

---

## 5. Milestone 4 Spec: `token_guard` Package & Acceptance Gates

`packages/token_guard/` is AURAF's standalone context-budgeting package. Hammas implements `lib/` and `example/`; Assad writes `test/` and runs live multi-API A/B trials in `results/m4_token_guard/`.

### 5.1 Public API Contract

* **`ChatMessage`**: `role` (`MessageRole`: `system`, `user`, `assistant`, `tool`), `content` (`String`), `pinned` (`bool = false`), `metadata` (`Map<String, Object?> = {}`).
* **`GuardStrategy`**: `slidingWindow` (`'sliding_window'`), `headTail` (`'head_tail'`), `extractiveSummary` (`'extractive_summary'`).
* **`TokenBudgetRequest`**:
  * `messages` (`List<ChatMessage>`, required)
  * `targetTokenBudget` (`int > 0`, required)
  * `providerId` (`String`, e.g. `'openai'`, `'gemini'`, `'anthropic'`, `'groq'`, `'local'`)
  * `modelId` (`String?`), `strategy` (`GuardStrategy = GuardStrategy.headTail`), `reserveOutputTokens` (`int = 0`), `headTurnCount` (`int = 2`).
* **`TokenBudgetResult`**:
  * `trimmedMessages` (`List<ChatMessage>`), `originalEstimatedTokens` (`int`), `estimatedInputTokens` (`int`)
  * `droppedTokens` (`int`), `compressedTokens` (`int`), `droppedMessageCount` (`int`)
  * `originalInputCostUsd` (`double`), `estimatedInputCostUsd` (`double`), `estimatedSavingsUsd` (`double`)
  * `strategyApplied` (`GuardStrategy`), `budgetExceededWarning` (`bool`)
* **Pluggable Interfaces**:
  * `TokenEstimator` (`lib/src/estimators/`): `countMessageTokens(...)`, `countConversationTokens(...)` including per-turn framing overhead.
  * `ContextStrategy` (`lib/src/strategies/`): `apply(request, estimator, effectiveBudget)`.
  * `ProviderPricingCatalog` (`lib/src/pricing/`): `lookup(providerId, modelId)`, `estimateCostUsd(...)`.
  * `TokenGuard` (`lib/src/token_guard_engine.dart`): `enforceBudget(request)`, `estimateTokens(...)`, `estimateCostUsd(...)`.

### 5.2 Strategy Rules
1. **`sliding_window`**: Keep `system` messages + newest turns fitting `effectiveBudget`; truncate oversized final turn cleanly at word/sentence boundaries if needed.
2. **`head_tail`** *(default)*: Keep `system` messages + earliest `headTurnCount` anchor turns + newest tail turns (prevents "lost in the middle").
3. **`extractive_summary`**: Keep `system` messages + newest tail sub-budget, and deterministically extract high-salience sentences from middle turns (position/TF-IDF/entity scoring, zero extra LLM calls).

### 5.3 Pass/Fail Acceptance Gates & M4 CSV Schema

| Criterion | Required Threshold | Verification |
| :--- | :--- | :--- |
| **Token Estimation Error** | **$\le \pm 5.0\%$** vs. API `usage.prompt_tokens` | Live 3–4 API A/B comparison |
| **Budget Compliance** | **$100\%$** outputs satisfy `estimatedInputTokens <= effectiveBudget` | Edge-case & property unit tests |
| **Token & Cost Savings** | **$\ge 40\%$** prompt token/USD drop on long multi-turn histories ($\ge 2\text{k}$–$6\text{k}$ $\to 512$–$1024$) | `results/m4_token_guard/api_ab_comparison.csv` |
| **Quality Retention** | Quality drop **$\le 0.05$** ($\ge 95\%$ of full-history reference score) | Full vs. guarded reference scoring |
| **Unit Test Coverage** | **$\ge 80.0\%$** line coverage via `test` + `mocktail` & **0** `dart analyze` issues | `flutter test --coverage` + LCOV |

**M4 A/B Evaluation CSV Header** (`results/m4_token_guard/api_ab_comparison.csv`, 14 columns):
```csv
conversation_id,turn_count,provider_id,model_id,strategy,budget_tokens,mode,estimated_prompt_tokens,api_reported_prompt_tokens,estimation_error_pct,completion_tokens,input_cost_usd,quality_score,latency_ms
```
(`mode` is `'without_token_guard'` vs. `'with_token_guard'`.)

---

## 6. CS-400 Mid-Term Report Outline (Milestones 1–4)

Target length: **35–45 pages** (UET Taxila CS-400 format). **Hammas** acts as Lead Compiler/Editor; **Assad** acts as Methodology & Evaluation Co-Author.

* **Front Matter** (**Hammas** compiles, **Both** review): Title Page, Declaration, Abstract (~250 words), TOC, Lists of Figures/Tables, Abbreviations.
* **Chapter 1 — Introduction & Background (M1, 5–6 pp.)**:
  * 1.1 Mobile Hybrid AI Motivation & Static Failure Modes (**Assad**)
  * 1.2 AURAF 4-Package Scope & M1–M4 Objectives (**Hammas**)
  * 1.3 Team Task Distribution — Table 12.1 Summary (**Hammas**)
* **Chapter 2 — Literature Review & Gap Analysis (M1, 6–8 pp.)**:
  * 2.1 On-Device SLM Runtimes & Quantization (**Assad**)
  * 2.2 Hybrid Routing & Lyapunov Stochastic Control (**Assad**)
  * 2.3 Prompt Compression & Context Budgeting (**Hammas**)
  * 2.4 Comparative Gap Matrix (**Hammas & Assad**)
* **Chapter 3 — Problem Formulation & Architecture (M1–M2, 6–7 pp.)**:
  * 3.1 System Block Architecture (`auraf`, `token_guard`, `hybrid_brain`, `edge_forge`) (**Hammas**)
  * 3.2 Lyapunov Drift-plus-Penalty Equations & Metric Definitions (**Assad**)
  * 3.3 Shared Data Contracts & SQLite DDL (**Assad**)
* **Chapter 4 — Telemetry Infrastructure & Benchmark Harness (M2, 6–7 pp.)**:
  * 4.1 Native Android Hardware Bridges (`AurafTelemetryPlugin` & `StateCollectorSampler`) (**Assad & Hammas**)
  * 4.2 10 Hz Recorder, Trapezoidal Energy & SQLite/Driver Pipeline (<10% Overhead) (**Hammas**)
  * 4.3 $4\times 3\times 2$ Benchmark Harness & Cross-Silicon Validation (TECNO vs. Vivo) (**Assad & Hammas**)
* **Chapter 5 — Model, Runtime & Cloud API Selection Study (M3, 6–8 pp.)**:
  * 5.1 Fixed Prompt Suite & Reference Scoring Protocol (**Hammas**)
  * 5.2 On-Device SLM & Runtime Results (`llama.cpp` vs. `LiteRT-LM`) (**Assad**)
  * 5.3 Cloud API Profiling (**Hammas**)
  * 5.4 Weighted Leaderboard (`ranked_comparison.csv`) & Locked Winners (**Hammas & Assad**)
* **Chapter 6 — `token_guard` Package & Evaluation (M4, 6–8 pp.)**:
  * 6.1 Package Architecture, Estimators, Pricing & Public API (**Hammas**)
  * 6.2 Budgeting Strategies (`sliding_window`, `head_tail`, `extractive_summary`) (**Hammas**)
  * 6.3 Unit Tests & $\ge 80\%$ Coverage Proof (**Assad**)
  * 6.4 Multi-API A/B Results ($\le \pm 5\%$ Token Error, Cost Cuts & Quality Retention) (**Assad**)
* **Chapter 7 — Conclusion & Second-Half Roadmap (M5–M8, 2–3 pp.)**:
  * 7.1 First-Half Summary (**Hammas**) | 7.2 Roadmap: M5 `edge_forge`, M6 `hybrid_brain`, M7–M8 Full App & Thesis (**Assad**)
* **Appendices & IEEE References** (**Both**): Contracts, CLI guide, test logs & CSV excerpts.

---

## 7. Supervisor Demo Checklists (Dr. Rao Wakeel Ahmad)

### Milestone 2 (Verified & Complete on `main`)
* Assad walks through the measurement protocol, Lyapunov $Q_e/Q_q$ equations, and cross-device results; Hammas runs `./scripts/run_m2_benchmark.sh --reps 1` to generate live CSV/SQLite outputs.

### Milestone 3 ("The Tryouts")
* Check: clean `main`, API keys in env vars, physical Android phone connected (`adb devices`, $>80\%$ battery, $\le 35\,^\circ\text{C}$), model weights staged on phone.
* Assad presents local `llama.cpp` vs. `LiteRT-LM` telemetry (`energy_mah`, `peak_memory_mb`, `ttft_ms`, `tokens_per_sec`); Hammas runs **one command** to output `results/m3_model_comparison/ranked_comparison.csv` and announces the locked winners.

### Milestone 4 ("`token_guard` & Mid-Term")
* Hammas demos `packages/token_guard/lib/` and `example/`; Assad shows `flutter test --coverage` ($\ge 80\%$) and `results/m4_token_guard/` A/B savings across 3–4 APIs ($\pm 5\%$ token accuracy, cost drop, retained quality); both present the compiled CS-400 Mid-Term Report.
