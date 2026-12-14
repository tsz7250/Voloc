# Phase 1:區網電腦候選模型評測 — 四引擎 × ch/eng/yue,CER + 解碼牆鐘 + RTF。
# 音訊以 silero VAD 切段(與 app 的 pass-2 段落同源),每段 ≤30s,逐段解碼合併。
# funasr-nano 走 llama-funasr-cli.exe(整檔+內建 FSMN-VAD,CPU);其餘走 Python。
# 用法:python scripts/eval_remote.py --engine {sensevoice,funasr-nano,qwen3,firered2} --set {ch,eng,yue}
# 產物:stdout 一行彙總 + remote_eval/results.tsv + remote_eval/hyp/<engine>-<set>.txt
import argparse
import subprocess
import sys
import tempfile
import time
import wave
from pathlib import Path

import numpy as np

ROOT = Path(__file__).parent.parent
sys.path.insert(0, str(Path(__file__).parent))
from cer import edit_counts, normalize  # noqa: E402

SET_LANG = {'ch': 'zh', 'eng': 'en', 'yue': 'zh'}
MAX_SEG = 30.0


def load_wav(path):
    with wave.open(str(path), 'rb') as r:
        assert r.getframerate() == 16000 and r.getnchannels() == 1
        return np.frombuffer(r.readframes(r.getnframes()), dtype=np.int16).astype(np.float32) / 32768.0


def vad_segments(samples):
    import sherpa_onnx
    cfg = sherpa_onnx.VadModelConfig()
    cfg.silero_vad.model = str(ROOT / 'assets/models/silero_vad.onnx')
    cfg.sample_rate = 16000
    vad = sherpa_onnx.VoiceActivityDetector(cfg, buffer_size_in_seconds=120)
    t0 = time.perf_counter()
    for i in range(0, len(samples), 512):
        vad.accept_waveform(samples[i:i + 512].tolist())
    vad.flush()
    segs = []
    while not vad.empty():
        segs.append(np.asarray(vad.front.samples, dtype=np.float32))
        vad.pop()
    # 超過 30s 的段落硬切(同 app splitLongSegment 的做法)
    out = []
    for s in segs:
        step = int(MAX_SEG * 16000)
        for j in range(0, len(s), step):
            out.append(s[j:j + step])
    return out, time.perf_counter() - t0


