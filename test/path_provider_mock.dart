import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Point path_provider at a fresh temp dir so TranscriptStore works in tests.
Directory mockPathProvider() {
  final dir = Directory.systemTemp.createTempSync('transcript_test');
  addTearDown(() => dir.deleteSync(recursive: true));
  TestWidgetsFlutterBinding.ensureInitialized();
  TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (call) async => dir.path,
  );
  return dir;
}
