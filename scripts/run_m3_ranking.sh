#!/usr/bin/env bash
# AURAF Milestone 3: one-command model / API ranking.
#
# 1. Runs the fixed prompt suite against every cloud API whose key is set
#    (from this computer, or on the phone with --cloud-on-phone so energy,
#    RAM and temperature are measured too).
# 2. Scores every answer (cloud and on-device) against the reference answers.
# 3. Ranks the candidates with the section 4.2 weights and writes:
#      results/m3_model_comparison/ranked_comparison.csv   18-column contract
#      results/m3_model_comparison/scored_runs.csv         per-run scores
#      analysis/m3_m4_reports/m3_locked_winners.json       winners for M5-M8
#      analysis/m3_m4_reports/m3_leaderboard.md            report table
#
# On-device runs are read from results/m3_model_comparison/local_raw_runs.{jsonl,csv}
# (written by benchmark_harness/lib/runners/local_runtimes/).
#
# Usage: scripts/run_m3_ranking.sh [--reps N] [--skip-cloud] [--cloud-on-phone]
#            [--device SERIAL] [--candidate provider:model ...] [--prompts id,id]
#            [--pricing prices.json]
# Keys (environment only): OPENAI_API_KEY GEMINI_API_KEY ANTHROPIC_API_KEY
#            GROQ_API_KEY OPENROUTER_API_KEY
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RESULTS_DIR="${ROOT_DIR}/results"
OUT_DIR="${RESULTS_DIR}/m3_model_comparison"
REPS=3
SKIP_CLOUD=0
ON_PHONE=0
DEVICE="${ANDROID_SERIAL:-}"
CANDIDATES=()
PROMPTS=""
PRICING=""

usage() { sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --reps) REPS="$2"; shift 2 ;;
    --skip-cloud) SKIP_CLOUD=1; shift ;;
    --cloud-on-phone) ON_PHONE=1; shift ;;
    --device|-d) DEVICE="$2"; shift 2 ;;
    --candidate) CANDIDATES+=("$2"); shift 2 ;;
    --prompts) PROMPTS="$2"; shift 2 ;;
    --pricing) PRICING="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"; shift 2 ;;
    -h|--help) usage 0 ;;
    *) echo "error: unknown option $1" >&2; usage 1 ;;
  esac
done
[[ "${REPS}" =~ ^[1-9][0-9]*$ ]] || { echo "error: --reps must be a positive integer" >&2; exit 1; }
(( REPS >= 3 )) || echo "warning: the protocol asks for >= 3 repetitions per candidate (got ${REPS})" >&2
command -v python3 >/dev/null || { echo "error: python3 not found" >&2; exit 1; }
mkdir -p "${OUT_DIR}"

