// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get modelNameParaformerZh => 'Paraformer 中文';

  @override
  String get modelNameFunasrNano => 'Fun-ASR-Nano';

  @override
  String get modelNameWenetYue => 'WSYue Conformer';

  @override
  String get modelNameParakeetV2 => 'Parakeet TDT Ultra';

  @override
  String get modelNameMoonshineV2En => 'Moonshine v2 英文';

  @override
  String get modelNamePunct => '標點模型';

  @override
  String get modelNameDraftZh => '草稿 zipformer 2025';

  @override
  String get modelNameDraftEn => '草稿 X-ASR';

  @override
  String get punctShort => '標點';

  @override
  String get punctCardHint => '自動為辨識結果加標點；自帶標點的模型不需要。';

  @override
  String get draftCardHint => '錄音時即時顯示預覽文字，稍後由主模型修正。';

  @override
  String get appTitle => 'Voloc';

  @override
  String get historyTitle => '對話記錄';

  @override
  String get newConversation => '新增對話';

  @override
  String get newConversationTitle => '新對話';

  @override
  String get search => '搜尋';

  @override
  String get searchHint => '搜尋對話';

  @override
  String get select => '選取';

  @override
  String get settings => '設定';

  @override
  String get share => '分享';

  @override
  String get export => '匯出';

  @override
  String get exportPlainText => '純文字（.txt）';

  @override
  String get exportTimedText => '時間標記文字（.txt）';

  @override
  String get exportAudio => '音訊（.aac）';

  @override
  String get audioSaveFailed => '無法儲存錄音音訊';

  @override
  String get delete => '刪除';

  @override
  String get cancel => '取消';

  @override
  String get save => '儲存';

  @override
  String get rename => '重新命名';

  @override
  String get more => '更多';

  @override
  String get exitSelection => '退出多選';

  @override
  String selectedCount(int n) {
    return '已選 $n';
  }

  @override
  String get selectAll => '全選';

  @override
  String get deselectAll => '取消全選';

  @override
  String sharedCount(int n) {
    return '$n 個對話';
  }

  @override
  String get deleteOneTitle => '刪除這次對話？';

  @override
  String deleteOneBody(String title) {
    return '「$title」將從裝置移除，無法復原。';
  }

  @override
  String deleteManyTitle(int n) {
    return '刪除 $n 個對話？';
  }

  @override
  String get deleteManyBody => '將從裝置移除，無法復原。';

  @override
  String get today => '今天';

  @override
  String get yesterday => '昨天';

  @override
  String get thisWeek => '本週';

  @override
  String get earlier => '更早';

  @override
  String todayAt(String time) {
    return '今天 $time';
  }

  @override
  String yesterdayAt(String time) {
    return '昨天 $time';
  }

  @override
  String get emptyHistory => '還沒有對話紀錄';

  @override
  String get emptyHistoryHint => '按右下角「新增對話」開始';

  @override
  String searchNoMatch(String query) {
    return '找不到符合「$query」的對話';
  }

  @override
  String entryMeta(int chars, String date) {
    return '$chars 字 · $date';
  }

  @override
  String get docHint => '直接輸入，或按麥克風開始';

  @override
  String initFailed(String error) {
    return '初始化失敗：$error';
  }

  @override
  String get exitAndSaveTitle => '結束並儲存？';

  @override
  String get exitAndSaveBody => '停止录音并返回，语音识别将在后台继续处理。';

  @override
  String get keepRecording => '繼續錄音';

  @override
  String get exitAndSave => '結束並儲存';

  @override
  String get jumpToLatest => '跳到最新';

  @override
  String get sessionLanguageTooltip => '本次對話的轉錄語言';

  @override
  String get sessionLanguage => '轉錄語言（本次對話）';

  @override
  String get sessionScript => '輸出文字（本次對話）';

  @override
  String get scriptEnglishTitle => '英文';

  @override
  String get scriptEnglishSubtitle => 'English 模型輸出，無需轉換';

  @override
  String get scriptSimplified => '簡體（模型原文）';

  @override
  String get scriptTraditional => '繁體（OpenCC 轉換）';

  @override
  String get sessionOnlyHint => '僅套用於本次對話；長期預設請到設定修改。';

  @override
  String get scriptShortTraditional => '繁';

  @override
  String get scriptShortSimplified => '簡';

  @override
  String get transcriptLanguage => '轉錄語言';

  @override
  String get outputScript => '輸出文字';

  @override
  String modelHint(String model) {
    return '此語言目前使用內建模型，可於設定下載「$model」更準確';
  }

  @override
  String get startRecording => '開始錄音';

  @override
  String get langZhShort => '中';

  @override
  String get langYueShort => '粵';

  @override
  String get langZh => '中文（普通話）';

  @override
  String get langYue => '粵語';

  @override
  String get langEn => 'English';

  @override
  String downloading(String a, String b) {
    return '下載中 $a / $b';
  }

  @override
  String get downloaded => '已下載';

  @override
  String get notDownloaded => '未下載';

  @override
  String get deleteModelTooltip => '刪除模型';

  @override
  String get downloadModelTooltip => '下載模型';

  @override
  String deleteModelTitle(String model) {
    return '刪除$model？';
  }

  @override
  String deleteModelBody(String size) {
    return '將釋放 $size 儲存空間，之後會自動改用內建模型。';
  }

  @override
  String get defaultTranscriptLanguage => '預設轉錄語言';

  @override
  String get modelsSection => '模型';

  @override
  String get modelsHint => '每種語言選一個模型；未下載時自動改用其他可用模型。';

  @override
  String get bundledModel => '內建模型';

  @override
  String get noDownloadNeeded => '無需下載';

  @override
  String get appearance => '外觀';

  @override
  String get themeSystem => '系統';

  @override
  String get themeLight => '淺色';

  @override
  String get themeDark => '深色';

  @override
  String get language => '語言';

  @override
  String get localeSystem => '系統預設';

  @override
  String get localeZhHant => '繁體中文';

  @override
  String get localeZhHans => '简体中文';

  @override
  String get localeEn => 'English';

  @override
  String get welcomeTitle => '歡迎使用 Voloc';

  @override
  String get welcomeBody => '選擇會用的語言下載對應模型；也可以略過，直接用內建模型開始。';

  @override
  String recommended(String model, String size) {
    return '建議：$model（$size）';
  }

  @override
  String langModelsSection(String lang) {
    return '$lang模型';
  }

  @override
  String get bundledModelNoDownload => '內建模型（不下載）';

  @override
  String get recommendedShort => '建議';

  @override
  String willDownload(String models, String size) {
    return '將下載：$models（$size）';
  }

  @override
  String get punctHint => '標點模型用於自動加標點（自帶標點的模型不需要）；草稿模型提供錄音即時預覽。';

  @override
  String get getStarted => '開始使用';

  @override
  String downloadAndStart(String size) {
    return '下載並開始（$size）';
  }

  @override
  String get skipUseBundled => '略過，先用內建模型';

  @override
  String get none => '（無）';

  @override
  String get uiLanguage => '介面語言';

  @override
  String downloadFailed(String error) {
    return '下載失敗：$error';
  }

  @override
  String get retry => '重試';

  @override
  String get skipForNow => '先略過，稍後可於設定下載';

  @override
  String get languagesAndModels => '語言與模型';

  @override
  String get conversationQueued => '等待处理';

  @override
  String get conversationProcessing => '处理中';

  @override
  String get conversationRecording => '录音中';

  @override
  String get conversationFailed => '处理失败';

  @override
  String get preparingExport => '正在准备音频导出…';

  @override
  String get exportFailed => '无法导出音频';

  @override
  String get modelInUse => '模型使用中';

  @override
  String get conversationSaveFailed => '无法保存对话，请重试';

  @override
  String get subtitleModeTitle => '翻譯顯示';

  @override
  String get subtitleModeSource => '只要原文';

  @override
  String get subtitleModeBilingual => '雙語對照';

  @override
  String get subtitleModeTranslation => '只要譯文';

  @override
  String get subtitleAttribution => '由 Google 地端翻譯技術提供';

  @override
  String get subtitleScriptTitle => '繁簡';

  @override
  String get subtitleScriptTraditional => '繁體';

  @override
  String get subtitleScriptSimplified => '簡體';

  @override
  String get subtitlePackDownloading => '正在下載翻譯語言包…';

  @override
  String get subtitlePackFailed => '翻譯語言包下載失敗，請檢查網路';

  @override
  String get subtitlePacksTitle => '中英翻譯（地端）';

  @override
  String get subtitlePacksHint => '錄音與閱讀時顯示即時翻譯；下載中英語言包（約 60MB）';

  @override
  String get editTooltip => '編輯';

  @override
  String get readingTooltip => '回到閱讀';

  @override
  String get subtitleSection => '翻譯';

  @override
  String get defaultOutputScript => '預設輸出文字';

  @override
  String get subtitleLiveTitle => '錄音';

  @override
  String get subtitleReadingTitle => '閱讀';

  @override
  String get remoteSection => '區網電腦';

  @override
  String get remoteHostLabel => '電腦 IP';

  @override
  String get remotePortLabel => '連接埠';

  @override
  String get remoteTokenLabel => '配對碼';

  @override
  String get remoteTestAction => '測試連線';

  @override
  String get remoteTestOk => '已連線';

  @override
  String get remoteTestFail => '連不上 — 請確認 IP 與伺服器已啟動';

  @override
  String get remoteModelName => '電腦模型';

  @override
  String get remoteModelHint => '精修與預覽交給電腦；連不上自動退回手機';

  @override
  String get remoteHint => '在電腦啟動 Voloc 遠端伺服器後，填入 IP、連接埠與配對碼。';

  @override
  String get remoteFallbackAsr => '電腦連線中斷，改用手機本地模型';

  @override
  String get remoteFallbackTranslate => '翻譯改用離線引擎';

  @override
  String get remoteFallbackStream => '預覽改用手機本地草稿';

  @override
  String get remoteConnectAction => '儲存並連線';

  @override
  String get localModelName => '手機模型';

  @override
  String get remoteTesting => '連線中…';

  @override
  String get fallbackLanguageTitle => '離線備援語言';

  @override
  String get fallbackLanguageHint => '電腦模型自動辨識多語；離線退回手機或翻譯時使用此語言';

  @override
  String get chineseScriptTitle => '中文繁簡';

  @override
  String get loadingModel => '正在載入模型…';

  @override
  String get draftDownloadFailed => '草稿模型下載失敗，請檢查網路後重試';
}

