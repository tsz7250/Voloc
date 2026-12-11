# 粵語 draft 視窗重解碼(pseudo-streaming)可行性測試。
# 模擬:每 interval 秒一個更新點,切出最近 W 秒視窗,用離線模型解碼 —
# 量測各視窗的 CER(ref 字元按時間比例對齊,無時間戳的近似)與解碼牆鐘時間。
# 引擎:
#   sherpa-sensevoice  dart run scripts/transcribe.dart --kind sensevoice(內建模型)
#   sherpa-wsyue       dart run scripts/transcribe.dart --kind wenet-ctc(final 模型)
#   gguf-sensevoice    test_audio/tools/funasr/runtime-avx2/llama-funasr-sensevoice.exe
# 用法:python scripts/probe_yue_draft_window.py [--interval 60] [--windows 10,15,20,30]
#       [--engines sherpa-sensevoice,sherpa-wsyue,gguf-sensevoice] [--gguf <path>]
# 產物:stdout 彙總表(每引擎×W:更新點數、平均 CER、平均解碼秒、RTF)。
import argparse
import shutil
import subprocess
import sys
import time
import wave
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from cer import edit_counts, normalize  # noqa: E402


def dart_exe():
    """flutter 的 dart 是 .bat,subprocess 只認 .exe — 解析 dart-sdk 內的實體。"""
    found = shutil.which('dart')
    if found and found.lower().endswith('.exe'):
        return found
    cand = Path(found).parent / 'cache/dart-sdk/bin/dart.exe' if found else None
    return str(cand) if cand and cand.exists() else 'dart'

ROOT = Path(__file__).parent.parent
GGUF_DEFAULT = ROOT / 'test_audio/models/sensevoice-gguf/sensevoice-small-q8.gguf'
EXE = ROOT / 'test_audio/tools/funasr/runtime-avx2/llama-funasr-sensevoice.exe'
SLICE = ROOT / 'test_audio/models/_draft_window_slice.wav'
OUT = ROOT / 'test_audio/models/_draft_window_hyp.txt'


def sherpa_env():
    """transcribe.dart 需要 sherpa DLL 目錄在 PATH(同 eval_*.ps1 的做法)。"""
    import os
    pub = Path(os.environ['LOCALAPPDATA']) / 'Pub/Cache/hosted/pub.dev'
    dll_dir = sorted(pub.glob('sherpa_onnx_windows-*/windows/x64'))[-1]
    env = dict(os.environ)
    env['PATH'] = str(dll_dir) + os.pathsep + env['PATH']
    env['SHERPA_ORT_DLL'] = str(dll_dir / 'onnxruntime.dll')
    return env


def slice_wav(src, t0, t1):
    """把 [t0, t1) 秒寫成暫存 wav(16k mono 16-bit)。"""
    with wave.open(str(src), 'rb') as r:
        rate = r.getframerate()
        r.setpos(int(t0 * rate))
        frames = r.readframes(int((t1 - t0) * rate))
    with wave.open(str(SLICE), 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(frames)


def decode(engine, wav, gguf, env):
    """回傳 (轉錄文字, 牆鐘秒)。"""
    if engine == 'gguf-sensevoice':
        cmd = [str(EXE), '-m', str(gguf), '-a', str(wav)]
    elif engine == 'sherpa-sensevoice':
        cmd = [dart_exe(), 'run', 'scripts/transcribe.dart', str(wav),
               '--kind', 'sensevoice', '--out', str(OUT)]
    elif engine == 'sherpa-wsyue':
        cmd = [dart_exe(), 'run', 'scripts/transcribe.dart', str(wav),
               '--model', str(ROOT / 'assets/models/wenet-yue'),
               '--kind', 'wenet-ctc', '--out', str(OUT)]
    else:
        raise ValueError(engine)
    t = time.perf_counter()
    p = subprocess.run(cmd, capture_output=True, cwd=str(ROOT), env=env)
    wall = time.perf_counter() - t
    if engine == 'gguf-sensevoice':
        text = p.stdout.decode('utf-8', 'replace').strip()
    else:
        if p.returncode != 0 or not OUT.exists():
            return '', wall
        text = OUT.read_text(encoding='utf-8').strip()
    return text, wall


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--wav', type=Path, default=ROOT / 'test_audio/16k-yue.wav')
    ap.add_argument('--ref', type=Path, default=ROOT / 'test_audio/yue.txt')
    ap.add_argument('--interval', type=float, default=60.0)
    ap.add_argument('--windows', default='10,15,20,30')
    ap.add_argument('--engines',
                    default='sherpa-sensevoice,sherpa-wsyue,gguf-sensevoice')
    ap.add_argument('--gguf', type=Path, default=GGUF_DEFAULT)
    args = ap.parse_args()

    env = sherpa_env()
    with wave.open(str(args.wav), 'rb') as r:
        dur = r.getnframes() / r.getframerate()
    ref_chars = normalize(args.ref.read_text(encoding='utf-8-sig'), 'zh')
    n_ref = len(ref_chars)
    print(f'音檔 {dur:.0f}s ref {n_ref} 字 interval {args.interval}s')

    engines = [e.strip() for e in args.engines.split(',') if e.strip()]
    windows = [float(w) for w in args.windows.split(',')]
    print(f'{"engine":<18} {"W":>4} {"n":>4} {"CER":>8} {"wall(s)":>8} {"RTF":>6}')
    for engine in engines:
        for w in windows:
            rates, walls, fails = [], [], 0
            t = w
            while t <= dur:
                slice_wav(args.wav, t - w, t)
                text, wall = decode(engine, SLICE, args.gguf, env)
                walls.append(wall)
                i0 = round((t - w) / dur * n_ref)
                i1 = round(t / dur * n_ref)
                ref_win = ref_chars[i0:i1]
                if ref_win:
                    hyp = normalize(text, 'zh')
                    s, d, i = edit_counts(ref_win, hyp)
                    rates.append((s + d + i) / len(ref_win))
                else:
                    fails += 1
                t += args.interval
            cer = sum(rates) / len(rates) if rates else float('nan')
            wall = sum(walls) / len(walls) if walls else float('nan')
            print(f'{engine:<18} {w:>4.0f} {len(rates):>4} {cer:>7.2%} '
                  f'{wall:>8.2f} {wall / w:>6.3f}')

    SLICE.unlink(missing_ok=True)
    OUT.unlink(missing_ok=True)


if __name__ == '__main__':
    main()
