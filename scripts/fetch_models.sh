#!/usr/bin/env bash
# Download ASR models into assets/models/ (skips files that already exist).
# Used locally and by CI before `flutter build`.
set -euo pipefail

DIR="$(cd "$(dirname "$0")/.." && pwd)/assets/models"
BASE="https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models"
TMP="$(mktemp -d)"
mkdir -p "$DIR/zipformer" "$DIR/sensevoice"

fetch() { # url, out
  [ -s "$2" ] && { echo "skip: $2"; return; }
  echo "fetch: $1"
  curl -sL -o "$2" "$1"
}

fetch "$BASE/sherpa-onnx-streaming-zipformer-bilingual-zh-en-2023-02-20-mobile.tar.bz2" "$TMP/zipformer.tar.bz2"
fetch "$BASE/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09.tar.bz2" "$TMP/sensevoice.tar.bz2"
fetch "$BASE/silero_vad.onnx" "$DIR/silero_vad.onnx"

tar -xjf "$TMP/zipformer.tar.bz2" -C "$TMP"
tar -xjf "$TMP/sensevoice.tar.bz2" -C "$TMP"
Z="$TMP/sherpa-onnx-streaming-zipformer-bilingual-zh-en-2023-02-20-mobile"
S="$TMP/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09"

install -m 644 "$Z/encoder-epoch-99-avg-1.int8.onnx" "$DIR/zipformer/encoder.int8.onnx"
install -m 644 "$Z/decoder-epoch-99-avg-1.onnx"      "$DIR/zipformer/decoder.onnx"
install -m 644 "$Z/joiner-epoch-99-avg-1.int8.onnx"  "$DIR/zipformer/joiner.int8.onnx"
install -m 644 "$Z/tokens.txt"                       "$DIR/zipformer/tokens.txt"
install -m 644 "$S/model.int8.onnx"                  "$DIR/sensevoice/model.int8.onnx"
install -m 644 "$S/tokens.txt"                       "$DIR/sensevoice/tokens.txt"

echo "models ready in $DIR"
du -sh "$DIR"