/// The translations for Chinese, using the Han script (`zh_Hans`).
class AppLocalizationsZhHans extends AppLocalizationsZh {
  AppLocalizationsZhHans() : super('zh_Hans');

  @override
  String get modelNameParaformerZh => 'Paraformer 中文';

  @override
  String get modelNameFunasrNano => 'Fun-ASR-Nano';

  @override
  String get modelNameWenetYue => 'WSYue Conformer';

  @override
  String get modelNameParakeetV2 => 'Parakeet TDT Ultra';

  @override
  String get modelNameMoonshineV2En => 'Moonshine v2 英文';

  @override
  String get modelNamePunct => '标点模型';

  @override
  String get modelNameDraftZh => '草稿 zipformer 2025';

  @override
  String get modelNameDraftEn => '草稿 X-ASR';

  @override
  String get punctShort => '标点';

  @override
  String get punctCardHint => '自动为辨识结果加标点；自带标点的模型不需要。';

  @override
  String get draftCardHint => '录音时即时显示预览文字，稍后由主模型修正。';

  @override
  String get appTitle => 'Voloc';

  @override
  String get historyTitle => '对话记录';

  @override
  String get newConversation => '新增对话';

  @override
  String get newConversationTitle => '新对话';

  @override
  String get search => '搜索';

