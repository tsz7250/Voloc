# Voloc 區網電腦伺服器 — 三種請求共用一個 WebSocket 埠:
#   asr       整段精修(transformers Qwen3-ASR-1.7B fp16, GPU)
#   translate 字幕翻譯(Qwen3-1.7B q4 GGUF via llama-cpp-python)
#   stream    偽串流預覽(同一 ASR 模型, 滾動 15 秒視窗重解碼)
# 協定: 首訊 {"type":"hello","token":...} 驗配對碼; 之後每個 asr/stream-audio
# 請求是「文字 JSON + 二進位 float32 LE(16kHz 單聲道)」一對訊息。
# 執行: 需 transformers>=5.13 的 venv(torch cu124) + llama-cpp-python。
# 模型路徑可用環境變數 VOLOC_ASR_MODEL / VOLOC_TRANSLATE_GGUF 覆蓋。
import asyncio
import hmac
import json
import os
import re
import secrets
import socket
import struct
import tempfile
import time
import wave
from pathlib import Path

import numpy as np
import websockets

ROOT = Path(__file__).parent.parent
PORT = int(os.environ.get('VOLOC_REMOTE_PORT', '8766'))
# setup script 裝在 remote_server/models；開發環境退回 remote_eval/models。
_ASR_DEFAULT = ROOT / 'remote_server/models/qwen3-asr-1.7b'
if not _ASR_DEFAULT.exists():
    _ASR_DEFAULT = ROOT / 'remote_eval/models/qwen3-asr-1.7b'
_GGUF_DEFAULT = ROOT / 'remote_server/models/Qwen_Qwen3-1.7B-Q4_K_M.gguf'
if not _GGUF_DEFAULT.exists():
    _GGUF_DEFAULT = ROOT / 'remote_eval/models/qwen3-text/Qwen_Qwen3-1.7B-Q4_K_M.gguf'
ASR_MODEL = Path(os.environ.get('VOLOC_ASR_MODEL', _ASR_DEFAULT))
TRANSLATE_GGUF = Path(os.environ.get('VOLOC_TRANSLATE_GGUF', _GGUF_DEFAULT))
CONFIG_FILE = Path(__file__).parent / 'remote_server_config.json'

# 偽串流視窗與節流 — 對齊手機 yue 草稿規則（draftRedecodeDue）：
# new ≥ 1.0s 且 new ≥ 1.2 × 上次解碼耗時（自節流，GPU duty <45%）；
# 前綴近段落尾（28s）跳過，pass-2 接手。
STREAM_WINDOW_SECS = 15.0
STREAM_MIN_NEW_SECS = 1.0
STREAM_PACING = 1.2
STREAM_TAIL_SKIP_SECS = 28.0

# 配對碼持久化: 首次啟動產生 6 位碼, 之後沿用(手機配對一次終身有效)。
def load_token():
    try:
        return json.loads(CONFIG_FILE.read_text())['token']
    except Exception:
        token = f'{secrets.randbelow(1000000):06d}'
        CONFIG_FILE.write_text(json.dumps({'token': token}))
        return token


TOKEN = load_token()

# ── 模型載入(啟動時一次，延遲至 main() 以便單元測試在無 GPU 環境匯入) ──

_asr_processor = None
_asr_model = None
_llm = None


def _load_models():
    global _asr_processor, _asr_model, _llm
    import torch
    from llama_cpp import Llama
    from transformers import AutoProcessor, AutoModelForMultimodalLM

    print(f'Loading ASR model: {ASR_MODEL}', flush=True)
    _asr_processor = AutoProcessor.from_pretrained(str(ASR_MODEL))
    _asr_model = AutoModelForMultimodalLM.from_pretrained(
        str(ASR_MODEL), dtype=torch.float16).to('cuda').eval()

    print(f'Loading translation model: {TRANSLATE_GGUF}', flush=True)
    _llm = Llama(
        model_path=str(TRANSLATE_GGUF), n_ctx=2048, n_gpu_layers=-1,
        verbose=False)

_asr_lock = asyncio.Lock()
_llm_lock = asyncio.Lock()
_CHUNK_WAV = Path(tempfile.gettempdir()) / 'voloc_remote_chunk.wav'
# 每 IP 配對碼錯誤限流：連續錯 5 次封鎖 60 秒，避免區網暴力猜解 6 位碼。
_AUTH_MAX_FAILS = 5
_AUTH_LOCKOUT_SECS = 60.0
_auth_fails: dict[str, tuple[int, float]] = {}


