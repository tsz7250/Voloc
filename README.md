# Voloc

**Voloc – Local Live Transcribe** · On-Device Real-time Speech to Text

離線、即時、全在裝置上的語音轉錄 app(Flutter + sherpa-onnx + llama.cpp)。音訊全程留在裝置,由本地模型直接轉成文字——支援普通話、粵語、英文,程式碼完全開源。

## 為什麼是 Voloc

- **隱私**:錄音與逐字稿都留在裝置,沒有雲端、沒有上傳(選配:可改經 WebSocket 送到你**自己區網內的電腦**跑更強模型,資料不出區網)
- **離線可用**:斷網照常轉錄(僅首次下載模型需要網路)
- **開源**:原始碼公開(MIT),可自行審查、修改、再散佈
- **無訂閱、無用量上限**:用自己裝置的算力,轉多久都不用錢

## 功能

- 即時串流轉錄:說話同時浮現草稿,VAD 偵測到段落結束後自動精修——兩段式架構
- 三種轉錄語言:普通話、粵語、English,可依對話切換
- 繁體／簡體輸出切換(OpenCC)
- 對話記錄:儲存、搜尋、重新命名、多選刪除、分享匯出
- 深色模式;UI 支援繁體中文、簡體中文、English

## 各語言模型陣容(實測)

| 語言 | 模型 | 大小 | 準確率 | RTF | 定位 |
|---|---|---|---|---|---|
| 普通話 | Fun-ASR-Nano(GGUF) | 953 MB | CER 3.8% | 0.11 | **預設**・自帶標點 |
| 普通話 | Paraformer | 243 MB | CER 4.9% | 0.06 | 輕量・快 |
| 粵語 | WSYue Conformer | 135 MB | CER 5.4% | 0.04 | **預設**・yue 專門訓練 |
| 英文 | Parakeet TDT v2 | 661 MB | WER 3.1% | 0.12 | 高準確選項 |
| 英文 | Moonshine v2 | 141 MB | WER 4.1% | 0.04 | **預設**・輕量・自帶標點 |

> 重測(2026-10-28,Windows x64,ffmpeg 轉 16kHz 單聲道,`scripts/cer.py` 計分,阿拉伯數字逐位轉漢字後比對):Fun-ASR-Nano 用官方 `runtime-llamacpp-v0.2.6`(Windows avx2,`--chunk 30`);其餘走 `scripts/transcribe.dart --vad`(鏡像 app 的 VAD→切段→逐段解碼+標點)。粵語測資為人寫逐字稿(不含模型合成內容),此測資上 WSYue 與 SenseVoice 接近,WSYue 略勝且更小更快。

**串流草稿 (Pass 1)** — 免設定,對應語言的草稿模型在背景自動下載:

| 語言 | 模型 | 大小 | 準確率 | RTF |
|---|---|---|---|---|
| 普通話 | zipformer large 2025 | 168 MB | CER 8.7% | 0.11 |
| 英文 | X-ASR-zh-en int8 | 169 MB | WER 3.1% | 0.06 |
| 粵語 | Paraformer trilingual | 239 MB | CER 29.8% | 0.07 |

## 建置

需求:Flutter SDK `^3.13.7`(Android/iOS 工具鏈依官方文件設定)。

```
flutter pub get
flutter run
```

- silero VAD 模型內建於 `assets/models/`;各語言 ASR 模型由 app 內下載(設定 → 模型),未下載時自動改用內建模型
- Android / iOS CI:`.github/workflows/build.yml`

## 專案結構

`lib/`

| 檔案 | 職責 |
|---|---|
| `main.dart` | 進入點、App-lifetime `AsrService` |
| `history_page.dart` | 對話列表:搜尋、多選、分享、刪除 |
| `conversation_setup.dart` | 新對話設定(語言、輸出文字) |
| `recording_page.dart` | 錄音與即時轉錄畫面 |
| `asr_service.dart` | 兩段式 ASR 引擎(串流草稿 + VAD 精修)+ 區網電腦遠端管線 |
| `remote_asr.dart` | 區網電腦 WebSocket client(精修/翻譯/偽串流) |
| `translation_service.dart` | 地端即時翻譯(ML Kit + OpenCC 繁簡轉換;PC 在線時走 LLM) |
| `subtitle_scheduler.dart` | 字幕翻譯排程(草稿防抖、段落補譯、繁簡顯示重轉) |
| `asr_models.dart` | 模型清單、下載來源與解析 |
| `model_downloader.dart` | 模型下載與管理 |
| `funasr_ffi.dart` | Fun-ASR-Nano GGUF(llama.cpp runtime)FFI 介接 |
| `transcript_store.dart` | 轉錄存檔(`.txt`)與標題解析 |
| `app_settings.dart` / `settings_page.dart` | 設定與模型管理 UI |
| `onboarding.dart` | 首次使用導覽 |
| `ui_common.dart` | 共用 UI 元件 |
| `l10n/` | arb 字串與產生檔 |

`scripts/` — 評測與工具:`cer.py`(CER/WER 計分)、`transcribe.dart`(鏡像 app 的 VAD→切段→逐段解碼管線)、`fetch_models.*`、`align_texts.py` 等。

## 測試

```
flutter test
```

## 授權

- 程式碼:MIT(見 [LICENSE](LICENSE))
- ASR 模型:授權各異,以其來源頁面為準——例如 [Fun-ASR-Nano](https://huggingface.co/FunAudioLLM/Fun-ASR-Nano-GGUF)、[sherpa-onnx 系列模型](https://huggingface.co/csukuangfj);完整下載來源見 `lib/asr_models.dart`