  @override
  String get searchHint => '搜索对话';

  @override
  String get select => '选取';

  @override
  String get settings => '设置';

  @override
  String get share => '分享';

  @override
  String get export => '导出';

  @override
  String get exportPlainText => '纯文本（.txt）';

  @override
  String get exportTimedText => '带时间标记文本（.txt）';

  @override
  String get exportAudio => '音频（.aac）';

  @override
  String get audioSaveFailed => '无法保存录音音频';

  @override
  String get delete => '删除';

  @override
  String get cancel => '取消';

  @override
  String get save => '保存';

  @override
  String get rename => '重命名';

  @override
  String get more => '更多';

  @override
  String get exitSelection => '退出多选';

  @override
  String selectedCount(int n) {
    return '已选 $n';
  }

  @override
  String get selectAll => '全选';

  @override
  String get deselectAll => '取消全选';

  @override
  String sharedCount(int n) {
    return '$n 个对话';
  }

  @override
  String get deleteOneTitle => '删除这次对话？';

  @override
  String deleteOneBody(String title) {
    return '「$title」将从装置移除，无法复原。';
  }

  @override
  String deleteManyTitle(int n) {
    return '删除 $n 个对话？';
  }

  @override
  String get deleteManyBody => '将从装置移除，无法复原。';

