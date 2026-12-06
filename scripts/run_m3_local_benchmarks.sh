#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HARNESS_DIR="${ROOT_DIR}/benchmark_harness"
RESULTS_DIR="${ROOT_DIR}/results/m3_model_comparison"

SUITE="smoke"
REPS=1
MAX_PROMPTS=2
MAX_TOKENS=64
COOLDOWN_C=35
LITERT_DEVICE=""
DEVICE=""
MODEL_PUSH_DIR=""
CANDIDATES=""
APPEND=false
PRUNE_MODELS=false

usage() {
  cat <<'EOF'
AURAF Milestone 3: On-Device Runtime Tryouts (llama.cpp + LiteRT-LM)

Runs local SLM evaluation on a connected Android phone using M2 State Collector
and writes raw responses + summary CSV into results/m3_model_comparison/:
  local_raw_runs.csv    Per-prompt telemetry + generated text
  local_raw_runs.jsonl  JSON lines with raw response_text for Hammas's scorer
  local_summary.csv     18-column aggregated summary matching M3 protocol
  local_run_meta.json   Suite configuration & hardware stats

Usage: scripts/run_m3_local_benchmarks.sh [options]
  --suite smoke|full         Model suite to run (default: smoke)
  --reps N                   Repetitions per prompt/model (default: 1)
  --max-prompts N            Max evaluation prompts (default: 2)
  --max-tokens N             Max generated tokens per prompt (default: 64)
  --cooldown CELSIUS         Thermal cool-down threshold in C (default: 35)
  --litert-device TARGET     Override LiteRT-LM delegate: auto|cpu|gpu|npu
  --candidates ID1,ID2       Optional comma-separated candidate_id filter
  --push-models DIR          Optional local PC dir of .gguf/.litertlm files to adb push
  --append                   Merge results into existing local_raw_runs/local_summary
  --prune-phone-models       Remove staged weights on phone before syncing new batch
  --device SERIAL            Target adb serial (defaults to sole connected device)
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --suite) SUITE="$2"; shift 2 ;;
    --reps) REPS="$2"; shift 2 ;;
    --max-prompts) MAX_PROMPTS="$2"; shift 2 ;;
    --max-tokens) MAX_TOKENS="$2"; shift 2 ;;
    --cooldown) COOLDOWN_C="$2"; shift 2 ;;
    --litert-device) LITERT_DEVICE="$2"; shift 2 ;;
    --candidates) CANDIDATES="$2"; shift 2 ;;
    --push-models) MODEL_PUSH_DIR="$2"; shift 2 ;;
    --append) APPEND=true; shift ;;
    --prune-phone-models) PRUNE_MODELS=true; shift ;;
    --device) DEVICE="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "error: unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

command -v adb >/dev/null || { echo "error: adb not found in PATH" >&2; exit 1; }
command -v flutter >/dev/null || { echo "error: flutter not found in PATH" >&2; exit 1; }

if [[ -z "${DEVICE}" ]]; then
  mapfile -t DEVICES < <(adb devices | awk 'NR>1 && $2=="device" {print $1}')
  if [[ "${#DEVICES[@]}" -eq 0 ]]; then
    echo "error: no connected Android device ready (check adb devices)" >&2
    exit 1
  elif [[ "${#DEVICES[@]}" -gt 1 ]]; then
    echo "error: multiple devices connected; pass --device SERIAL" >&2
    exit 1
  fi
  DEVICE="${DEVICES[0]}"
fi

PERSISTENT_MODEL_DIR="/sdcard/Download/auraf_models"
APP_MODEL_DIR="/sdcard/Android/data/com.auraf.benchmark/files/models"

if [[ "${PRUNE_MODELS}" == "true" ]]; then
  echo "Pruning previously staged phone weights..."
  adb -s "${DEVICE}" shell "rm -rf '${PERSISTENT_MODEL_DIR}' '${APP_MODEL_DIR}'"
fi

