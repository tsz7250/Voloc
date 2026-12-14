// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get modelNameParaformerZh => 'Paraformer Chinese';

  @override
  String get modelNameFunasrNano => 'Fun-ASR-Nano';

  @override
  String get modelNameWenetYue => 'WSYue Conformer';

  @override
  String get modelNameParakeetV2 => 'Parakeet TDT Ultra';

  @override
  String get modelNameMoonshineV2En => 'Moonshine v2 English';

  @override
  String get modelNamePunct => 'Punctuation model';

  @override
  String get modelNameDraftZh => 'Draft zipformer 2025';

  @override
  String get modelNameDraftEn => 'Draft X-ASR';

  @override
  String get punctShort => 'punctuation';

  @override
  String get punctCardHint =>
      'Adds punctuation to results automatically; not needed for models with built-in punctuation.';

  @override
  String get draftCardHint =>
      'Shows a live preview while recording; the main model refines it afterward.';

  @override
  String get appTitle => 'Voloc';

  @override
  String get historyTitle => 'Conversations';

  @override
  String get newConversation => 'New conversation';

  @override
  String get newConversationTitle => 'New conversation';

  @override
  String get search => 'Search';

  @override
  String get searchHint => 'Search conversations';

  @override
  String get select => 'Select';

  @override
  String get settings => 'Settings';

  @override
  String get share => 'Share';

  @override
  String get export => 'Export';

  @override
  String get exportPlainText => 'Plain text (.txt)';

  @override
  String get exportTimedText => 'Timestamped text (.txt)';

  @override
  String get exportAudio => 'Audio (.aac)';

  @override
  String get audioSaveFailed => 'Couldn\'t save the audio recording';

  @override
  String get delete => 'Delete';

  @override
  String get cancel => 'Cancel';

  @override
  String get save => 'Save';

  @override
  String get rename => 'Rename';

  @override
  String get more => 'More';

  @override
  String get exitSelection => 'Exit selection';

  @override
  String selectedCount(int n) {
    return 'Selected $n';
  }

  @override
  String get selectAll => 'Select all';

  @override
  String get deselectAll => 'Deselect all';

  @override
  String sharedCount(int n) {
    return '$n conversations';
  }

  @override
  String get deleteOneTitle => 'Delete this conversation?';

  @override
  String deleteOneBody(String title) {
    return '\"$title\" will be removed from this device. This cannot be undone.';
  }

  @override
  String deleteManyTitle(int n) {
    return 'Delete $n conversations?';
  }

  @override
  String get deleteManyBody =>
      'They will be removed from this device. This cannot be undone.';

  @override
  String get today => 'Today';

  @override
  String get yesterday => 'Yesterday';

  @override
  String get thisWeek => 'This week';

  @override
  String get earlier => 'Earlier';

  @override
  String todayAt(String time) {
    return 'Today $time';
  }

  @override
  String yesterdayAt(String time) {
    return 'Yesterday $time';
  }

  @override
  String get emptyHistory => 'No conversations yet';

  @override
  String get emptyHistoryHint =>
      'Tap \"New conversation\" at the bottom right to start';

  @override
  String searchNoMatch(String query) {
    return 'No conversations matching \"$query\"';
  }

  @override
  String entryMeta(int chars, String date) {
    return '$chars chars · $date';
  }

  @override
  String get docHint => 'Type here, or tap the mic to start';

  @override
  String initFailed(String error) {
    return 'Initialization failed: $error';
  }

  @override
  String get exitAndSaveTitle => 'Finish and save?';

  @override
  String get exitAndSaveBody =>
      'Stop recording and return. Transcription will continue in the background.';

  @override
  String get keepRecording => 'Keep recording';

  @override
  String get exitAndSave => 'Finish and save';

  @override
  String get jumpToLatest => 'Jump to latest';

  @override
  String get sessionLanguageTooltip => 'Language for this conversation';

  @override
  String get sessionLanguage => 'Transcript language (this conversation)';

  @override
  String get sessionScript => 'Output script (this conversation)';

  @override
  String get scriptEnglishTitle => 'English';

  @override
  String get scriptEnglishSubtitle =>
      'English model output, no conversion needed';

  @override
  String get scriptSimplified => 'Simplified (model output)';

  @override
  String get scriptTraditional => 'Traditional (OpenCC conversion)';

  @override
  String get sessionOnlyHint =>
      'Applies to this conversation only; change the default in Settings.';

  @override
  String get scriptShortTraditional => 'T';

  @override
  String get scriptShortSimplified => 'S';

  @override
  String get transcriptLanguage => 'Transcript language';

  @override
  String get outputScript => 'Output script';

  @override
  String modelHint(String model) {
    return 'This language currently uses the bundled model; download \"$model\" in Settings for better accuracy';
  }

  @override
  String get startRecording => 'Start recording';

  @override
  String get langZhShort => 'ZH';

  @override
  String get langYueShort => 'YUE';

  @override
  String get langZh => 'Chinese (Mandarin)';

  @override
  String get langYue => 'Cantonese';

  @override
  String get langEn => 'English';

  @override
  String downloading(String a, String b) {
    return 'Downloading $a / $b';
  }

  @override
  String get downloaded => 'Downloaded';

  @override
  String get notDownloaded => 'Not downloaded';

  @override
  String get deleteModelTooltip => 'Delete model';

  @override
  String get downloadModelTooltip => 'Download model';

  @override
  String deleteModelTitle(String model) {
    return 'Delete $model?';
  }

  @override
  String deleteModelBody(String size) {
    return 'This will free $size of storage; the bundled model is used afterwards.';
  }

  @override
  String get defaultTranscriptLanguage => 'Default transcript language';

  @override
  String get modelsSection => 'Models';

  @override
  String get modelsHint =>
      'Pick one model per language; falls back to other available models when not downloaded.';

  @override
  String get bundledModel => 'Bundled model';

  @override
  String get noDownloadNeeded => 'No download needed';

  @override
  String get appearance => 'Appearance';

  @override
  String get themeSystem => 'System';

  @override
  String get themeLight => 'Light';

  @override
  String get themeDark => 'Dark';

  @override
  String get language => 'Language';

  @override
  String get localeSystem => 'System default';

  @override
  String get localeZhHant => '繁體中文';

  @override
  String get localeZhHans => '简体中文';

  @override
  String get localeEn => 'English';

  @override
  String get welcomeTitle => 'Welcome to Voloc';

  @override
  String get welcomeBody =>
      'Pick the languages you use to download matching models; or skip and start with the bundled models.';

  @override
  String recommended(String model, String size) {
    return 'Recommended: $model ($size)';
  }

  @override
  String langModelsSection(String lang) {
    return '$lang models';
  }

  @override
  String get bundledModelNoDownload => 'Bundled model (no download)';

  @override
  String get recommendedShort => 'Recommended';

  @override
  String willDownload(String models, String size) {
    return 'Will download: $models ($size)';
  }

  @override
  String get punctHint =>
      'The punctuation model adds punctuation automatically (not needed for models with built-in punctuation); draft models provide a live preview while recording.';

  @override
  String get getStarted => 'Get started';

  @override
  String downloadAndStart(String size) {
    return 'Download and start ($size)';
  }

  @override
  String get skipUseBundled => 'Skip and use bundled models';

  @override
  String get none => '(none)';

  @override
  String get uiLanguage => 'App language';

  @override
  String downloadFailed(String error) {
    return 'Download failed: $error';
  }

  @override
  String get retry => 'Retry';

  @override
  String get skipForNow => 'Skip for now; download later in Settings';

  @override
  String get languagesAndModels => 'Languages & models';

  @override
  String get conversationQueued => 'Waiting to process';

  @override
  String get conversationProcessing => 'Processing';

  @override
  String get conversationRecording => 'Recording';

  @override
  String get conversationFailed => 'Processing failed';

  @override
  String get preparingExport => 'Preparing audio export…';

  @override
  String get exportFailed => 'Could not export audio';

  @override
  String get modelInUse => 'Model is in use';

  @override
  String get conversationSaveFailed => 'Could not save the conversation';

  @override
  String get subtitleModeTitle => 'Translation display';

  @override
  String get subtitleModeSource => 'Source only';

  @override
  String get subtitleModeBilingual => 'Bilingual';

  @override
  String get subtitleModeTranslation => 'Translation only';

  @override
  String get subtitleAttribution => 'Translation by Google on-device';

  @override
  String get subtitleScriptTitle => 'Script';

  @override
  String get subtitleScriptTraditional => 'Traditional';

  @override
  String get subtitleScriptSimplified => 'Simplified';

  @override
  String get subtitlePackDownloading =>
      'Downloading translation language packs…';

  @override
  String get subtitlePackFailed =>
      'Couldn\'t download the translation language packs';

  @override
  String get subtitlePacksTitle => 'Bilingual translation (on-device)';

  @override
  String get subtitlePacksHint =>
      'Live translation while recording and reading; downloads the en/zh packs (~60MB)';

  @override
  String get editTooltip => 'Edit';

  @override
  String get readingTooltip => 'Back to reading';

  @override
  String get subtitleSection => 'Translations';

  @override
  String get defaultOutputScript => 'Default output script';

  @override
  String get subtitleLiveTitle => 'Recording';

  @override
  String get subtitleReadingTitle => 'Reading';

  @override
  String get remoteSection => 'LAN computer';

  @override
  String get remoteHostLabel => 'Computer IP';

  @override
  String get remotePortLabel => 'Port';

  @override
  String get remoteTokenLabel => 'Pairing code';

  @override
  String get remoteTestAction => 'Test connection';

  @override
  String get remoteTestOk => 'Connected';

  @override
  String get remoteTestFail =>
      'Unreachable — check the IP and that the server is running';

  @override
  String get remoteModelName => 'PC model';

  @override
  String get remoteModelHint =>
      'Refinement and preview run on the PC; falls back to on-device when unreachable';

  @override
  String get remoteHint =>
      'Run the Voloc remote server on your PC, then fill in its IP, port and pairing code.';

  @override
  String get remoteFallbackAsr =>
      'PC unreachable — switched to the on-device model';

  @override
  String get remoteFallbackTranslate =>
      'Translation switched to the offline engine';

  @override
  String get remoteFallbackStream => 'Preview switched to the on-device draft';

  @override
  String get remoteConnectAction => 'Save & connect';

  @override
  String get localModelName => 'Phone model';

  @override
  String get remoteTesting => 'Connecting…';

  @override
  String get fallbackLanguageTitle => 'Offline fallback language';

  @override
  String get fallbackLanguageHint =>
      'PC model auto-detects languages; used for offline fallback and translation direction';

  @override
  String get chineseScriptTitle => 'Chinese script';

  @override
  String get loadingModel => 'Loading model…';

  @override
  String get draftDownloadFailed =>
      'Draft model download failed. Check your connection and retry.';
}