  @override
  String get today => '今天';

  @override
  String get yesterday => '昨天';

  @override
  String get thisWeek => '本周';

  @override
  String get earlier => '更早';

  @override
  String todayAt(String time) {
    return '今天 $time';
  }

  @override
  String yesterdayAt(String time) {
    return '昨天 $time';
  }

  @override
  String get emptyHistory => '还没有对话纪录';

  @override
  String get emptyHistoryHint => '按右下角「新增对话」开始';

  @override
  String searchNoMatch(String query) {
    return '找不到符合「$query」的对话';
  }

  @override
  String entryMeta(int chars, String date) {
    return '$chars 字 · $date';
  }

  @override
  String get docHint => '直接输入，或按麦克风开始';

  @override
  String initFailed(String error) {
    return '初始化失败：$error';
  }

  @override
  String get exitAndSaveTitle => '结束并保存？';

  @override
  String get exitAndSaveBody => '停止录音并返回，语音识别将在后台继续处理。';

  @override
  String get keepRecording => '继续录音';

  @override
  String get exitAndSave => '结束并保存';

  @override
  String get jumpToLatest => '跳到最新';

  @override
  String get sessionLanguageTooltip => '本次对话的转录语言';

  @override
  String get sessionLanguage => '转录语言（本次对话）';

  @override
  String get sessionScript => '输出文字（本次对话）';

  @override
  String get scriptEnglishTitle => '英文';

  @override
  String get scriptEnglishSubtitle => 'English 模型输出，无需转换';

  @override
  String get scriptSimplified => '简体（模型原文）';

  @override
  String get scriptTraditional => '繁体（OpenCC 转换）';

  @override
  String get sessionOnlyHint => '仅套用于本次对话；长期预设请到设置修改。';

  @override
  String get scriptShortTraditional => '繁';

  @override
  String get scriptShortSimplified => '简';

  @override
  String get transcriptLanguage => '转录语言';

  @override
  String get outputScript => '输出文字';

  @override
  String modelHint(String model) {
    return '此语言目前使用内建模型，可于设置下载「$model」更准确';
  }

  @override
  String get startRecording => '开始录音';

  @override
  String get langZhShort => '中';

  @override
  String get langYueShort => '粤';

  @override
  String get langZh => '中文（普通话）';

  @override
  String get langYue => '粤语';

  @override
  String get langEn => 'English';

  @override
  String downloading(String a, String b) {
    return '下载中 $a / $b';
  }

  @override
  String get downloaded => '已下载';

  @override
  String get notDownloaded => '未下载';

  @override
  String get deleteModelTooltip => '删除模型';

  @override
  String get downloadModelTooltip => '下载模型';

  @override
  String deleteModelTitle(String model) {
    return '删除$model？';
  }

  @override
  String deleteModelBody(String size) {
    return '将释放 $size 存储空间，之后会自动改用内建模型。';
  }