adb -s "${DEVICE}" shell "mkdir -p '${PERSISTENT_MODEL_DIR}'"
if [[ -n "${MODEL_PUSH_DIR}" ]]; then
  if [[ ! -d "${MODEL_PUSH_DIR}" ]]; then
    echo "error: --push-models directory does not exist: ${MODEL_PUSH_DIR}" >&2
    exit 1
  fi
  echo "Staging model weights from ${MODEL_PUSH_DIR} -> ${PERSISTENT_MODEL_DIR} ..."
  shopt -s nullglob
  for f in "${MODEL_PUSH_DIR}"/*.gguf "${MODEL_PUSH_DIR}"/*.litertlm; do
    base="$(basename "${f}")"
    if adb -s "${DEVICE}" shell "[ -f '${PERSISTENT_MODEL_DIR}/${base}' ]" 2>/dev/null; then
      echo "  [cached] ${base}"
    else
      echo "  [push]   ${base}"
      adb -s "${DEVICE}" push "${f}" "${PERSISTENT_MODEL_DIR}/${base}"
    fi
  done
  shopt -u nullglob
fi

mkdir -p "${RESULTS_DIR}"
export AURAF_M3_RESULTS_DIR="${RESULTS_DIR}"
export AURAF_M3_APPEND="${APPEND}"

cd "${HARNESS_DIR}"
flutter pub get

DART_DEFINES=(
  --dart-define="AURAF_M3_SUITE=${SUITE}"
  --dart-define="AURAF_M3_REPS=${REPS}"
  --dart-define="AURAF_M3_MAX_PROMPTS=${MAX_PROMPTS}"
  --dart-define="AURAF_M3_MAX_TOKENS=${MAX_TOKENS}"
  --dart-define="AURAF_COOLDOWN_C=${COOLDOWN_C}"
  --dart-define="AURAF_MODEL_DIR=${APP_MODEL_DIR}"
)

if [[ -n "${CANDIDATES}" ]]; then
  DART_DEFINES+=(--dart-define="AURAF_M3_CANDIDATES=${CANDIDATES}")
fi
if [[ -n "${LITERT_DEVICE}" ]]; then
  DART_DEFINES+=(--dart-define="AURAF_M3_LITERT_DEVICE=${LITERT_DEVICE}")
fi

# Build the test APK once and pre-sync models into app external files before launch
# so Android scoped storage allows immediate access without runtime storage prompts.
flutter build apk --debug --target-platform android-arm64 \
  --target=integration_test/m3_local_benchmark_test.dart \
  "${DART_DEFINES[@]}"
adb -s "${DEVICE}" install -r -g build/app/outputs/flutter-apk/app-debug.apk
adb -s "${DEVICE}" shell "run-as com.auraf.benchmark mkdir -p files/models && for f in '${PERSISTENT_MODEL_DIR}'/*.gguf '${PERSISTENT_MODEL_DIR}'/*.litertlm; do [ -e \"\$f\" ] || continue; b=\$(basename \"\$f\"); cat \"\$f\" | run-as com.auraf.benchmark tee \"files/models/\$b\" >/dev/null; done"

flutter drive \
  -d "${DEVICE}" \
  --use-application-binary=build/app/outputs/flutter-apk/app-debug.apk \
  --driver=test_driver/m3_local_driver.dart \
  --target=integration_test/m3_local_benchmark_test.dart \
  "${DART_DEFINES[@]}"

EXPECTED_HEADER='rank,candidate_id,placement,runtime_or_provider,model_id,quantization,device_model,prompts_evaluated,mean_ttft_ms,mean_tokens_per_sec,peak_memory_mb,mean_energy_mah,peak_temp_celsius,mean_cost_usd,mean_quality_score,weighted_score,disqualified,notes'
ACTUAL_HEADER="$(head -n 1 "${RESULTS_DIR}/local_summary.csv" | tr -d '\r')"
if [[ "${ACTUAL_HEADER}" != "${EXPECTED_HEADER}" ]]; then
  echo "error: local_summary.csv header mismatch" >&2
  exit 1
fi

RAW_HEADER='candidate_id,prompt_id,repetition,placement,runtime_or_provider,model_id,quantization,device_model,ttft_ms,total_latency_ms,tokens_per_sec,peak_memory_mb,energy_mah,temp_celsius,prompt_tokens,output_tokens,succeeded,disqualified,response_text,notes'
ACTUAL_RAW_HEADER="$(head -n 1 "${RESULTS_DIR}/local_raw_runs.csv" | tr -d '\r')"
if [[ "${ACTUAL_RAW_HEADER}" != "${RAW_HEADER}" ]]; then
  echo "error: local_raw_runs.csv header mismatch" >&2
  exit 1
fi

echo "M3 local runtime benchmark complete:"
echo "  Summary CSV: ${RESULTS_DIR}/local_summary.csv"
echo "  Raw JSONL:   ${RESULTS_DIR}/local_raw_runs.jsonl"
echo "  Raw CSV:     ${RESULTS_DIR}/local_raw_runs.csv"