if (( ! SKIP_CLOUD )); then
  any_key=0
  for k in OPENAI_API_KEY GEMINI_API_KEY GOOGLE_API_KEY ANTHROPIC_API_KEY GROQ_API_KEY OPENROUTER_API_KEY TOKENHARBOR_API_KEY; do
    [[ -n "${!k:-}" ]] && any_key=1
  done
  if (( ! any_key )); then
    echo "error: no cloud API key in the environment; export one or pass --skip-cloud" >&2
    exit 1
  fi
  rm -f "${OUT_DIR}/cloud_raw_runs.jsonl"
  cd "${ROOT_DIR}/benchmark_harness"
  flutter pub get >/dev/null

  if (( ON_PHONE )); then
    SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}"
    export PATH="${SDK}/platform-tools:${PATH}"
    command -v adb >/dev/null || { echo "error: adb not found (set ANDROID_HOME)" >&2; exit 1; }
    if [[ -z "${DEVICE}" ]]; then
      mapfile -t DEVICES < <(adb devices | awk 'NR > 1 && $2 == "device" {print $1}')
      (( ${#DEVICES[@]} == 1 )) || { echo "error: connect exactly one phone or pass --device" >&2; exit 1; }
      DEVICE="${DEVICES[0]}"
    fi
    echo "==> Cloud suite on phone ${DEVICE} ($(adb -s "${DEVICE}" shell getprop ro.product.model | tr -d '\r')), ${REPS} rep(s)"
    echo "    note: API keys are compiled into this debug build; do not share the APK."
    DEFINES=(--dart-define=AURAF_REPS="${REPS}")
    for k in OPENAI_API_KEY GEMINI_API_KEY ANTHROPIC_API_KEY GROQ_API_KEY OPENROUTER_API_KEY \
             AURAF_OPENAI_MODEL AURAF_GEMINI_MODEL AURAF_ANTHROPIC_MODEL AURAF_GROQ_MODEL \
             AURAF_OPENROUTER_MODELS; do
      [[ -n "${!k:-}" ]] && DEFINES+=(--dart-define="${k}=${!k}")
    done
    [[ -z "${GEMINI_API_KEY:-}" && -n "${GOOGLE_API_KEY:-}" ]] && DEFINES+=(--dart-define="GEMINI_API_KEY=${GOOGLE_API_KEY}")
    if (( ${#CANDIDATES[@]} )); then
      DEFINES+=(--dart-define="AURAF_M3_CANDIDATES=$(IFS=,; echo "${CANDIDATES[*]}")")
    fi
    AURAF_RESULTS_DIR="${RESULTS_DIR}" flutter drive -d "${DEVICE}" \
      --driver=test_driver/integration_test.dart \
      --target=integration_test/m3_cloud_suite_test.dart \
      "${DEFINES[@]}"
  else
    echo "==> Cloud suite from this computer (energy/RAM/temperature not measured; use --cloud-on-phone)"
    ARGS=(--reps "${REPS}" --out "${OUT_DIR}/cloud_raw_runs.jsonl")
    for c in "${CANDIDATES[@]+"${CANDIDATES[@]}"}"; do ARGS+=(--candidate "$c"); done
    [[ -n "${PRICING}" ]] && ARGS+=(--pricing "${PRICING}")
    [[ -n "${PROMPTS}" ]] && ARGS+=(--prompts "${PROMPTS}")
    dart run tool/m3_cloud_suite.dart "${ARGS[@]}"
  fi
  [[ -s "${OUT_DIR}/cloud_raw_runs.jsonl" ]] || { echo "error: the cloud suite produced no runs" >&2; exit 1; }
  cd "${ROOT_DIR}"
fi

shopt -s nullglob
RAW=("${OUT_DIR}"/*raw_runs*.jsonl "${OUT_DIR}"/*raw_runs*.csv)
(( ${#RAW[@]} )) || { echo "error: no raw runs in ${OUT_DIR}" >&2; exit 1; }
[[ -e "${OUT_DIR}/local_raw_runs.jsonl" || -e "${OUT_DIR}/local_raw_runs.csv" ]] ||
  echo "warning: no local_raw_runs.{jsonl,csv} yet: ranking the cloud pool only" >&2

echo
echo "==> Scoring and ranking"
RAW_ARGS=()
for f in "${RAW[@]}"; do RAW_ARGS+=(--raw "$f"); done
python3 "${ROOT_DIR}/analysis/m3_m4_reports/rank_m3.py" "${RAW_ARGS[@]}"

# ---- Validate the output against the shared 18-column contract -------------
python3 - "${OUT_DIR}/ranked_comparison.csv" <<'PY'
import csv, sys
expected = ("rank,candidate_id,placement,runtime_or_provider,model_id,quantization,device_model,"
            "prompts_evaluated,mean_ttft_ms,mean_tokens_per_sec,peak_memory_mb,mean_energy_mah,"
            "peak_temp_celsius,mean_cost_usd,mean_quality_score,weighted_score,disqualified,notes").split(",")
with open(sys.argv[1], newline="") as f:
    rows = list(csv.reader(f))
if rows[0] != expected:
    sys.exit("error: ranked_comparison.csv header does not match docs/AURAF_MILESTONES_2_3_4.md 4.3")
bad = [i for i, r in enumerate(rows[1:], 2) if len(r) != 18]
if bad:
    sys.exit(f"error: rows {bad} do not have 18 columns")
if len(rows) < 2:
    sys.exit("error: no candidates ranked")
print(f"\nM3 ranking complete: {len(rows) - 1} candidates validated against the 18-column contract")
PY

echo
echo "==> Locked winners (analysis/m3_m4_reports/m3_locked_winners.json)"
python3 - "${ROOT_DIR}/analysis/m3_m4_reports/m3_locked_winners.json" <<'PY'
import json, sys
w = json.load(open(sys.argv[1]))
for phone, c in w["on_device_per_phone"].items():
    print(f"  on-device [{phone}]: {c['candidate_id']}  score {c['weighted_score']:.3f}  quality {c['mean_quality_score']:.3f}")
if not w["on_device_per_phone"]:
    print("  on-device: none yet (waiting for local_raw_runs)")
for i, c in enumerate(w["cloud_top2"], 1):
    print(f"  cloud #{i}: {c['candidate_id']}  score {c['weighted_score']:.3f}  quality {c['mean_quality_score']:.3f}")
PY
