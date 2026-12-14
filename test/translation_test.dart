import 'package:flutter_test/flutter_test.dart';
import 'package:voloc/app_settings.dart';
import 'package:voloc/asr_service.dart';
import 'package:voloc/remote_asr.dart';
import 'package:voloc/subtitle_scheduler.dart';
import 'package:voloc/translation_service.dart';

/// Records translate calls, replays canned replies — missing replies
/// translate to '' like a failing native side.
class FakeTranslations implements TranslationService {
  final Map<String, String> replies;
  final List<String> calls = [];
  int packEnsures = 0;
  Object? packError;
  void Function(String text)? onTranslate;

  FakeTranslations([this.replies = const {}]);

  @override
  Future<String> translate(String text, String language) async {
    calls.add(text);
    onTranslate?.call(text);
    return replies[text] ?? '';
  }

  @override
  Future<void> ensurePacks() async {
    packEnsures++;
    if (packError != null) throw packError!;
  }

  @override
  Future<void> get drained => Future.value();

  @override
  bool get ensuringPacks => false;

  @override
  bool get packsReady => true;

  @override
  void configureRemote(RemoteConfig cfg) {}

  @override
  void Function(RemoteFallbackKind kind)? onRemoteFallback;

  @override
  void dispose() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Tests drive the engine's public backfill path; the live-mode hook
  // (isolate messages) shares the same _translateSegment machinery.
  Future<AsrService> engineWith(FakeTranslations fake) async {
    kSettings.subtitleMode = SubtitleMode.bilingual;
    kSettings.chineseScript = 'simplified';
    final engine = AsrService(translations: fake);
    final s = FinalSegment(0, raw: '你好')
      ..text = '你好'
      ..converted = true;
    engine.finals.add(s);
    await engine.backfillTranslations();
    return engine;
  }

  test('backfill translates finals missing a subtitle', () async {
    final fake = FakeTranslations({'你好': 'Hello'});
    final engine = await engineWith(fake);

    expect(fake.calls, ['你好']);
    expect(engine.finals.single.translation, 'Hello');
    expect(engine.finals.single.translationDisplay, 'Hello');
    expect(engine.finals.single.translating, isFalse);
  });

  test('backfill skips segments that already carry a translation', () async {
    final fake = FakeTranslations({'你好': 'Hello'});
    final engine = await engineWith(fake);

    engine.finals.add(FinalSegment(1, raw: '你好')
      ..text = '你好'
      ..converted = true
      ..translation = 'Hi');
    await engine.backfillTranslations();

    expect(fake.calls, ['你好'], reason: 'no second call for the same text');
  });

  test('source mode never starts the translation engine', () async {
    kSettings.subtitleMode = SubtitleMode.source;
    final fake = FakeTranslations({'你好': 'Hello'});
    final engine = AsrService(translations: fake);
    engine.finals.add(FinalSegment(0, raw: '你好')
      ..text = '你好'
      ..converted = true);

    await engine.backfillTranslations();

    expect(fake.calls, isEmpty);
    expect(fake.packEnsures, 0);
    engine.dispose();
  });

  test('translation failures store an empty subtitle and clear the flag',
      () async {
    final fake = FakeTranslations(); // no reply → ''
    final engine = await engineWith(fake);

    expect(fake.calls, ['你好']);
    expect(engine.finals.single.translation, '');
    expect(engine.finals.single.translating, isFalse);
  });

  test('pack download failures do not block the backfill', () async {
    final fake = FakeTranslations({'你好': 'Hello'})..packError = Exception('offline');
    final engine = await engineWith(fake);

    expect(fake.packEnsures, 1);
    expect(engine.finals.single.translation, 'Hello');
  });

  test('reading-mode backfill runs even when the live mode is source',
      () async {
    kSettings.subtitleMode = SubtitleMode.source;
    kSettings.readingMode = SubtitleMode.bilingual;
    final fake = FakeTranslations({'你好': 'Hello'});
    final engine = AsrService(translations: fake);
    engine.finals.add(FinalSegment(0, raw: '你好')
      ..text = '你好'
      ..converted = true);

    await engine.backfillTranslations(reading: true);

    expect(fake.calls, ['你好']);
  });

