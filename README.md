# transcript-app

離線即時語音轉錄 app(Flutter + sherpa-onnx + llama.cpp),支援普通話、粵語、英文。兩段式架構:串流 zipformer 即時草稿 + VAD 段落離線精修。

## 各語言模型陣容(實測)

| 語言 | 模型 | 大小 | 準確率 | 定位 |
|---|---|---|---|---|
| 普通話 | Fun-ASR-Nano(GGUF) | 953 MB | CER 4.83% | **預設**・自帶標點 |
| 普通話 | Paraformer | 243 MB | CER 6.17% | 輕量・快 |
| 普通話 | SenseVoice(內建) | 237 MB | CER 7.43% | 免下載回退 |
| 粵語 | SenseVoice(內建) | 237 MB | CER 5.57% | 唯一方案・免下載 |
| 英文 | Parakeet TDT v2 | 661 MB | WER 5.27% | 高準確選項 |
| 英文 | Moonshine v2 | 141 MB | WER 6.56% | **預設**・輕量・自帶標點 |

**量測方法**:`test_audio` 三組影片的音訊檔(普通話 58 分鐘/英文 58 分鐘/粵語 27 分鐘)對照影片字幕稿,20–30 秒定長切段,editdistance 計 CER(普通話/粵語)與 WER(英文),桌面 CPU 4 執行緒。