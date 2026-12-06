#!/usr/bin/env bash
set -euo pipefail

DEST_DIR="${HOME}/.cache/auraf_m3_models"
BATCH="all"

usage() {
  cat <<'EOF'
AURAF Milestone 3: Verified Public Hugging Face Model Downloader

Downloads 1B-3.8B candidate GGUF (llama.cpp) and LiteRT-LM (.litertlm) weights
with resume support (-C -) into batches matching smartphone storage limits.

Usage: scripts/download_m3_models.sh [--batch batch1|batch2|batch3|all] [--dir DIR]
  batch1  Llama-3.2-1B (Q4_K_M, Q8_0), Qwen2.5-1.5B (Q4_K_M, Q8_0, LiteRT q8) [~6.7 GB]
  batch2  LFM3-1.7B LiteRT (int4, int8), Gemma-2-2B (Q4_K_M, Q8_0)             [~7.7 GB]
  batch3  Phi-3.5-mini-3.8B (Q4_K_M, Q8_0)                                     [~6.5 GB]
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --batch) BATCH="$2"; shift 2 ;;
    --dir) DEST_DIR="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "error: unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

mkdir -p "${DEST_DIR}"

download() {
  local sub="$1"
  local url="$2"
  local fname
  fname="$(basename "${url}")"
  mkdir -p "${DEST_DIR}/${sub}"
  echo "[${sub}] Downloading ${fname} ..."
  curl -fL -C - -o "${DEST_DIR}/${sub}/${fname}" "${url}"
}

if [[ "${BATCH}" == "batch1" || "${BATCH}" == "all" ]]; then
  download batch1 "https://huggingface.co/bartowski/Llama-3.2-1B-Instruct-GGUF/resolve/main/Llama-3.2-1B-Instruct-Q4_K_M.gguf"
  download batch1 "https://huggingface.co/bartowski/Llama-3.2-1B-Instruct-GGUF/resolve/main/Llama-3.2-1B-Instruct-Q8_0.gguf"
  download batch1 "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf"
  download batch1 "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q8_0.gguf"
  download batch1 "https://huggingface.co/litert-community/Qwen2.5-1.5B-Instruct/resolve/main/Qwen2.5-1.5B-Instruct_multi-prefill-seq_q8_ekv4096.litertlm"
fi

if [[ "${BATCH}" == "batch2" || "${BATCH}" == "all" ]]; then
  download batch2 "https://huggingface.co/litert-community/LFM3-1.7B-LiteRT/resolve/main/LFM3-1.7B_mixed_int4_ekv2048.litertlm"
  download batch2 "https://huggingface.co/litert-community/LFM3-1.7B-LiteRT/resolve/main/LFM3-1.7B_int8_ekv2048.litertlm"
  download batch2 "https://huggingface.co/bartowski/gemma-2-2b-it-GGUF/resolve/main/gemma-2-2b-it-Q4_K_M.gguf"
  download batch2 "https://huggingface.co/bartowski/gemma-2-2b-it-GGUF/resolve/main/gemma-2-2b-it-Q8_0.gguf"
fi

if [[ "${BATCH}" == "batch3" || "${BATCH}" == "all" ]]; then
  download batch3 "https://huggingface.co/bartowski/Phi-3.5-mini-instruct-GGUF/resolve/main/Phi-3.5-mini-instruct-Q4_K_M.gguf"
  download batch3 "https://huggingface.co/bartowski/Phi-3.5-mini-instruct-GGUF/resolve/main/Phi-3.5-mini-instruct-Q8_0.gguf"
fi

echo "Done. Models stored in ${DEST_DIR}"
ls -lh "${DEST_DIR}"/* 2>/dev/null || true