def _write_wav(samples: np.ndarray, path: Path):
    pcm = (np.clip(samples, -1, 1) * 32767).astype(np.int16)
    with wave.open(str(path), 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(16000)
        w.writeframes(pcm.tobytes())


def _asr_blocking(samples: np.ndarray) -> str:
    """整段解碼(阻塞, 呼叫端包 to_thread)。共用暫存 wav — ASR 已由鎖序列化。"""
    import torch
    _write_wav(samples, _CHUNK_WAV)
    inputs = _asr_processor.apply_transcription_request(
        audio=str(_CHUNK_WAV)).to(_asr_model.device, _asr_model.dtype)
    with torch.inference_mode():
        out = _asr_model.generate(**inputs, max_new_tokens=512, do_sample=False)
    ids = out[:, inputs['input_ids'].shape[1]:]
    return _asr_processor.decode(ids, return_format='transcription_only')[0]


_LANG_NAME = {'zh': 'Chinese', 'yue': 'Chinese', 'en': 'English',
              'target': {'en': 'English', 'zh': 'Simplified Chinese'}}


def _translate_blocking(text: str, target: str, context: list) -> str:
    ctx = ''
    if context:
        ctx = '\n\n前文譯文(保持用語一致):\n' + '\n'.join(
            f'- {c}' for c in context[-2:])
    src = 'Chinese (input may be Cantonese written as Chinese)' \
        if target == 'en' else 'English'
    sys = (
        'You are a translator for live speech-to-text transcripts. '
        f'Translate the user text from {src} into {_LANG_NAME["target"][target]}. '
        'Output ONLY the translation, no notes. Keep proper nouns consistent '
        'with the context. Match the casual tone of speech. /no_think')
    messages = [{'role': 'system', 'content': sys + ctx},
                {'role': 'user', 'content': text}]
    out = _llm.create_chat_completion(
        messages=messages, max_tokens=512, temperature=0.1)
    text = out['choices'][0]['message']['content'] or ''
    # Qwen3 hybrid thinking — 即使 /no_think 也可能殘留空 think 塊。
    open_tag = chr(60) + 'think' + chr(62)
    close_tag = chr(60) + '/' + 'think' + chr(62)
    text = re.sub(open_tag + '.*?' + close_tag, '', text, flags=re.S).strip()
    return text


class Conn:
    """一條連線的狀態 — stream 視窗緩衝與節流。gen 供 stop 拋棄在飛解碼。"""

    def __init__(self):
        self.chunks: list[np.ndarray] = []
        self.buf_samples = 0
        self.new_secs = 0.0
        self.decoding = False
        self.gen = 0
        self.last_wall = 0.0

    def append(self, samples: np.ndarray):
        self.chunks.append(samples)
        self.buf_samples += len(samples)
        self.new_secs += len(samples) / 16000.0
        # 視窗上限 — 只留最近 STREAM_WINDOW_SECS 秒。
        cap = int(STREAM_WINDOW_SECS * 16000)
        while self.buf_samples > cap and self.chunks:
            drop = self.chunks.pop(0)
            self.buf_samples -= len(drop)

    def window(self) -> np.ndarray | None:
        if not self.chunks:
            return None
        return np.concatenate(self.chunks)

    def clear(self):
        self.chunks.clear()
        self.buf_samples = 0
        self.new_secs = 0.0
        self.decoding = False


def _read_binary(data: bytes) -> np.ndarray:
    sr, byte_len = struct.unpack('<ii', data[:8])
    samples = np.frombuffer(data[8:8 + byte_len], dtype='<f4').copy()
    return samples


async def _decode_stream(ws, conn: Conn):
    """偽串流 — 手機 yue 草稿同款規則:
    new ≥ 1.0s 且 new ≥ 1.2 × last_wall（自節流）、前綴 < 28s（尾段 pass-2 接手）。
    stop（gen 變號）後拋棄在飛結果 — 避免舊段文字復活成新段草稿。"""
    prefix = conn.buf_samples / 16000.0
    if (conn.decoding or conn.new_secs < STREAM_MIN_NEW_SECS
            or conn.new_secs < STREAM_PACING * conn.last_wall
            or prefix >= STREAM_TAIL_SKIP_SECS):
        return
    conn.decoding = True
    gen = conn.gen
    buf = conn.window()
    conn.new_secs = 0.0
    try:
        t0 = time.perf_counter()
        async with _asr_lock:
            text = await asyncio.to_thread(_asr_blocking, buf)
        conn.last_wall = time.perf_counter() - t0
        if gen == conn.gen and buf is not None:
            await ws.send(json.dumps({'type': 'stream', 'text': text}))
    except Exception as e:
        print(f'stream decode failed: {e}', flush=True)
    finally:
        conn.decoding = False


def _is_locked_out(ip: str, now: float) -> bool:
    fails, until = _auth_fails.get(ip, (0, 0.0))
    if until > now:
        return True
    if until > 0.0:
        _auth_fails.pop(ip, None)
    return False


def _record_auth_fail(ip: str, now: float) -> None:
    fails, _ = _auth_fails.get(ip, (0, 0.0))
    fails += 1
    until = now + _AUTH_LOCKOUT_SECS if fails >= _AUTH_MAX_FAILS else 0.0
    _auth_fails[ip] = (fails, until)


async def handle(ws):
    peer = ws.remote_address
    ip = peer[0] if isinstance(peer, tuple) and peer else str(peer)
    now = time.monotonic()
    if _is_locked_out(ip, now):
        await ws.send(json.dumps({'type': 'hello', 'ok': False, 'error': 'rate_limit'}))
        return
    # 握手 — 首訊必須是 hello + 正確配對碼。
    raw = await ws.recv()
    try:
        hello = json.loads(raw)
    except Exception:
        hello = None
    token = hello.get('token') if isinstance(hello, dict) else None
    if (not isinstance(hello, dict) or hello.get('type') != 'hello'
            or not isinstance(token, str)
            or not hmac.compare_digest(token, TOKEN)):
        _record_auth_fail(ip, time.monotonic())
        await asyncio.sleep(1.0)
        await ws.send(json.dumps({'type': 'hello', 'ok': False, 'error': 'auth'}))
        return
    _auth_fails.pop(ip, None)
    await ws.send(json.dumps({'type': 'hello', 'ok': True}))
    print(f'client connected: {peer}', flush=True)
    conn = Conn()
    try:
        async for message in ws:
            if isinstance(message, bytes):
                continue  # 二進位幀一律跟在文字請求後, 不單獨處理。
            msg = json.loads(message)
            mtype = msg.get('type')
            if mtype == 'asr':
                data = await ws.recv()  # 對應的二進位幀
                if not isinstance(data, bytes):
                    continue
                samples = _read_binary(data)
                try:
                    async with _asr_lock:
                        text = await asyncio.to_thread(_asr_blocking, samples)
                    print(f'[asr] {peer} {len(samples) / 16000:.1f}s '
                          f'-> {text[:40]}', flush=True)
                    await ws.send(json.dumps(
                        {'type': 'asr', 'id': msg['id'], 'text': text}))
                except Exception as e:
                    print(f'asr failed: {e}', flush=True)
                    await ws.send(json.dumps(
                        {'type': 'asr', 'id': msg['id'], 'text': ''}))
            elif mtype == 'translate':
                try:
                    async with _llm_lock:
                        out = await asyncio.to_thread(
                            _translate_blocking, msg['text'],
                            msg.get('target', 'en'), msg.get('context', []))
                    print(f'[translate] {peer} {msg["text"][:20]} -> {out[:40]}',
                          flush=True)
                    await ws.send(json.dumps(
                        {'type': 'translate', 'id': msg['id'],
                         'translation': out}))
                except Exception as e:
                    print(f'translate failed: {e}', flush=True)
                    await ws.send(json.dumps(
                        {'type': 'translate', 'id': msg['id'],
                         'translation': ''}))
            elif mtype == 'stream':
                action = msg.get('action')
                if action == 'stop':
                    conn.gen += 1
                    conn.clear()
                    await ws.send(json.dumps({'type': 'stream', 'text': ''}))
                else:
                    data = await ws.recv()
                    if not isinstance(data, bytes):
                        continue
                    conn.append(_read_binary(data))
                    asyncio.create_task(_decode_stream(ws, conn))
    except websockets.ConnectionClosed:
        pass
    finally:
        print(f'client disconnected: {peer}', flush=True)


def _local_ip() -> str | None:
    """取得主要對外路由的單一區網 IPv4（不送出封包），失敗退回 hostname 解析。"""
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(('8.8.8.8', 80))
            ip = s.getsockname()[0]
            if ip and not ip.startswith('127.'):
                return ip
    except OSError:
        pass
    try:
        ip = socket.gethostbyname(socket.gethostname())
        if ip and not ip.startswith('127.'):
            return ip
    except OSError:
        pass
    return None


async def main():
    _load_models()
    lan_ip = _local_ip()
    lan_hint = f' (LAN: ws://{lan_ip}:{PORT})' if lan_ip else ''
    print(f'Voloc remote server on ws://0.0.0.0:{PORT}{lan_hint}  配對碼: {TOKEN}',
          flush=True)
    async with websockets.serve(handle, '0.0.0.0', PORT, max_size=32 << 20):
        await asyncio.Future()


if __name__ == '__main__':
    asyncio.run(main())
