import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh'),
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
  ];

  /// No description provided for @modelNameParaformerZh.
  ///
  /// In zh_Hant, this message translates to:
  /// **'Paraformer 中文'**
  String get modelNameParaformerZh;

  /// No description provided for @modelNameFunasrNano.
  ///
  /// In zh_Hant, this message translates to:
  /// **'Fun-ASR-Nano'**
  String get modelNameFunasrNano;

  /// No description provided for @modelNameWenetYue.
  ///
  /// In zh_Hant, this message translates to:
  /// **'WSYue Conformer'**
  String get modelNameWenetYue;

  /// No description provided for @modelNameParakeetV2.
  ///
  /// In zh_Hant, this message translates to:
  /// **'Parakeet TDT Ultra'**
  String get modelNameParakeetV2;

  /// No description provided for @modelNameMoonshineV2En.
  ///
  /// In zh_Hant, this message translates to:
  /// **'Moonshine v2 英文'**
  String get modelNameMoonshineV2En;

  /// No description provided for @modelNamePunct.
  ///
  /// In zh_Hant, this message translates to:
  /// **'標點模型'**
  String get modelNamePunct;

  /// No description provided for @modelNameDraftZh.
  ///
  /// In zh_Hant, this message translates to:
  /// **'草稿 zipformer 2025'**
  String get modelNameDraftZh;

  /// No description provided for @modelNameDraftEn.
  ///
  /// In zh_Hant, this message translates to:
  /// **'草稿 X-ASR'**
  String get modelNameDraftEn;

  /// No description provided for @punctShort.
  ///
  /// In zh_Hant, this message translates to:
  /// **'標點'**
  String get punctShort;

  /// No description provided for @punctCardHint.
  ///
  /// In zh_Hant, this message translates to:
  /// **'自動為辨識結果加標點；自帶標點的模型不需要。'**
  String get punctCardHint;

  /// No description provided for @draftCardHint.
  ///
  /// In zh_Hant, this message translates to:
  /// **'錄音時即時顯示預覽文字，稍後由主模型修正。'**
  String get draftCardHint;

  /// No description provided for @appTitle.
  ///
  /// In zh_Hant, this message translates to:
  /// **'Voloc'**
  String get appTitle;

  /// No description provided for @historyTitle.
  ///
  /// In zh_Hant, this message translates to:
  /// **'對話記錄'**
  String get historyTitle;

  /// No description provided for @newConversation.
  ///
  /// In zh_Hant, this message translates to:
  /// **'新增對話'**
  String get newConversation;

  /// No description provided for @newConversationTitle.
  ///
  /// In zh_Hant, this message translates to:
  /// **'新對話'**
  String get newConversationTitle;

  /// No description provided for @search.
  ///
  /// In zh_Hant, this message translates to:
  /// **'搜尋'**
  String get search;

  /// No description provided for @searchHint.
  ///
  /// In zh_Hant, this message translates to:
  /// **'搜尋對話'**
  String get searchHint;

  /// No description provided for @select.
  ///
  /// In zh_Hant, this message translates to:
  /// **'選取'**
  String get select;

  /// No description provided for @settings.
  ///
  /// In zh_Hant, this message translates to:
  /// **'設定'**
  String get settings;

  /// No description provided for @share.
  ///
  /// In zh_Hant, this message translates to:
  /// **'分享'**
  String get share;

  /// No description provided for @export.
  ///
  /// In zh_Hant, this message translates to:
  /// **'匯出'**
  String get export;

  /// No description provided for @exportPlainText.
  ///
  /// In zh_Hant, this message translates to:
  /// **'純文字（.txt）'**
  String get exportPlainText;

  /// No description provided for @exportTimedText.
  ///
  /// In zh_Hant, this message translates to:
  /// **'時間標記文字（.txt）'**
  String get exportTimedText;

  /// No description provided for @exportAudio.
  ///
  /// In zh_Hant, this message translates to:
  /// **'音訊（.aac）'**
  String get exportAudio;

  /// No description provided for @audioSaveFailed.
  ///
  /// In zh_Hant, this message translates to:
  /// **'無法儲存錄音音訊'**
  String get audioSaveFailed;

  /// No description provided for @delete.
  ///
  /// In zh_Hant, this message translates to:
  /// **'刪除'**
  String get delete;

  /// No description provided for @cancel.
  ///
  /// In zh_Hant, this message translates to:
  /// **'取消'**
  String get cancel;

  /// No description provided for @save.
  ///
  /// In zh_Hant, this message translates to:
  /// **'儲存'**
  String get save;

  /// No description provided for @rename.
  ///
  /// In zh_Hant, this message translates to:
  /// **'重新命名'**
  String get rename;

  /// No description provided for @more.
  ///
  /// In zh_Hant, this message translates to:
  /// **'更多'**
  String get more;

  /// No description provided for @exitSelection.
  ///
  /// In zh_Hant, this message translates to:
  /// **'退出多選'**
  String get exitSelection;

  /// No description provided for @selectedCount.
  ///
  /// In zh_Hant, this message translates to:
  /// **'已選 {n}'**
  String selectedCount(int n);

  /// No description provided for @selectAll.
  ///
  /// In zh_Hant, this message translates to:
  /// **'全選'**
  String get selectAll;

  /// No description provided for @deselectAll.
  ///
  /// In zh_Hant, this message translates to:
  /// **'取消全選'**
  String get deselectAll;

  /// No description provided for @sharedCount.
  ///
  /// In zh_Hant, this message translates to:
  /// **'{n} 個對話'**
  String sharedCount(int n);

  /// No description provided for @deleteOneTitle.
  ///
  /// In zh_Hant, this message translates to:
  /// **'刪除這次對話？'**
  String get deleteOneTitle;

  /// No description provided for @deleteOneBody.
  ///
  /// In zh_Hant, this message translates to:
  /// **'「{title}」將從裝置移除，無法復原。'**
  String deleteOneBody(String title);

  /// No description provided for @deleteManyTitle.
  ///
  /// In zh_Hant, this message translates to:
  /// **'刪除 {n} 個對話？'**
  String deleteManyTitle(int n);

  /// No description provided for @deleteManyBody.
  ///
  /// In zh_Hant, this message translates to:
  /// **'將從裝置移除，無法復原。'**
  String get deleteManyBody;

  /// No description provided for @today.
  ///
  /// In zh_Hant, this message translates to:
  /// **'今天'**
  String get today;

  /// No description provided for @yesterday.
  ///
  /// In zh_Hant, this message translates to:
  /// **'昨天'**
  String get yesterday;

  /// No description provided for @thisWeek.
  ///
  /// In zh_Hant, this message translates to:
  /// **'本週'**
  String get thisWeek;

  /// No description provided for @earlier.
  ///
  /// In zh_Hant, this message translates to:
  /// **'更早'**
  String get earlier;

  /// No description provided for @todayAt.
  ///
  /// In zh_Hant, this message translates to:
  /// **'今天 {time}'**
  String todayAt(String time);

  /// No description provided for @yesterdayAt.
  ///
  /// In zh_Hant, this message translates to:
  /// **'昨天 {time}'**
  String yesterdayAt(String time);

  /// No description provided for @emptyHistory.
  ///
  /// In zh_Hant, this message translates to:
  /// **'還沒有對話紀錄'**
  String get emptyHistory;

  /// No description provided for @emptyHistoryHint.
  ///
  /// In zh_Hant, this message translates to:
  /// **'按右下角「新增對話」開始'**
  String get emptyHistoryHint;

  /// No description provided for @searchNoMatch.
  ///
  /// In zh_Hant, this message translates to:
  /// **'找不到符合「{query}」的對話'**
  String searchNoMatch(String query);

  /// No description provided for @entryMeta.
  ///
  /// In zh_Hant, this message translates to:
  /// **'{chars} 字 · {date}'**
  String entryMeta(int chars, String date);

  /// No description provided for @docHint.
  ///
  /// In zh_Hant, this message translates to:
  /// **'直接輸入，或按麥克風開始'**
  String get docHint;

  /// No description provided for @initFailed.
  ///
  /// In zh_Hant, this message translates to:
  /// **'初始化失敗：{error}'**
  String initFailed(String error);

  /// No description provided for @exitAndSaveTitle.
  ///
  /// In zh_Hant, this message translates to:
  /// **'結束並儲存？'**
  String get exitAndSaveTitle;

  /// No description provided for @exitAndSaveBody.
  ///
  /// In zh_Hant, this message translates to:
  /// **'停止錄音並返回，語音辨識將繼續在背景處理。'**
  String get exitAndSaveBody;

  /// No description provided for @keepRecording.
  ///
  /// In zh_Hant, this message translates to:
  /// **'繼續錄音'**
  String get keepRecording;

  /// No description provided for @exitAndSave.
  ///
  /// In zh_Hant, this message translates to:
  /// **'結束並儲存'**
  String get exitAndSave;

  /// No description provided for @jumpToLatest.
  ///
  /// In zh_Hant, this message translates to:
  /// **'跳到最新'**
  String get jumpToLatest;

  /// No description provided for @sessionLanguageTooltip.
  ///
  /// In zh_Hant, this message translates to:
  /// **'本次對話的轉錄語言'**
  String get sessionLanguageTooltip;

  /// No description provided for @sessionLanguage.
  ///
  /// In zh_Hant, this message translates to:
  /// **'轉錄語言（本次對話）'**
  String get sessionLanguage;

  /// No description provided for @sessionScript.
  ///
  /// In zh_Hant, this message translates to:
  /// **'輸出文字（本次對話）'**
  String get sessionScript;

  /// No description provided for @scriptEnglishTitle.
  ///
  /// In zh_Hant, this message translates to:
  /// **'英文'**
  String get scriptEnglishTitle;

  /// No description provided for @scriptEnglishSubtitle.
  ///
  /// In zh_Hant, this message translates to:
  /// **'English 模型輸出，無需轉換'**
  String get scriptEnglishSubtitle;

  /// No description provided for @scriptSimplified.
  ///
  /// In zh_Hant, this message translates to:
  /// **'簡體（模型原文）'**
  String get scriptSimplified;

  /// No description provided for @scriptTraditional.
  ///
  /// In zh_Hant, this message translates to:
  /// **'繁體（OpenCC 轉換）'**
  String get scriptTraditional;

  /// No description provided for @sessionOnlyHint.
  ///
  /// In zh_Hant, this message translates to:
  /// **'僅套用於本次對話；長期預設請到設定修改。'**
  String get sessionOnlyHint;

  /// No description provided for @scriptShortTraditional.
  ///
  /// In zh_Hant, this message translates to:
  /// **'繁'**
  String get scriptShortTraditional;

  /// No description provided for @scriptShortSimplified.
  ///
  /// In zh_Hant, this message translates to:
  /// **'簡'**
  String get scriptShortSimplified;

  /// No description provided for @transcriptLanguage.
  ///
  /// In zh_Hant, this message translates to:
  /// **'轉錄語言'**
  String get transcriptLanguage;

  /// No description provided for @outputScript.
  ///
  /// In zh_Hant, this message translates to:
  /// **'輸出文字'**
  String get outputScript;

  /// No description provided for @modelHint.
  ///
  /// In zh_Hant, this message translates to:
  /// **'此語言目前使用內建模型，可於設定下載「{model}」更準確'**
  String modelHint(String model);

  /// No description provided for @startRecording.
  ///
  /// In zh_Hant, this message translates to:
  /// **'開始錄音'**
  String get startRecording;

  /// No description provided for @langZhShort.
  ///
  /// In zh_Hant, this message translates to:
  /// **'中'**
  String get langZhShort;

  /// No description provided for @langYueShort.
  ///
  /// In zh_Hant, this message translates to:
  /// **'粵'**
  String get langYueShort;

  /// No description provided for @langZh.
  ///
  /// In zh_Hant, this message translates to:
  /// **'中文（普通話）'**
  String get langZh;

  /// No description provided for @langYue.
  ///
  /// In zh_Hant, this message translates to:
  /// **'粵語'**
  String get langYue;

  /// No description provided for @langEn.
  ///
  /// In zh_Hant, this message translates to:
  /// **'English'**
  String get langEn;

  /// No description provided for @downloading.
  ///
  /// In zh_Hant, this message translates to:
  /// **'下載中 {a} / {b}'**
  String downloading(String a, String b);

  /// No description provided for @downloaded.
  ///
  /// In zh_Hant, this message translates to:
  /// **'已下載'**
  String get downloaded;

  /// No description provided for @notDownloaded.
  ///
  /// In zh_Hant, this message translates to:
  /// **'未下載'**
  String get notDownloaded;

  /// No description provided for @deleteModelTooltip.
  ///
  /// In zh_Hant, this message translates to:
  /// **'刪除模型'**
  String get deleteModelTooltip;

  /// No description provided for @downloadModelTooltip.
  ///
  /// In zh_Hant, this message translates to:
  /// **'下載模型'**
  String get downloadModelTooltip;

  /// No description provided for @deleteModelTitle.
  ///
  /// In zh_Hant, this message translates to:
  /// **'刪除{model}？'**
  String deleteModelTitle(String model);

  /// No description provided for @deleteModelBody.
  ///
  /// In zh_Hant, this message translates to:
  /// **'將釋放 {size} 儲存空間，之後會自動改用內建模型。'**
  String deleteModelBody(String size);

  /// No description provided for @defaultTranscriptLanguage.
  ///
  /// In zh_Hant, this message translates to:
  /// **'預設轉錄語言'**
  String get defaultTranscriptLanguage;

  /// No description provided for @modelsSection.
  ///
  /// In zh_Hant, this message translates to:
  /// **'模型'**
  String get modelsSection;

  /// No description provided for @modelsHint.
  ///
  /// In zh_Hant, this message translates to:
  /// **'每種語言選一個模型；未下載時自動改用其他可用模型。'**
  String get modelsHint;

  /// No description provided for @bundledModel.
  ///
  /// In zh_Hant, this message translates to:
  /// **'內建模型'**
  String get bundledModel;

  /// No description provided for @noDownloadNeeded.
  ///
  /// In zh_Hant, this message translates to:
  /// **'無需下載'**
  String get noDownloadNeeded;

  /// No description provided for @appearance.
  ///
  /// In zh_Hant, this message translates to:
  /// **'外觀'**
  String get appearance;

  /// No description provided for @themeSystem.
  ///
  /// In zh_Hant, this message translates to:
  /// **'系統'**
  String get themeSystem;

  /// No description provided for @themeLight.
  ///
  /// In zh_Hant, this message translates to:
  /// **'淺色'**
  String get themeLight;

  /// No description provided for @themeDark.
  ///
  /// In zh_Hant, this message translates to:
  /// **'深色'**
  String get themeDark;

  /// No description provided for @language.
  ///
  /// In zh_Hant, this message translates to:
  /// **'語言'**
  String get language;

  /// No description provided for @localeSystem.
  ///
  /// In zh_Hant, this message translates to:
  /// **'系統預設'**
  String get localeSystem;

  /// No description provided for @localeZhHant.
  ///
  /// In zh_Hant, this message translates to:
  /// **'繁體中文'**
  String get localeZhHant;

  /// No description provided for @localeZhHans.
  ///
  /// In zh_Hant, this message translates to:
  /// **'简体中文'**
  String get localeZhHans;

  /// No description provided for @localeEn.
  ///
  /// In zh_Hant, this message translates to:
  /// **'English'**
  String get localeEn;

  /// No description provided for @welcomeTitle.
  ///
  /// In zh_Hant, this message translates to:
  /// **'歡迎使用 Voloc'**
  String get welcomeTitle;

  /// No description provided for @welcomeBody.
  ///
  /// In zh_Hant, this message translates to:
  /// **'選擇會用的語言下載對應模型；也可以略過，直接用內建模型開始。'**
  String get welcomeBody;

  /// No description provided for @recommended.
  ///
  /// In zh_Hant, this message translates to:
  /// **'建議：{model}（{size}）'**
  String recommended(String model, String size);

  /// No description provided for @langModelsSection.
  ///
  /// In zh_Hant, this message translates to:
  /// **'{lang}模型'**
  String langModelsSection(String lang);

  /// No description provided for @bundledModelNoDownload.
  ///
  /// In zh_Hant, this message translates to:
  /// **'內建模型（不下載）'**
  String get bundledModelNoDownload;

  /// No description provided for @recommendedShort.
  ///
  /// In zh_Hant, this message translates to:
  /// **'建議'**
  String get recommendedShort;

  /// No description provided for @willDownload.
  ///
  /// In zh_Hant, this message translates to:
  /// **'將下載：{models}（{size}）'**
  String willDownload(String models, String size);

  /// No description provided for @punctHint.
  ///
  /// In zh_Hant, this message translates to:
  /// **'標點模型用於自動加標點（自帶標點的模型不需要）；草稿模型提供錄音即時預覽。'**
  String get punctHint;

  /// No description provided for @getStarted.
  ///
  /// In zh_Hant, this message translates to:
  /// **'開始使用'**
  String get getStarted;

  /// No description provided for @downloadAndStart.
  ///
  /// In zh_Hant, this message translates to:
  /// **'下載並開始（{size}）'**
  String downloadAndStart(String size);

  /// No description provided for @skipUseBundled.
  ///
  /// In zh_Hant, this message translates to:
  /// **'略過，先用內建模型'**
  String get skipUseBundled;

  /// No description provided for @none.
  ///
  /// In zh_Hant, this message translates to:
  /// **'（無）'**
  String get none;

  /// No description provided for @uiLanguage.
  ///
  /// In zh_Hant, this message translates to:
  /// **'介面語言'**
  String get uiLanguage;

  /// No description provided for @downloadFailed.
  ///
  /// In zh_Hant, this message translates to:
  /// **'下載失敗：{error}'**
  String downloadFailed(String error);

  /// No description provided for @retry.
  ///
  /// In zh_Hant, this message translates to:
  /// **'重試'**
  String get retry;

  /// No description provided for @skipForNow.
  ///
  /// In zh_Hant, this message translates to:
  /// **'先略過，稍後可於設定下載'**
  String get skipForNow;

  /// No description provided for @languagesAndModels.
  ///
  /// In zh_Hant, this message translates to:
  /// **'語言與模型'**
  String get languagesAndModels;

  /// No description provided for @conversationQueued.
  ///
  /// In zh_Hant, this message translates to:
  /// **'等待處理'**
  String get conversationQueued;

  /// No description provided for @conversationProcessing.
  ///
  /// In zh_Hant, this message translates to:
  /// **'處理中'**
  String get conversationProcessing;

  /// No description provided for @conversationRecording.
  ///
  /// In zh_Hant, this message translates to:
  /// **'錄音中'**
  String get conversationRecording;

  /// No description provided for @conversationFailed.
  ///
  /// In zh_Hant, this message translates to:
  /// **'處理失敗'**
  String get conversationFailed;

  /// No description provided for @preparingExport.
  ///
  /// In zh_Hant, this message translates to:
  /// **'正在準備音訊匯出…'**
  String get preparingExport;

  /// No description provided for @exportFailed.
  ///
  /// In zh_Hant, this message translates to:
  /// **'無法匯出音訊'**
  String get exportFailed;

  /// No description provided for @modelInUse.
  ///
  /// In zh_Hant, this message translates to:
  /// **'模型使用中'**
  String get modelInUse;

  /// No description provided for @conversationSaveFailed.
  ///
  /// In zh_Hant, this message translates to:
  /// **'無法儲存對話，請重試'**
  String get conversationSaveFailed;

  /// No description provided for @subtitleModeTitle.
  ///
  /// In zh_Hant, this message translates to:
  /// **'翻譯顯示'**
  String get subtitleModeTitle;

  /// No description provided for @subtitleModeSource.
  ///
  /// In zh_Hant, this message translates to:
  /// **'只要原文'**
  String get subtitleModeSource;

  /// No description provided for @subtitleModeBilingual.
  ///
  /// In zh_Hant, this message translates to:
  /// **'雙語對照'**
  String get subtitleModeBilingual;

  /// No description provided for @subtitleModeTranslation.
  ///
  /// In zh_Hant, this message translates to:
  /// **'只要譯文'**
  String get subtitleModeTranslation;

  /// No description provided for @subtitleAttribution.
  ///
  /// In zh_Hant, this message translates to:
  /// **'由 Google 地端翻譯技術提供'**
  String get subtitleAttribution;

  /// No description provided for @subtitleScriptTitle.
  ///
  /// In zh_Hant, this message translates to:
  /// **'繁簡'**
  String get subtitleScriptTitle;

  /// No description provided for @subtitleScriptTraditional.
  ///
  /// In zh_Hant, this message translates to:
  /// **'繁體'**
  String get subtitleScriptTraditional;

  /// No description provided for @subtitleScriptSimplified.
  ///
  /// In zh_Hant, this message translates to:
  /// **'簡體'**
  String get subtitleScriptSimplified;

  /// No description provided for @subtitlePackDownloading.
  ///
  /// In zh_Hant, this message translates to:
  /// **'正在下載翻譯語言包…'**
  String get subtitlePackDownloading;

  /// No description provided for @subtitlePackFailed.
  ///
  /// In zh_Hant, this message translates to:
  /// **'翻譯語言包下載失敗，請檢查網路'**
  String get subtitlePackFailed;

  /// No description provided for @subtitlePacksTitle.
  ///
  /// In zh_Hant, this message translates to:
  /// **'中英翻譯（地端）'**
  String get subtitlePacksTitle;

  /// No description provided for @subtitlePacksHint.
  ///
  /// In zh_Hant, this message translates to:
  /// **'錄音與閱讀時顯示即時翻譯；下載中英語言包（約 60MB）'**
  String get subtitlePacksHint;

  /// No description provided for @editTooltip.
  ///
  /// In zh_Hant, this message translates to:
  /// **'編輯'**
  String get editTooltip;

  /// No description provided for @readingTooltip.
  ///
  /// In zh_Hant, this message translates to:
  /// **'回到閱讀'**
  String get readingTooltip;

  /// No description provided for @subtitleSection.
  ///
  /// In zh_Hant, this message translates to:
  /// **'翻譯'**
  String get subtitleSection;

  /// No description provided for @defaultOutputScript.
  ///
  /// In zh_Hant, this message translates to:
  /// **'預設輸出文字'**
  String get defaultOutputScript;

  /// No description provided for @subtitleLiveTitle.
  ///
  /// In zh_Hant, this message translates to:
  /// **'錄音'**
  String get subtitleLiveTitle;

  /// No description provided for @subtitleReadingTitle.
  ///
  /// In zh_Hant, this message translates to:
  /// **'閱讀'**
  String get subtitleReadingTitle;

  /// No description provided for @remoteSection.
  ///
  /// In zh_Hant, this message translates to:
  /// **'區網電腦'**
  String get remoteSection;

  /// No description provided for @remoteHostLabel.
  ///
  /// In zh_Hant, this message translates to:
  /// **'電腦 IP'**
  String get remoteHostLabel;

  /// No description provided for @remotePortLabel.
  ///
  /// In zh_Hant, this message translates to:
  /// **'連接埠'**
  String get remotePortLabel;

  /// No description provided for @remoteTokenLabel.
  ///
  /// In zh_Hant, this message translates to:
  /// **'配對碼'**
  String get remoteTokenLabel;

  /// No description provided for @remoteTestAction.
  ///
  /// In zh_Hant, this message translates to:
  /// **'測試連線'**
  String get remoteTestAction;

  /// No description provided for @remoteTestOk.
  ///
  /// In zh_Hant, this message translates to:
  /// **'已連線'**
  String get remoteTestOk;

  /// No description provided for @remoteTestFail.
  ///
  /// In zh_Hant, this message translates to:
  /// **'連不上 — 請確認 IP 與伺服器已啟動'**
  String get remoteTestFail;

  /// No description provided for @remoteModelName.
  ///
  /// In zh_Hant, this message translates to:
  /// **'電腦模型'**
  String get remoteModelName;

  /// No description provided for @remoteModelHint.
  ///
  /// In zh_Hant, this message translates to:
  /// **'精修與預覽交給電腦；連不上自動退回手機'**
  String get remoteModelHint;

  /// No description provided for @remoteHint.
  ///
  /// In zh_Hant, this message translates to:
  /// **'在電腦啟動 Voloc 遠端伺服器後，填入 IP、連接埠與配對碼。'**
  String get remoteHint;

  /// No description provided for @remoteFallbackAsr.
  ///
  /// In zh_Hant, this message translates to:
  /// **'電腦連線中斷，改用手機本地模型'**
  String get remoteFallbackAsr;

  /// No description provided for @remoteFallbackTranslate.
  ///
  /// In zh_Hant, this message translates to:
  /// **'翻譯改用離線引擎'**
  String get remoteFallbackTranslate;

  /// No description provided for @remoteFallbackStream.
  ///
  /// In zh_Hant, this message translates to:
  /// **'預覽改用手機本地草稿'**
  String get remoteFallbackStream;

  /// No description provided for @remoteConnectAction.
  ///
  /// In zh_Hant, this message translates to:
  /// **'儲存並連線'**
  String get remoteConnectAction;

  /// No description provided for @localModelName.
  ///
  /// In zh_Hant, this message translates to:
  /// **'手機模型'**
  String get localModelName;

  /// No description provided for @remoteTesting.
  ///
  /// In zh_Hant, this message translates to:
  /// **'連線中…'**
  String get remoteTesting;

  /// No description provided for @fallbackLanguageTitle.
  ///
  /// In zh_Hant, this message translates to:
  /// **'離線備援語言'**
  String get fallbackLanguageTitle;

  /// No description provided for @fallbackLanguageHint.
  ///
  /// In zh_Hant, this message translates to:
  /// **'電腦模型自動辨識多語；離線退回手機或翻譯時使用此語言'**
  String get fallbackLanguageHint;

  /// No description provided for @chineseScriptTitle.
  ///
  /// In zh_Hant, this message translates to:
  /// **'中文繁簡'**
  String get chineseScriptTitle;

  /// No description provided for @loadingModel.
  ///
  /// In zh_Hant, this message translates to:
  /// **'正在載入模型…'**
  String get loadingModel;

  /// No description provided for @draftDownloadFailed.
  ///
  /// In zh_Hant, this message translates to:
  /// **'草稿模型下載失敗，請檢查網路後重試'**
  String get draftDownloadFailed;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when language+script codes are specified.
  switch (locale.languageCode) {
    case 'zh':
      {
        switch (locale.scriptCode) {
          case 'Hans':
            return AppLocalizationsZhHans();
          case 'Hant':
            return AppLocalizationsZhHant();
        }
        break;
      }
  }

  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
