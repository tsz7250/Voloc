#!/usr/bin/env bash
# Download ASR models into assets/models/ (skips files that already exist).
# Used locally and by CI before `flutter build`.
# Only the Silero VAD is bundled — every ASR model (offline final + streaming
# draft) downloads at first launch or in the background (lib/asr_models.dart).
set -euo pipefail

DIR="$(cd "$(dirname "$0")/.." && pwd)/assets/models"
BASE="https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models"
TMP="$(mktemp -d)"
mkdir -p "$DIR"

fetch() { # url, out
  [ -s "$2" ] && { echo "skip: $2"; return; }
  echo "fetch: $1"
  curl -sL -o "$2" "$1"
}

fetch "$BASE/silero_vad.onnx" "$DIR/silero_vad.onnx"

echo "models ready in $DIR"
du -sh "$DIR"
