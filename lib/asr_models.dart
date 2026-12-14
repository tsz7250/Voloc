import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

export 'asr_core.dart';

/// Copy bundled model assets (assets/models/**) to the app support directory
/// — sherpa-onnx needs real file paths, not asset URIs.
/// On iOS the bundled assets are already real files inside the app bundle, so
/// instead of copying ~360MB we symlink them (Android APK assets have no file
/// path and still need the copy). Returns the models directory on disk.
Future<String> prepareModels() async {
  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  final assets =
      manifest.listAssets().where((a) => a.startsWith('assets/models/'));
  final base = (await getApplicationSupportDirectory()).path;
  final iosAssets = _iosFlutterAssetsDir();
  for (final src in assets) {
    final rel = p.joinAll(p.split(src).skip(1)); // strip 'assets/'
    final dst = p.join(base, rel);
    if (iosAssets != null) {
      final srcFile = File(p.join(iosAssets.path, src));
      if (srcFile.existsSync()) {
        _symlinkOrSkip(srcFile, dst);
        continue;
      }
      // Unexpected bundle layout — fall through to the copy below.
    }
    final data = await rootBundle.load(src);
    final f = File(dst);
    if (f.existsSync() && f.lengthSync() == data.lengthInBytes) continue;
    await f.create(recursive: true);
    await f.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
  }
  return p.join(base, 'models');
}

/// The flutter_assets directory on iOS, or null when not found (debug and
/// release embed it at different depths).
Directory? _iosFlutterAssetsDir() {
  if (!Platform.isIOS) return null;
  final bundle = p.dirname(Platform.resolvedExecutable);
  for (final rel in const [
    'Frameworks/App.framework/flutter_assets', // release
    'flutter_assets', // debug
  ]) {
    final d = Directory(p.join(bundle, rel));
    if (d.existsSync()) return d;
  }
  return null;
}

/// Point [dst] at [srcFile] via a symlink, unless a usable entry is already
/// there (an old full copy with matching size is kept — it works the same).
/// Rebuilds stale symlinks when iOS changes the app bundle container UUID on
/// app updates.
void _symlinkOrSkip(File srcFile, String dst) {
  final type = FileSystemEntity.typeSync(dst, followLinks: false);
  if (type != FileSystemEntityType.notFound) {
    if (type == FileSystemEntityType.link) {
      if (Link(dst).targetSync() == srcFile.path) return;
      Link(dst).deleteSync();
    } else {
      final f = File(dst);
      if (f.existsSync() && f.lengthSync() == srcFile.lengthSync()) return;
      f.deleteSync();
    }
  }
  Link(dst).createSync(srcFile.path, recursive: true);
}
