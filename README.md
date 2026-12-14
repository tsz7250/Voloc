# Voloc

**Voloc – Local Live Transcribe** · On-Device Real-time Speech to Text

離線、即時、全在裝置上的語音轉錄 app(Flutter + sherpa-onnx + llama.cpp)。音訊全程留在裝置,由本地模型直接轉成文字——支援普通話、粵語、英文,程式碼完全開源。

## 為什麼是 Voloc

- **隱私**:錄音與逐字稿都留在裝置,沒有雲端、沒有上傳(選配:可改經 WebSocket 送到你**自己區網內的電腦**跑更強模型,資料不出區網)
- **離線可用**:斷網照常轉錄(僅首次下載模型需要網路)
- **開源**:原始碼公開(MPL-2.0),可自行審查、修改、再散佈
- **無訂閱、無用量上限**:用自己裝置的算力,轉多久都不用錢

## 功能

- 即時串流轉錄：說話同時浮現草稿，VAD 偵測到段落結束後自動精修——兩段式架構（內建 DPDFNet 12 dB 語音降噪）
- 三種轉錄語言：普通話、粵語、English，可依對話切換
- 即時字幕翻譯：離線走 ML Kit + OpenCC 繁簡轉換；連線區網電腦時可改由本地 LLM 翻譯
- 區網電腦遠端管線（選配）：經 WebSocket 送到自家電腦 GPU 跑 `Qwen3-ASR-1.7B` 精修／偽串流與 `Qwen3-1.7B` 翻譯，資料不出區網
- 繁體／簡體輸出切換（OpenCC）
- 對話記錄與匯出：搜尋、重新命名、多選刪除；支援匯出純文字、時間標記文字、音訊及多選批次 `.zip`
- 系統級背景下載模型（切換 App 或關閉後仍可續傳）
- 深色模式；UI 支援繁體中文、簡體中文、English

## 各語言模型陣容(實測)

| 語言 | 模型 | 大小 | 準確率 | RTF | 定位 |
|---|---|---|---|---|---|
| 普通話 | Fun-ASR-Nano(GGUF) | 953 MB | CER 4.75% | 0.18 | **預設**・自帶標點 |
| 普通話 | Paraformer | 243 MB | CER 5.81% | 0.19 | 輕量・快 |
| 粵語 | WSYue Conformer | 135 MB | CER 13.57% | 0.19 | **預設**・yue 專門訓練 |
| 英文 | Parakeet TDT v2 | 661 MB | WER 5.41% | 0.21 | **預設**・高準確 |
| 英文 | Moonshine v2 | 141 MB | WER 6.50% | 0.15 | 輕量・自帶標點 |

> 重測（2026-12-14，Windows x64，16kHz 單聲道，`scripts/cer.py` 統一計分，由 `scripts/eval_readme.ps1` 驅動）：所有 Pass 2 模型皆鏡像 app 現行 Silero VAD 切段→DPDFNet 12 dB 降噪→逐段解碼（RTF 含單緒 CPU 降噪耗時）；Fun-ASR-Nano 經降噪後交由官方 `runtime-llamacpp-v0.2.6`（avx2，`--chunk 30`），其餘 4 個 sherpa 模型走 `scripts/transcribe.dart --vad --dpdfnet assets/models`。

**串流草稿 (Pass 1)** — 免設定，對應語言的草稿模型在背景自動下載（與 Pass 2 同樣走 Silero VAD 切段並在段界 `reset`，但不經過 DPDFNet 降噪與標點）：

| 語言 | 模型 | 大小 | 準確率 | RTF |
|---|---|---|---|---|
| 普通話 | zipformer large 2025 | 168 MB | CER 11.44% | 0.13 |
| 英文 | X-ASR-zh-en int8 | 169 MB | WER 6.08% | 0.06 |
| 粵語 | WSYue Conformer（前綴重解碼） | 共用 Pass 2（免額外下載） | CER 19.28% | 0.17 |

**區網遠端模型（選配，PC GPU）** — 由 `scripts/remote_server.py` 提供（`scripts/setup_remote_server.ps1` 一鍵安裝），實測見 `remote_eval/results.tsv`：

| 語言／用途 | 模型 | 大小 | 準確率 | RTF | 定位 |
|---|---|---|---|---|---|
| 普通話 | Qwen3-ASR-1.7B（fp16） | 3.81 GB | CER 4.03% | 0.28 | 區網精修・15s 視窗偽串流 |
| 粵語 | Qwen3-ASR-1.7B（fp16） | 共用上列 | CER 8.54% | 0.38 | 區網精修・15s 視窗偽串流 |
| 英文 | Qwen3-ASR-1.7B（fp16） | 共用上列 | WER 5.62% | 0.35 | 區網精修・15s 視窗偽串流 |
| 字幕翻譯 | Qwen3-1.7B（Q4_K_M GGUF） | 1.19 GB | — | — | 即時字幕翻譯（`llama-cpp-python`） |

## 建置

需求:Flutter SDK `^3.13.7`(Android/iOS 工具鏈依官方文件設定)。

```
flutter pub get
flutter run
```

- `assets/models/` 內建 `silero_vad.onnx` 與 `dpdfnet_baseline.onnx`（預設降噪，可用 `--dart-define=VOLOC_DENOISE=off` 關閉）；各語言 ASR 模型由 app 內背景下載（設定 → 模型）
- 區網遠端伺服器（選配，Windows + CUDA GPU）：執行 `powershell -File scripts\setup_remote_server.ps1` 安裝 venv 與模型並建立桌面捷徑，啟動 `scripts/remote_server.py`（預設埠 `8766`）後於 app 設定頁輸入區網 IP 與 6 位配對碼即可連線
- Android / iOS CI:`.github/workflows/build.yml`

## 專案結構

```text
.
├── lib/                 # Flutter 應用主體
│   ├── main.dart        # 進入點、畫面與導覽（history / setup / recording / settings）
│   ├── asr_service.dart # 兩段式 ASR、asr_core（模型／DPDFNet／VAD）、funasr_ffi
│   ├── remote_asr.dart  # 區網 WebSocket client、即時翻譯與字幕排程
│   ├── model_downloader.dart # 背景模型下載、對話佇列與存檔匯出
│   └── l10n/            # 多語系 arb 字串與產生檔
├── native/funasr/       # Fun-ASR-Nano（llama.cpp）C++ FFI 封裝與 CMake 建置
├── android/             # Android 原生層（前景錄音 RecordingService、AAC 編碼）
├── ios/                 # iOS 原生層（VoiceProcessingRecorder、AAC 編碼）
├── assets/
│   ├── models/          # 內建 silero_vad.onnx 與 dpdfnet_baseline.onnx
│   └── branding/        # App 圖示與品牌素材
├── scripts/             # 評測腳本（cer.py、transcribe.dart）與區網伺服器（remote_server.py）
└── test/                # Dart 單元測試與 Flutter Widget 測試
```

## 測試

```
flutter test
```

Python 工具與遠端伺服器測試（如 `scripts/test_remote_server.py`、`scripts/test_cer.py`）可直接以 `python -m unittest` 執行。

## 授權

- 程式碼:MPL-2.0(見 [LICENSE](LICENSE))
- 內建降噪模型:DPDFNet(見 [dpdfnet.LICENSE](assets/models/dpdfnet.LICENSE))
- ASR 模型:授權各異,以其來源頁面為準——例如 [Fun-ASR-Nano](https://huggingface.co/FunAudioLLM/Fun-ASR-Nano-GGUF)、[sherpa-onnx 系列模型](https://huggingface.co/csukuangfj);完整下載來源見 `lib/asr_core.dart`