  test('backfill skips ensurePacks when nothing is missing', () async {
    kSettings.subtitleMode = SubtitleMode.bilingual;
    final fake = FakeTranslations();
    final engine = AsrService(translations: fake);
    engine.finals.add(FinalSegment(0, raw: '你好')
      ..text = '你好'
      ..converted = true
      ..translation = 'Hello');

    await engine.backfillTranslations();

    expect(fake.packEnsures, 0);
    expect(fake.calls, isEmpty);
    engine.dispose();
  });

  test('reading backfill stops immediately when readingMode switches to source',
      () async {
    kSettings.readingMode = SubtitleMode.bilingual;
    final fake = FakeTranslations({'a': 'A', 'b': 'B'});
    fake.onTranslate = (_) => kSettings.readingMode = SubtitleMode.source;
    final engine = AsrService(translations: fake);
    engine.finals.addAll([
      FinalSegment(0, raw: 'a')
        ..text = 'a'
        ..converted = true,
      FinalSegment(1, raw: 'b')
        ..text = 'b'
        ..converted = true,
    ]);

    await engine.backfillTranslations(reading: true);

    expect(fake.calls, ['a']);
    engine.dispose();
  });

  test('backfill reports progress over the missing set', () async {
    kSettings.subtitleMode = SubtitleMode.bilingual;
    final fake = FakeTranslations({'一': 'one', '二': 'two'});
    final engine = AsrService(translations: fake);
    for (var i = 0; i < 3; i++) {
      engine.finals.add(FinalSegment(i, raw: 'text$i')
        ..text = 'text$i'
        ..converted = true);
    }
    engine.finals[2].translation = 'three'; // already done — not counted
    final progress = <(int, int)>[];
    await engine.backfillTranslations(
        onProgress: (done, total) => progress.add((done, total)));

    expect(progress, [(1, 2), (2, 2)]);
  });

  test('target mapping: zh/yue subtitle into English, en into Chinese', () {
    expect(TranslationService.targetFor('zh'), 'en');
    expect(TranslationService.targetFor('yue'), 'en');
    expect(TranslationService.targetFor('en'), 'zh');
    expect(TranslationService.targetsChinese('en'), isTrue);
    expect(TranslationService.targetsChinese('zh'), isFalse);
    expect(TranslationService.sourceTag('yue'), 'zh');
  });

  group('SubtitleScheduler', () {
    test('debounces draft translation and clears on empty/reset', () async {
      kSettings.subtitleMode = SubtitleMode.bilingual;
      kSettings.chineseScript = 'simplified';
      final fake = FakeTranslations({'你好': 'Hello'});
      var draftRaw = '';
      var changes = 0;
      final scheduler = SubtitleScheduler(
        translations: fake,
        finals: [],
        language: () => 'zh',
        draftRaw: () => draftRaw,
        isDisposed: () => false,
        onChanged: () => changes++,
        draftDebounce: const Duration(milliseconds: 20),
      );

      draftRaw = '你';
      scheduler.onDraftChanged(draftRaw);
      draftRaw = '你好';
      scheduler.onDraftChanged(draftRaw);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(fake.calls, ['你好']);
      expect(scheduler.draftTranslation, 'Hello');
      expect(scheduler.draftTranslating, isFalse);
      expect(changes, greaterThan(0));

      draftRaw = '';
      scheduler.onDraftChanged('');
      expect(scheduler.draftTranslation, '');

      scheduler.dispose();
    });

    test('convertMissingDisplays and reconvertDisplays update display forms',
        () async {
      kSettings.chineseScript = 'simplified';
      final seg = FinalSegment(0, raw: 'hi')..translation = '你好';
      final scheduler = SubtitleScheduler(
        translations: FakeTranslations(),
        finals: [seg],
        language: () => 'en',
        draftRaw: () => '',
        isDisposed: () => false,
        onChanged: () {},
      );

      await scheduler.convertMissingDisplays();
      expect(seg.translationDisplay, '你好');

      scheduler.draftTranslation = 'stale';
      await scheduler.reconvertDisplays();
      expect(seg.translationDisplay, '你好');
      expect(scheduler.draftTranslation, '');
      scheduler.dispose();
    });
  });
}
