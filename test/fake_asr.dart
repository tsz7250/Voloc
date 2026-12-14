import 'dart:async';

import 'package:voloc/asr_service.dart';

class FakeAsr extends AsrService {
  FakeAsr({super.translations}) : super(sessionWorker: true);

  int initializations = 0;
  int flushes = 0;
  int draftRefreshes = 0;
  int releases = 0;
  final List<bool> drainWaitAsr = [];
  Completer<void> finish = Completer<void>();
  bool failInitialization = false;

  @override
  void refreshDraft() {
    draftRefreshes++;
  }

  @override
  Future<void> releaseWorkers() async {
    releases++;
    state = EngineState.uninitialized;
  }

  @override
  Future<void> init() async {
    initializations++;
    finish = Completer<void>();
    state = failInitialization ? EngineState.error : EngineState.ready;
    if (failInitialization) error = 'test initialization failure';
    notifyListeners();
  }

  @override
  Future<void> drain({bool flush = false, bool waitAsr = true}) async {
    drainWaitAsr.add(waitAsr);
  }

  @override
  Future<void> flush() async {
    flushes++;
    await finish.future;
  }

  void emit(String text, {int index = 0, double start = 0}) {
    finals.add(FinalSegment(index, raw: text)
      ..converted = true
      ..start = start);
    notifyListeners();
  }

  void changed() => notifyListeners();
}

Future<void> waitFor(bool Function() condition) async {
  for (var i = 0; i < 300; i++) {
    if (condition()) return;
    await Future<void>.delayed(Duration.zero);
  }
  throw StateError('Condition did not complete');
}
