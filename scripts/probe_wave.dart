// ignore_for_file: avoid_print
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;

Future<void> main(List<String> args) async {
  await sherpa_onnx.initBindingsAsync();
  for (final f in args) {
    final w = sherpa_onnx.readWave(f);
    print('$f -> samples=${w.samples.length} rate=${w.sampleRate}');
  }
}
