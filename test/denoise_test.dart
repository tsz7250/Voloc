import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart';
import 'package:voloc/asr_core.dart';

void main() {
  test('enhancement preserves source and uses valid output', () {
    final raw = Float32List.fromList([0.1, 0.2]);
    final output = Float32List.fromList([0.05, 0.1]);
    expect(enhanceFinalSegment(raw, 16000,
        (_) => DenoisedAudio(samples: output, sampleRate: 16000),
        (e) => fail('$e')), same(output));
    expect(raw, orderedEquals(Float32List.fromList([0.1, 0.2])));
  });

  test('native failures and malformed outputs fall back to the original segment', () {
    final raw = Float32List.fromList([0.1, 0.2]);
    final runs = <DenoisedAudio Function(Float32List)>[
      (_) => throw StateError('native failed'),
      (_) => DenoisedAudio(samples: Float32List(0), sampleRate: 16000),
      (_) => DenoisedAudio(samples: raw, sampleRate: 48000),
      (_) => DenoisedAudio(samples: Float32List.fromList([double.nan, 0]), sampleRate: 16000),
    ];
    for (final run in runs) {
      var errors = 0;
      expect(enhanceFinalSegment(raw, 16000, run, (_) => errors++), same(raw));
      expect(errors, 1);
    }
  });

  test('padding flushes model delay and cropping retains original length', () {
    final raw = Float32List(513)..[512] = 0.5;
    final result = enhanceFinalSegment(raw, 16000, (padded) {
      expect(padded.length, 1280);
      expect(padded[512], 0.5);
      expect(padded.sublist(513), everyElement(0));
      return DenoisedAudio(samples: padded, sampleRate: 16000);
    }, (e) => fail('$e'));
    expect(result.length, 513);
    expect(result.last, 0.5);
    expect(raw.length, 513);
  });
}
