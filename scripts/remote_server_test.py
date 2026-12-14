# 遠端伺服器煙測 — 錯配對碼拒絕、ASR 送 wav、翻譯、偽串流。
# 用法: python scripts/remote_server_test.py [port]
import asyncio
import json
import struct
import sys
import wave
from pathlib import Path

import numpy as np
import websockets

ROOT = Path(__file__).parent.parent
PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8766
TOKEN = json.loads(
    (Path(__file__).parent / 'remote_server_config.json').read_text())['token']


def read_wav(path, max_secs=10.0):
    with wave.open(str(path), 'rb') as r:
        assert r.getframerate() == 16000 and r.getnchannels() == 1
        n = min(r.getnframes(), int(max_secs * 16000))
        return np.frombuffer(r.readframes(n), dtype=np.int16).astype(
            np.float32) / 32768.0


async def probe(token):
    async with websockets.connect(f'ws://127.0.0.1:{PORT}') as ws:
        await ws.send(json.dumps({'type': 'hello', 'token': token}))
        hello = json.loads(await ws.recv())
        if not hello.get('ok'):
            return 'auth-failed'

        # asr — 送 10 秒中文
        samples = read_wav(ROOT / 'test_audio/16k-ch.wav')
        await ws.send(json.dumps({
            'type': 'asr', 'id': 1, 'sampleRate': 16000,
            'numSamples': len(samples)}))
        await ws.send(struct.pack('<ii', 16000, len(samples) * 4) +
                      samples.astype('<f4').tobytes())
        reply = json.loads(await ws.recv())
        print(f'[asr] {reply["text"][:80]}')

        # translate
        await ws.send(json.dumps({
            'type': 'translate', 'id': 2, 'text': '今天天氣真好。',
            'source': 'zh', 'target': 'en', 'context': []}))
        tr = json.loads(await ws.recv())
        print(f'[translate] {tr["translation"]}')

        # stream — 3 個 1 秒塊
        for i in range(3):
            chunk = samples[i * 16000:(i + 1) * 16000]
            await ws.send(json.dumps({
                'type': 'stream', 'action': 'audio', 'sampleRate': 16000,
                'numSamples': len(chunk)}))
            await ws.send(struct.pack('<ii', 16000, len(chunk) * 4) +
                          chunk.astype('<f4').tobytes())
        texts = []
        for _ in range(3):
            texts.append(json.loads(await ws.recv()).get('text', ''))
        print(f'[stream] {texts}')
        await ws.send(json.dumps({'type': 'stream', 'action': 'stop'}))
        return 'ok'


async def main():
    # 錯配對碼 → 伺服器必須拒絕（握手 ok:false）
    r = await asyncio.wait_for(probe('000000'), timeout=10)
    print(f'[bad-token] {"rejected (correct)" if r == "auth-failed" else "UNEXPECTED: " + r}')
    if r != 'auth-failed':
        sys.exit(1)
    r = await asyncio.wait_for(probe(TOKEN), timeout=180)
    print(f'[result] {r}')
    sys.exit(0 if r == 'ok' else 1)


asyncio.run(main())