def write_chunk_wav(samples, path):
    pcm = (np.clip(samples, -1, 1) * 32767).astype(np.int16)
    with wave.open(str(path), 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(16000)
        w.writeframes(pcm.tobytes())


def run_temp_wav(decode_one, samples):
    """把一段 float32 寫成暫存 wav 餵給 decode_one(path)->str,回傳 (文字, 秒)。"""
    with tempfile.NamedTemporaryFile(suffix='.wav', delete=False, dir=str(ROOT / 'remote_eval')) as f:
        path = f.name
    write_chunk_wav(samples, path)
    try:
        return decode_one(path)
    finally:
        try:
            Path(path).unlink()
        except PermissionError:
            pass  # Windows:loader 未放手 — 留在暫存,結束後清


# ── 引擎 ──

def _decode_sherpa(rec, segments):
    out = []
    for seg in segments:
        st = rec.create_stream()
        t = time.perf_counter()
        st.accept_waveform(16000, seg.tolist())
        rec.decode_stream(st)
        out.append((time.perf_counter() - t, st.result.text))
    return out


def engine_sensevoice(segments):
    import sherpa_onnx
    d = ROOT / 'remote_eval/models/sensevoice-l'
    rec = sherpa_onnx.OfflineRecognizer.from_sense_voice(
        model=str(d / 'model.int8.onnx'), tokens=str(d / 'tokens.txt'),
        use_itn=True, num_threads=8, debug=False)
    return _decode_sherpa(rec, segments)


def engine_funasr_nano(segments, wav_path):
    """整檔餵 exe(內建 FSMN-VAD);回單一 wall,不逐段。"""
    exe = ROOT / 'test_audio/tools/funasr/runtime-avx2/llama-funasr-cli.exe'
    cmd = [str(exe),
           '--enc', str(ROOT / 'test_audio/tools/funasr/funasr-encoder-f16.gguf'),
           '-m', str(ROOT / 'test_audio/tools/funasr/qwen3-0.6b-q4km.gguf'),
           '--vad', str(ROOT / 'remote_eval/models/fsmn-vad/fsmn-vad.gguf'),
           '-a', str(wav_path)]
    t = time.perf_counter()
    p = subprocess.run(cmd, capture_output=True, cwd=str(ROOT))
    wall = time.perf_counter() - t
    if p.returncode != 0:
        sys.stderr.write(p.stderr.decode('utf-8', 'replace')[-2000:])
        raise RuntimeError(f'llama-funasr-cli exit {p.returncode}')
    text = p.stdout.decode('utf-8', 'replace').strip()
    return [(wall, text)]


def engine_qwen3(segments):
    from transformers import AutoProcessor, AutoModelForMultimodalLM
    import torch
    model_id = str(ROOT / 'remote_eval/models/qwen3-asr-1.7b')
    proc = AutoProcessor.from_pretrained(model_id)
    model = AutoModelForMultimodalLM.from_pretrained(model_id, dtype=torch.float16).to('cuda').eval()

    def one(path):
        inputs = proc.apply_transcription_request(audio=path).to(model.device, model.dtype)
        t = time.perf_counter()
        with torch.inference_mode():
            out = model.generate(**inputs, max_new_tokens=512, do_sample=False)
        wall = time.perf_counter() - t
        ids = out[:, inputs['input_ids'].shape[1]:]
        return wall, proc.decode(ids, return_format='transcription_only')[0]

    return [run_temp_wav(one, s) for s in segments]


def engine_firered2(segments):
    sys.path.insert(0, str(ROOT / 'remote_eval/FireRedASR2S'))
    from fireredasr2s.fireredasr2 import FireRedAsr2, FireRedAsr2Config
    cfg = FireRedAsr2Config(use_gpu=True, use_half=True, beam_size=3)
    model = FireRedAsr2.from_pretrained('aed', str(ROOT / 'remote_eval/models/FireRedASR2-AED'), cfg)

    def one(path):
        t = time.perf_counter()
        r = model.transcribe(['chunk'], [path])
        return time.perf_counter() - t, r[0]['text']

    return [run_temp_wav(one, s) for s in segments]


def engine_phone(kind):
    """手機本地模型(assets/models)基準,同一 VAD 切段協定。kind 對應 --phone-kind。"""
    import sherpa_onnx
    factories = {
        'sensevoice': lambda: sherpa_onnx.OfflineRecognizer.from_sense_voice(
            model=str(ROOT / 'assets/models/sensevoice/model.int8.onnx'),
            tokens=str(ROOT / 'assets/models/sensevoice/tokens.txt'),
            use_itn=True, num_threads=8),
        'paraformer': lambda: sherpa_onnx.OfflineRecognizer.from_paraformer(
            paraformer=str(ROOT / 'assets/models/paraformer-zh/model.int8.onnx'),
            tokens=str(ROOT / 'assets/models/paraformer-zh/tokens.txt'),
            num_threads=8),
        'wsyue': lambda: sherpa_onnx.OfflineRecognizer.from_wenet_ctc(
            model=str(ROOT / 'assets/models/wenet-yue/model.int8.onnx'),
            tokens=str(ROOT / 'assets/models/wenet-yue/tokens.txt'),
            num_threads=8),
        'parakeet': lambda: sherpa_onnx.OfflineRecognizer.from_transducer(
            encoder=str(ROOT / 'assets/models/parakeet-v2/encoder.int8.onnx'),
            decoder=str(ROOT / 'assets/models/parakeet-v2/decoder.int8.onnx'),
            joiner=str(ROOT / 'assets/models/parakeet-v2/joiner.int8.onnx'),
            tokens=str(ROOT / 'assets/models/parakeet-v2/tokens.txt'),
            num_threads=8),
    }
    rec = factories[kind]()
    return lambda segments: _decode_sherpa(rec, segments)


def engine_qwen3_06b():
    """通用小模型 ONNX 版(test_audio/models/qwen3-asr-0.6b)— 手機可載的體積。"""
    import sherpa_onnx
    d = ROOT / 'test_audio/models/qwen3-asr-0.6b'
    rec = sherpa_onnx.OfflineRecognizer.from_qwen3_asr(
        conv_frontend=str(d / 'conv_frontend.onnx'),
        encoder=str(d / 'encoder.int8.onnx'),
        decoder=str(d / 'decoder.int8.onnx'),
        tokenizer=str(d / 'tokenizer'),
        num_threads=8)
    return lambda segments: _decode_sherpa(rec, segments)


def build_engine(name):
    """惰性建構 — 載入 eval_remote.py 本身不得觸碰任何模型。"""
    if name == 'sensevoice':
        return engine_sensevoice
    if name == 'qwen3':
        return engine_qwen3
    if name == 'firered2':
        return engine_firered2
    if name == 'qwen3-06b':
        return engine_qwen3_06b()
    if name.startswith('phone-'):
        return engine_phone(name[len('phone-'):])
    raise ValueError(name)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--engine', required=True,
                    choices=['sensevoice', 'funasr-nano', 'qwen3', 'firered2',
                             'qwen3-06b', 'phone-sensevoice', 'phone-paraformer',
                             'phone-wsyue', 'phone-parakeet'])
    ap.add_argument('--set', required=True, choices=list(SET_LANG))
    ap.add_argument('--limit-sec', type=float, default=0, help='只跑前 N 秒(試跑用,0=全長)')
    args = ap.parse_args()

    wav = ROOT / f'test_audio/16k-{args.set}.wav'
    ref_text = (ROOT / f'test_audio/{args.set}.txt').read_text(encoding='utf-8-sig')
    lang = SET_LANG[args.set]
    samples = load_wav(wav)
    full_dur = len(samples) / 16000.0
    ref_full = normalize(ref_text, lang)
    ref = ref_full
    if args.limit_sec:
        # 時間比例對齊(同 probe_yue_draft_window 的近似)
        samples = samples[:int(args.limit_sec * 16000)]
        ref = ref_full[:round(args.limit_sec / full_dur * len(ref_full))]
    dur = len(samples) / 16000.0

    if args.engine == 'funasr-nano':
        results = engine_funasr_nano(None, wav)
    else:
        segments, vad_wall = vad_segments(samples)
        print(f'[{args.engine}/{args.set}] VAD: {len(segments)} 段 {vad_wall:.1f}s', flush=True)
        t0 = time.perf_counter()
        results = build_engine(args.engine)(segments)
        load_wall = time.perf_counter() - t0 - sum(w for w, _ in results)
        print(f'[{args.engine}/{args.set}] 模型載入 {load_wall:.1f}s', flush=True)

    wall = sum(w for w, _ in results)
    hyp_text = ' '.join(t for _, t in results)
    hyp = normalize(hyp_text, lang)
    s, d, i = edit_counts(ref, hyp)
    cer = (s + d + i) / len(ref)
    rtf = wall / dur

    out_dir = ROOT / 'remote_eval/hyp'
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / f'{args.engine}-{args.set}.txt').write_text(hyp_text, encoding='utf-8')
    with open(ROOT / 'remote_eval/results.tsv', 'a', encoding='utf-8') as f:
        f.write(f'{args.engine}\t{args.set}\t{cer:.4f}\t{wall:.1f}\t{rtf:.3f}\t{dur:.0f}\n')
    print(f'== {args.engine} {args.set}: CER {cer:.2%} wall {wall:.1f}s '
          f'RTF {rtf:.3f} 音檔 {dur:.0f}s ref {len(ref)} 字', flush=True)


if __name__ == '__main__':
    main()
