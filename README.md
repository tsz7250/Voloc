# transcript-app

離線即時語音轉錄 app(Flutter + sherpa-onnx + llama.cpp),支援普通話、粵語、英文。兩段式架構:串流 zipformer 即時草稿 + VAD 段落離線精修。

## 各語言模型陣容(實測)

| 語言 | 模型 | 大小 | 準確率 | RTF | 定位 |
|---|---|---|---|---|---|
| 普通話 | Fun-ASR-Nano(GGUF) | 953 MB | CER 3.8% | 0.11 | **預設**・自帶標點 |
| 普通話 | Paraformer | 243 MB | CER 4.9% | 0.06 | 輕量・快 |
| 普通話 | SenseVoice(內建) | 237 MB | CER 6.6% | 0.07 | 免下載回退 |
| 粵語 | WSYue Conformer | 135 MB | CER 5.4% | 0.04 | **預設**・yue 專門訓練 |
| 粵語 | SenseVoice(內建) | 237 MB | CER 5.7% | 0.05 | 免下載回退 |
| 英文 | Parakeet TDT v2 | 661 MB | WER 3.1% | 0.12 | 高準確選項 |
| 英文 | Moonshine v2 | 141 MB | WER 4.1% | 0.04 | **預設**・輕量・自帶標點 |

> 重測(2026-10-28,Windows x64,ffmpeg 轉 16kHz 單聲道,`scripts/cer.py` 計分,阿拉伯數字逐位轉漢字後比對):Fun-ASR-Nano 用官方 `runtime-llamacpp-v0.2.6`(Windows avx2,`--chunk 30`);其餘走 `scripts/transcribe.dart --vad`(鏡像 app 的 VAD→切段→逐段解碼+標點)。粵語測資為人寫逐字稿(不含模型合成內容),此測資上 WSYue 與 SenseVoice 接近,WSYue 略勝且更小更快。

**串流草稿 (Pass 1)** — 免設定,對應語言的草稿模型在背景自動下載:

| 語言 | 模型 | 大小 | 準確率 | RTF |
|---|---|---|---|---|
| 普通話 | zipformer large 2025 | 168 MB | CER 8.7% | 0.11 |
| 英文 | X-ASR-zh-en int8 | 169 MB | WER 3.1% | 0.06 |
| 粵語 | Paraformer trilingual | 239 MB | CER 29.8% | 0.07 |