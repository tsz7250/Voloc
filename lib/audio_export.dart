import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'transcript_store.dart';

const _encoder = MethodChannel('voloc/audio_encoder');
bool _encoding = false;

/// Existing AAC remains valid; new PCM is encoded only when exporting audio.
Future<File> prepareAudioExport(String txtPath) async {
  final legacy = File(TranscriptStore.audioPath(txtPath));
  final pcm = File(TranscriptStore.pcmPath(txtPath));
  if (!pcm.existsSync() || pcm.lengthSync() == 0) {
    if (!legacy.existsSync() || legacy.lengthSync() == 0) {
      throw StateError('No recorded audio');
    }
    return legacy;
  }
  if (_encoding) throw StateError('Audio export is already running');
  _encoding = true;
  File? output;
  var began = false;
  try {
    // Sweep stale export dirs first: they are always from a finished share
    // (deleting right after share() returns could race a slow share target).
    final tmp = await getTemporaryDirectory();
    await for (final entry
        in tmp.list().where((e) => e.path.contains('audio-export-'))) {
      try {
        await entry.delete(recursive: true);
      } catch (_) {}
    }
    final dir = await tmp.createTemp('audio-export-');
    output = File(
      p.join(dir.path, '${p.basenameWithoutExtension(txtPath)}.aac'),
    );
    if (legacy.existsSync()) {
      final sink = output.openWrite();
      try {
        await sink.addStream(legacy.openRead());
      } finally {
        await sink.close();
      }
    }
    began = true;
    await _encoder.invokeMethod<void>('begin', {'path': output.path});
    await for (final chunk in pcm.openRead()) {
      await _encoder.invokeMethod<void>('encode', Uint8List.fromList(chunk));
    }
    await _encoder.invokeMethod<void>('finish');
    began = false;
    if (!output.existsSync() || output.lengthSync() == 0) {
      throw StateError('Audio encoder produced no output');
    }
    return output;
  } catch (_) {
    if (began) {
      try {
        await _encoder.invokeMethod<void>('finish');
      } catch (_) {}
    }
    if (output?.existsSync() ?? false) output!.deleteSync();
    rethrow;
  } finally {
    _encoding = false;
  }
}