  @override
  String get defaultTranscriptLanguage => '预设转录语言';

  @override
  String get modelsSection => '模型';

  @override
  String get modelsHint => '每种语言选一个模型；未下载时自动改用其他可用模型。';

  @override
  String get bundledModel => '内建模型';

  @override
  String get noDownloadNeeded => '无需下载';

  @override
  String get appearance => '外观';

  @override
  String get themeSystem => '系统';

  @override
  String get themeLight => '浅色';

  @override
  String get themeDark => '深色';

  @override
  String get language => '语言';

  @override
  String get localeSystem => '系统预设';

  @override
  String get localeZhHant => '繁體中文';

  @override
  String get localeZhHans => '简体中文';

  @override
  String get localeEn => 'English';

  @override
  String get welcomeTitle => '欢迎使用 Voloc';

  @override
  String get welcomeBody => '选择会用的语言下载对应模型；也可以略过，直接用内建模型开始。';

  @override
  String recommended(String model, String size) {
    return '建议：$model（$size）';
  }

  @override
  String langModelsSection(String lang) {
    return '$lang模型';
  }

  @override
  String get bundledModelNoDownload => '内建模型（不下载）';

  @override
  String get recommendedShort => '建议';

  @override
  String willDownload(String models, String size) {
    return '将下载：$models（$size）';
  }

  @override
  String get punctHint => '标点模型用于自动加标点（自带标点的模型不需要）；草稿模型提供录音即时预览。';

  @override
  String get getStarted => '开始使用';

  @override
  String downloadAndStart(String size) {
    return '下载并开始（$size）';
  }

  @override
  String get skipUseBundled => '略过，先用内建模型';

  @override
  String get none => '（无）';

  @override
  String get uiLanguage => '界面语言';

  @override
  String downloadFailed(String error) {
    return '下载失败：$error';
  }

  @override
  String get retry => '重试';

  @override
  String get skipForNow => '先略过，稍后可于设置下载';

  @override
  String get languagesAndModels => '语言与模型';

  @override
  String get conversationQueued => '等待处理';

  @override
  String get conversationProcessing => '处理中';

  @override
  String get conversationRecording => '录音中';

  @override
  String get conversationFailed => '处理失败';

  @override
  String get preparingExport => '正在准备音频导出…';

  @override
  String get exportFailed => '无法导出音频';

  @override
  String get modelInUse => '模型使用中';

  @override
  String get conversationSaveFailed => '无法保存对话，请重试';

  @override
  String get subtitleModeTitle => '翻译显示';

  @override
  String get subtitleModeSource => '只要原文';

  @override
  String get subtitleModeBilingual => '双语对照';

  @override
  String get subtitleModeTranslation => '只要译文';

  @override
  String get subtitleAttribution => '由 Google 地端翻译技术提供';

  @override
  String get subtitleScriptTitle => '繁简';

  @override
  String get subtitleScriptTraditional => '繁体';

  @override
  String get subtitleScriptSimplified => '简体';

  @override
  String get subtitlePackDownloading => '正在下载翻译语言包…';

  @override
  String get subtitlePackFailed => '翻译语言包下载失败，请检查网络';

  @override
  String get subtitlePacksTitle => '中英翻译（地端）';

  @override
  String get subtitlePacksHint => '录音与阅读时显示即时翻译；下载中英语言包（约 60MB）';

  @override
  String get editTooltip => '编辑';

  @override
  String get readingTooltip => '回到阅读';

  @override
  String get subtitleSection => '翻译';

  @override
  String get defaultOutputScript => '默认输出文字';

  @override
  String get subtitleLiveTitle => '录音';

  @override
  String get subtitleReadingTitle => '阅读';

  @override
  String get remoteSection => '區網電腦';

  @override
  String get remoteHostLabel => '電腦 IP';

  @override
  String get remotePortLabel => '連接埠';

  @override
  String get remoteTokenLabel => '配對碼';

  @override
  String get remoteTestAction => '測試連線';

  @override
  String get remoteTestOk => '已連線';

