// Native regression check: dart run scripts/probe_dpdfnet.dart
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;
import 'package:voloc/asr_core.dart';

Future<void> main() async {
  final ort = Platform.environment['SHERPA_ORT_DLL'];
  if (Platform.isWindows && ort != null) DynamicLibrary.open(ort);
  await sherpa.initBindingsAsync();
  final denoiser = sherpa.OfflineSpeechDenoiser(dpdfnetConfig('assets/models'));
  try {
    for (final length in [1, 159, 160, 513, 16001]) {
      final raw = Float32List.fromList(List.generate(length,
          (i) => 0.2 * sin(2 * pi * 440 * i / 16000)));
      final original = Float32List.fromList(raw);
      Float32List run() => enhanceFinalSegment(raw, 16000,
          (padded) => denoiser.run(samples: padded, sampleRate: 16000),
          (error) => throw StateError('Native fallback: $error'));
      final first = run();
      final second = run();
      if (first.length != length || first.any((x) => !x.isFinite)) {
        throw StateError('Invalid native output for $length');
      }
      for (var i = 0; i < length; i++) {
        if (raw[i] != original[i] || (first[i] - second[i]).abs() > 1e-6) {
          throw StateError('Input mutated or model state leaked between segments');
        }
      }
      if (length > 16000 && first.sublist(length - 160).every((x) => x == 0)) {
        throw StateError('Native tail was lost');
      }
    }
    stdout.writeln('DPDFNet native rate/length/tail/source/state checks passed');
  } finally {
    denoiser.free();
  }
}
