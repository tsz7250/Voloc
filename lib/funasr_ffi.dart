import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// POC: Fun-ASR-Nano GGUF (FunASR llama.cpp runtime) via dart:ffi.
///
/// Active only when the model files were placed (adb push, POC round — the
/// downloader is a later round) under `<modelsDir>/funasr-nano/`:
///   funasr-encoder-f16.gguf + qwen3-0.6b-q4km.gguf
/// and libfunasr.so is in the APK (android/app/src/main/jniLibs/arm64-v8a).
///
/// The native side is a thin C wrapper around the funasr-cli pipeline
/// (fbank → SAN-M encoder → Qwen3 LLM); no VAD — the app's silero VAD
/// already delivers ≤30 s segments at 16 kHz mono.
typedef _CreateC = Pointer<Void> Function(Pointer<Uint8>, Pointer<Uint8>, Int32);
typedef _CreateD = Pointer<Void> Function(Pointer<Uint8>, Pointer<Uint8>, int);
typedef _DestroyC = Void Function(Pointer<Void>);
typedef _DestroyD = void Function(Pointer<Void>);
typedef _TranscribeC = Int32 Function(
    Pointer<Void>, Pointer<Float>, Int32, Pointer<Uint8>, Int32);
typedef _TranscribeD = int Function(
    Pointer<Void>, Pointer<Float>, int, Pointer<Uint8>, int);

class FunasrAsr {
  static const _dir = 'funasr-nano';
  static const _enc = 'funasr-encoder-f16.gguf';
  static const _llm = 'qwen3-0.6b-q4km.gguf';

  static bool available(String modelsDir) =>
      File('$modelsDir/$_dir/$_enc').existsSync() &&
      File('$modelsDir/$_dir/$_llm').existsSync();

  final _CreateD _create;
  final _DestroyD _destroy;
  final _TranscribeD _transcribe;
  Pointer<Void>? _handle;
  Pointer<Float> _pcm = nullptr;
  int _pcmCap = 0;
  Pointer<Uint8> _out = nullptr;
  int _outCap = 0;

  FunasrAsr._(DynamicLibrary lib)
      : _create = lib.lookupFunction<_CreateC, _CreateD>('funasr_create'),
        _destroy = lib.lookupFunction<_DestroyC, _DestroyD>('funasr_destroy'),
        _transcribe =
            lib.lookupFunction<_TranscribeC, _TranscribeD>('funasr_transcribe');

  /// Exact reason the last [tryOpen] returned null (for diagnostics / UI).
  static String? lastError;

  /// Null when libfunasr is unavailable (missing .so on Android or not
  /// linked on iOS) — callers handle fallback without purging the model files.
  /// iOS defaults to 2 threads to match iPhone's 2 performance cores and avoid
  /// starving live draft decoding / audio capture.
  static FunasrAsr? tryOpen(String modelsDir, {int? threads}) {
    final effectiveThreads = threads ?? (Platform.isIOS ? 2 : 4);
    lastError = null;
    if (!available(modelsDir)) {
      lastError = 'Fun-ASR-Nano model files missing under $modelsDir/$_dir';
      return null;
    }
    try {
      final lib = Platform.isIOS
          ? DynamicLibrary.process()
          : DynamicLibrary.open('libfunasr.so');
      final a = FunasrAsr._(lib);
      final enc = '$modelsDir/$_dir/$_enc'.toNativeUtf8().cast<Uint8>();
      final llm = '$modelsDir/$_dir/$_llm'.toNativeUtf8().cast<Uint8>();
      final h = a._create(enc, llm, effectiveThreads);
      malloc.free(enc);
      malloc.free(llm);
      if (h == nullptr) {
        lastError = 'funasr_create returned null (model load or memory limit)';
        return null;
      }
      a._handle = h;
      a._growOut(65536);
      return a;
    } catch (e) {
      lastError = '$e';
      return null;
    }
  }

  /// 16 kHz mono PCM → UTF-8 transcription (empty on silence).
  String transcribe(Float32List samples) {
    final h = _handle;
    if (h == null) return '';
    if (samples.length > _pcmCap) {
      if (_pcm != nullptr) malloc.free(_pcm);
      _pcmCap = samples.length;
      _pcm = malloc<Float>(_pcmCap);
    }
    _pcm.asTypedList(samples.length).setAll(0, samples);
    // The native side reports the required output size in [need]; when the
    // text does not fit, reallocate and ask again instead of truncating.
    // The C source is not in this repo — this grow loop is the Dart-side
    // guard; a native side that ignores the cap can still overrun, which
    // only a libfunasr fix can address.
    for (var attempt = 0; attempt < 4; attempt++) {
      final need = _transcribe(h, _pcm, samples.length, _out, _outCap);
      if (need <= 0) return '';
      if (need < _outCap) {
        var len = 0;
        while (len < _outCap - 1 && _out[len] != 0) {
          len++;
        }
        return utf8.decode(_out.asTypedList(len), allowMalformed: true);
      }
      _growOut(need + 1); // reported size ≥ buffer — grow and retry
    }
    return ''; // native keeps demanding more space — give up, don't loop
  }

  void _growOut(int cap) {
    if (_out != nullptr) malloc.free(_out);
    _out = malloc<Uint8>(cap);
    _outCap = cap;
  }

  void close() {
    if (_handle != null) _destroy(_handle!);
    _handle = null;
    if (_pcm != nullptr) malloc.free(_pcm);
    _pcm = nullptr;
    _pcmCap = 0;
    if (_out != nullptr) malloc.free(_out);
    _out = nullptr;
    _outCap = 0;
  }
}