  @override
  String get remoteTestFail => '連不上 — 請確認 IP 與伺服器已啟動';

  @override
  String get remoteModelName => '電腦模型';

  @override
  String get remoteModelHint => '精修與預覽交給電腦；連不上自動退回手機';

  @override
  String get remoteHint => '在電腦啟動 Voloc 遠端伺服器後，填入 IP、連接埠與配對碼。';

  @override
  String get remoteFallbackAsr => '電腦連線中斷，改用手機本地模型';

  @override
  String get remoteFallbackTranslate => '翻譯改用離線引擎';

  @override
  String get remoteFallbackStream => '預覽改用手機本地草稿';

  @override
  String get remoteConnectAction => '儲存並連線';

  @override
  String get localModelName => '手机模型';

  @override
  String get remoteTesting => '连接中…';

  @override
  String get fallbackLanguageTitle => '离线备用语言';

  @override
  String get fallbackLanguageHint => '电脑模型自动识别多语；离线退回手机或翻译时使用此语言';

  @override
  String get chineseScriptTitle => '中文繁简';

  @override
  String get loadingModel => '正在加载模型…';

  @override
  String get draftDownloadFailed => '草稿模型下载失败，请检查网络后重试';
}

/// The translations for Chinese, using the Han script (`zh_Hant`).
class AppLocalizationsZhHant extends AppLocalizationsZh {
  AppLocalizationsZhHant() : super('zh_Hant');

  @override
  String get modelNameParaformerZh => 'Paraformer 中文';

  @override
  String get modelNameFunasrNano => 'Fun-ASR-Nano';

  @override
  String get modelNameWenetYue => 'WSYue Conformer';

  @override
  String get modelNameParakeetV2 => 'Parakeet TDT Ultra';

  @override
  String get modelNameMoonshineV2En => 'Moonshine v2 英文';

  @override
  String get modelNamePunct => '標點模型';

  @override
  String get modelNameDraftZh => '草稿 zipformer 2025';

  @override
  String get modelNameDraftEn => '草稿 X-ASR';

  @override
  String get punctShort => '標點';

  @override
  String get punctCardHint => '自動為辨識結果加標點；自帶標點的模型不需要。';

  @override
  String get draftCardHint => '錄音時即時顯示預覽文字，稍後由主模型修正。';

  @override
  String get appTitle => 'Voloc';

  @override
  String get historyTitle => '對話記錄';

  @override
  String get newConversation => '新增對話';

  @override
  String get newConversationTitle => '新對話';

  @override
  String get search => '搜尋';

  @override
  String get searchHint => '搜尋對話';

  @override
  String get select => '選取';

  @override
  String get settings => '設定';

  @override
  String get share => '分享';

  @override
  String get export => '匯出';

  @override
  String get exportPlainText => '純文字（.txt）';

  @override
  String get exportTimedText => '時間標記文字（.txt）';

  @override
  String get exportAudio => '音訊（.aac）';

  @override
  String get audioSaveFailed => '無法儲存錄音音訊';

  @override
  String get delete => '刪除';

  @override
  String get cancel => '取消';

  @override
  String get save => '儲存';

  @override
  String get rename => '重新命名';

  @override
  String get more => '更多';

  @override
  String get exitSelection => '退出多選';

  @override
  String selectedCount(int n) {
    return '已選 $n';
  }

  @override
  String get selectAll => '全選';

  @override
  String get deselectAll => '取消全選';

  @override
  String sharedCount(int n) {
    return '$n 個對話';
  }

  @override
  String get deleteOneTitle => '刪除這次對話？';

  @override
  String deleteOneBody(String title) {
    return '「$title」將從裝置移除，無法復原。';
  }

  @override
  String deleteManyTitle(int n) {
    return '刪除 $n 個對話？';
  }

  @override
  String get deleteManyBody => '將從裝置移除，無法復原。';

  @override
  String get today => '今天';

  @override
  String get yesterday => '昨天';

  @override
  String get thisWeek => '本週';

  @override
  String get earlier => '更早';

  @override
  String todayAt(String time) {
    return '今天 $time';
  }

