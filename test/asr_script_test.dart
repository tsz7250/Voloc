import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:voloc/app_settings.dart';
import 'package:voloc/asr_service.dart';
import 'package:voloc/translation_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    kSettings.chineseScript = 'traditional';
    kSettings.subtitleMode = SubtitleMode.source;
  });

  tearDown(() {
    kSettings.chineseScript = 'simplified';
    kSettings.subtitleMode = SubtitleMode.source;
  });

  test('traditional draft never flashes simplified while conversion is pending',
      () async {
    final c1 = Completer<String>();
    final c2 = Completer<String>();
    final queue = [c1, c2];
    final seenDrafts = <String>[];

    final asr = AsrService(toTraditional: (_) => queue.removeAt(0).future);
    addTearDown(asr.dispose);
    asr.addListener(() => seenDrafts.add(asr.draft));

    asr.debugOnDraft('电脑测试');
    expect(asr.draft, '');

    c1.complete('電腦測試');
    await Future<void>.delayed(Duration.zero);
    expect(asr.draft, '電腦測試');

    // Second draft arrives — must keep previous traditional until converted.
    asr.debugOnDraft('电脑测试更新');
    expect(asr.draft, '電腦測試');

    c2.complete('電腦測試更新');
    await Future<void>.delayed(Duration.zero);
    expect(asr.draft, '電腦測試更新');
    expect(seenDrafts.any((d) => d.contains('电') || d.contains('测')), isFalse);
  });

  test('segment detected carries traditional preview instead of raw simplified',
      () async {
    final asr = AsrService(
      toTraditional: (s) async => s.replaceAll('电', '電').replaceAll('脑', '腦'),
    );
    addTearDown(asr.dispose);

    asr.debugOnDraft('电脑草稿');
    await Future<void>.delayed(Duration.zero);
    expect(asr.draft, '電腦草稿');

    asr.debugOnSegmentDetected(0);
    expect(asr.draft, '');
    expect(asr.finals.single.decoding, isTrue);
    expect(asr.finals.single.raw, '电脑草稿');
    expect(asr.finals.single.text, '電腦草稿');
  });

  test('segment detected while draft conversion is in flight converts preview '
      'and does not overwrite pass-2 final', () async {
    final draftConv = Completer<String>();
    final previewConv = Completer<String>();
    final finalConv = Completer<String>();
    final pending = [draftConv, previewConv, finalConv];

    final asr = AsrService(toTraditional: (_) => pending.removeAt(0).future);
    addTearDown(asr.dispose);

    asr.debugOnDraft('简体草稿');
    asr.debugOnSegmentDetected(0);
    expect(asr.finals.single.text, '');
    expect(asr.finals.single.decoding, isTrue);

    // Pass-2 final arrives before preview conversion finishes.
    asr.debugOnSegmentFound(0, '简体定稿。');
    expect(asr.finals.single.decoding, isFalse);
    // Must not flash simplified before finalConv completes.
    expect(asr.finals.single.text, '');

    finalConv.complete('簡體定稿。');
    await Future<void>.delayed(Duration.zero);
    expect(asr.finals.single.text, '簡體定稿。');

    // Late preview/draft conversions must not clobber the finalized text.
    previewConv.complete('簡體草稿');
    draftConv.complete('簡體草稿');
    await Future<void>.delayed(Duration.zero);
    expect(asr.finals.single.text, '簡體定稿。');
    expect(asr.draft, '');
  });

  test('segment found keeps traditional preview until final conversion settles',
      () async {
    final finalConv = Completer<String>();
    var calls = 0;
    final asr = AsrService(toTraditional: (s) {
      calls++;
      if (calls == 1) return Future.value('電腦草稿');
      return finalConv.future;
    });
    addTearDown(asr.dispose);

    asr.debugOnDraft('电脑草稿');
    await Future<void>.delayed(Duration.zero);
    asr.debugOnSegmentDetected(0);
    expect(asr.finals.single.text, '電腦草稿');

    asr.debugOnSegmentFound(0, '电脑精修。');
    expect(asr.finals.single.text, '電腦草稿');
    expect(asr.finals.single.converted, isFalse);

    finalConv.complete('電腦精修。');
    await Future<void>.delayed(Duration.zero);
    expect(asr.finals.single.text, '電腦精修。');
    expect(asr.finals.single.converted, isTrue);
  });

  test('converter failure falls back to raw text on draft and final', () async {
    final asr = AsrService(
      toTraditional: (_) => Future<String>.error(StateError('no opencc')),
    );
    addTearDown(asr.dispose);

    asr.debugOnDraft('电脑草稿');
    await Future<void>.delayed(Duration.zero);
    expect(asr.draft, '电脑草稿');

    asr.debugOnSegmentFound(1, '电脑定稿');
    await Future<void>.delayed(Duration.zero);
    expect(asr.finals.single.text, '电脑定稿');
    expect(asr.finals.single.converted, isTrue);
  });

  test('simplified mode passes text through without calling converter', () {
    kSettings.chineseScript = 'simplified';
    var calls = 0;
    final asr = AsrService(toTraditional: (s) async {
      calls++;
      return s;
    });
    addTearDown(asr.dispose);

    asr.debugOnDraft('电脑草稿');
    expect(asr.draft, '电脑草稿');
    asr.debugOnSegmentDetected(0);
    expect(asr.finals.single.text, '电脑草稿');
    asr.debugOnSegmentFound(0, '电脑精修。');
    expect(asr.finals.single.text, '电脑精修。');
    expect(calls, 0);
  });

  test('rapid traditional drafts advance monotonically without dropping prefixes or regressing',
      () async {
    final c1 = Completer<String>();
    final c2 = Completer<String>();
    final c3 = Completer<String>();
    final queue = [c1, c2, c3];
    final asr = AsrService(toTraditional: (_) => queue.removeAt(0).future);
    addTearDown(asr.dispose);

    // Rapid burst: 3 drafts arrive before any OpenCC call finishes.
    asr.debugOnDraft('电');
    asr.debugOnDraft('电脑');
    asr.debugOnDraft('电脑测试');

    // First prefix finishes while longer draft is still converting — must render!
    c1.complete('電');
    await Future<void>.delayed(Duration.zero);
    expect(asr.draft, '電');

    // Longest draft finishes before c2 — must render and ignore late c2.
    c3.complete('電腦測試');
    await Future<void>.delayed(Duration.zero);
    expect(asr.draft, '電腦測試');

    c2.complete('電腦');
    await Future<void>.delayed(Duration.zero);
    expect(asr.draft, '電腦測試');
  });
}