  @override
  String yesterdayAt(String time) {
    return '昨天 $time';
  }

  @override
  String get emptyHistory => '還沒有對話紀錄';

  @override
  String get emptyHistoryHint => '按右下角「新增對話」開始';

  @override
  String searchNoMatch(String query) {
    return '找不到符合「$query」的對話';
  }

  @override
  String entryMeta(int chars, String date) {
    return '$chars 字 · $date';
  }

  @override
  String get docHint => '直接輸入，或按麥克風開始';

  @override
  String initFailed(String error) {
    return '初始化失敗：$error';
  }

  @override
  String get exitAndSaveTitle => '結束並儲存？';

  @override
  String get exitAndSaveBody => '停止錄音並返回，語音辨識將繼續在背景處理。';

  @override
  String get keepRecording => '繼續錄音';

  @override
  String get exitAndSave => '結束並儲存';

  @override
  String get jumpToLatest => '跳到最新';

  @override
  String get sessionLanguageTooltip => '本次對話的轉錄語言';

  @override
  String get sessionLanguage => '轉錄語言（本次對話）';

  @override
  String get sessionScript => '輸出文字（本次對話）';

  @override
  String get scriptEnglishTitle => '英文';

  @override
  String get scriptEnglishSubtitle => 'English 模型輸出，無需轉換';

  @override
  String get scriptSimplified => '簡體（模型原文）';

  @override
  String get scriptTraditional => '繁體（OpenCC 轉換）';

  @override
  String get sessionOnlyHint => '僅套用於本次對話；長期預設請到設定修改。';

  @override
  String get scriptShortTraditional => '繁';

  @override
  String get scriptShortSimplified => '簡';

  @override
  String get transcriptLanguage => '轉錄語言';

  @override
  String get outputScript => '輸出文字';

  @override
  String modelHint(String model) {
    return '此語言目前使用內建模型，可於設定下載「$model」更準確';
  }

  @override
  String get startRecording => '開始錄音';

  @override
  String get langZhShort => '中';

  @override
  String get langYueShort => '粵';

  @override
  String get langZh => '中文（普通話）';

  @override
  String get langYue => '粵語';

  @override
  String get langEn => 'English';

  @override
  String downloading(String a, String b) {
    return '下載中 $a / $b';
  }

  @override
  String get downloaded => '已下載';

  @override
  String get notDownloaded => '未下載';

  @override
  String get deleteModelTooltip => '刪除模型';

  @override
  String get downloadModelTooltip => '下載模型';

  @override
  String deleteModelTitle(String model) {
    return '刪除$model？';
  }

  @override
  String deleteModelBody(String size) {
    return '將釋放 $size 儲存空間，之後會自動改用內建模型。';
  }

  @override
  String get defaultTranscriptLanguage => '預設轉錄語言';

  @override
  String get modelsSection => '模型';

  @override
  String get modelsHint => '每種語言選一個模型；未下載時自動改用其他可用模型。';

  @override
  String get bundledModel => '內建模型';

  @override
  String get noDownloadNeeded => '無需下載';

  @override
  String get appearance => '外觀';

  @override
  String get themeSystem => '系統';

  @override
  String get themeLight => '淺色';

  @override
  String get themeDark => '深色';

  @override
  String get language => '語言';

  @override
  String get localeSystem => '系統預設';

  @override
  String get localeZhHant => '繁體中文';

  @override
  String get localeZhHans => '简体中文';

  @override
  String get localeEn => 'English';

  @override
  String get welcomeTitle => '歡迎使用 Voloc';

  @override
  String get welcomeBody => '選擇會用的語言下載對應模型；也可以略過，直接用內建模型開始。';

  @override
  String recommended(String model, String size) {
    return '建議：$model（$size）';
  }

  @override
  String langModelsSection(String lang) {
    return '$lang模型';
  }

  @override
  String get bundledModelNoDownload => '內建模型（不下載）';

  @override
  String get recommendedShort => '建議';

  @override
  String willDownload(String models, String size) {
    return '將下載：$models（$size）';
  }

  @override
  String get punctHint => '標點模型用於自動加標點（自帶標點的模型不需要）；草稿模型提供錄音即時預覽。';

  @override
  String get getStarted => '開始使用';

  @override
  String downloadAndStart(String size) {
    return '下載並開始（$size）';
  }

  @override
  String get skipUseBundled => '略過，先用內建模型';

  @override
  String get none => '（無）';

  @override
  String get uiLanguage => '介面語言';

  @override
  String downloadFailed(String error) {
    return '下載失敗：$error';
  }

  @override
  String get retry => '重試';

  @override
  String get skipForNow => '先略過，稍後可於設定下載';

  @override
  String get languagesAndModels => '語言與模型';

  @override
  String get conversationQueued => '等待處理';

  @override
  String get conversationProcessing => '處理中';

  @override
  String get conversationRecording => '錄音中';

  @override
  String get conversationFailed => '處理失敗';

  @override
  String get preparingExport => '正在準備音訊匯出…';

  @override
  String get exportFailed => '無法匯出音訊';

  @override
  String get modelInUse => '模型使用中';

  @override
  String get conversationSaveFailed => '無法儲存對話，請重試';

  @override
  String get subtitleModeTitle => '翻譯顯示';

  @override
  String get subtitleModeSource => '只要原文';

  @override
  String get subtitleModeBilingual => '雙語對照';

  @override
  String get subtitleModeTranslation => '只要譯文';

  @override
  String get subtitleAttribution => '由 Google 地端翻譯技術提供';

  @override
  String get subtitleScriptTitle => '繁簡';

  @override
  String get subtitleScriptTraditional => '繁體';

  @override
  String get subtitleScriptSimplified => '簡體';

  @override
  String get subtitlePackDownloading => '正在下載翻譯語言包…';

  @override
  String get subtitlePackFailed => '翻譯語言包下載失敗，請檢查網路';

  @override
  String get subtitlePacksTitle => '中英翻譯（地端）';

  @override
  String get subtitlePacksHint => '錄音與閱讀時顯示即時翻譯；下載中英語言包（約 60MB）';

  @override
  String get editTooltip => '編輯';

  @override
  String get readingTooltip => '回到閱讀';

  @override
  String get subtitleSection => '翻譯';

  @override
  String get defaultOutputScript => '預設輸出文字';

  @override
  String get subtitleLiveTitle => '錄音';

  @override
  String get subtitleReadingTitle => '閱讀';

  @override
  String get remoteSection => '區網電腦';

  @override
  String get remoteHostLabel => '電腦 IP';

  @override
  String get remotePortLabel => '連接埠';

  @override
  String get remoteTokenLabel => '配對碼';

  @override
  String get remoteTestAction => '測試連線';

  @override
  String get remoteTestOk => '已連線';

  @override
  String get remoteTestFail => '連不上 — 請確認 IP 與伺服器已啟動';

  @override
  String get remoteModelName => '電腦模型';

  @override
  String get remoteModelHint => '精修與預覽交給電腦；連不上自動退回手機';

  @override
  String get remoteHint => '在電腦啟動 Voloc 遠端伺服器後，填入 IP、連接埠與配對碼。';

  @override
  String get remoteFallbackAsr => '電腦連線中斷，改用手機本地模型';

  @override
  String get remoteFallbackTranslate => '翻譯改用離線引擎';

  @override
  String get remoteFallbackStream => '預覽改用手機本地草稿';

  @override
  String get remoteConnectAction => '儲存並連線';

  @override
  String get localModelName => '手機模型';

  @override
  String get remoteTesting => '連線中…';

  @override
  String get fallbackLanguageTitle => '離線備援語言';

  @override
  String get fallbackLanguageHint => '電腦模型自動辨識多語；離線退回手機或翻譯時使用此語言';

  @override
  String get chineseScriptTitle => '中文繁簡';

  @override
  String get loadingModel => '正在載入模型…';

  @override
  String get draftDownloadFailed => '草稿模型下載失敗，請檢查網路後重試';
}
