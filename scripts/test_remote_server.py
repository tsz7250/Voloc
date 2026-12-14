"""Unit and concurrency tests for scripts/remote_server.py (no GPU required)."""
import asyncio
import json
import struct
import sys
import threading
import time
import unittest
from pathlib import Path
from unittest import mock

import numpy as np

sys.path.insert(0, str(Path(__file__).parent))
import remote_server as srv  # noqa: E402


def _pack_pcm(seconds: float = 1.1) -> bytes:
    samples = np.zeros(int(16000 * seconds), dtype='<f4')
    return struct.pack('<ii', 16000, len(samples) * 4) + samples.tobytes()


class FakeWs:
    """In-memory WebSocket double for exercising remote_server.handle()."""

    def __init__(self, incoming: list, remote_address=('127.0.0.1', 50000)):
        self.remote_address = remote_address
        self._q: asyncio.Queue = asyncio.Queue()
        for item in incoming:
            self._q.put_nowait(item)
        self.sent: list[dict] = []

    def push(self, item):
        self._q.put_nowait(item)

    def close_input(self):
        self._q.put_nowait(None)

    async def recv(self):
        item = await self._q.get()
        if item is None:
            raise StopAsyncIteration
        return item

    def __aiter__(self):
        return self

    async def __anext__(self):
        return await self.recv()

    async def send(self, payload: str):
        self.sent.append(json.loads(payload))


class RemoteServerTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        srv._auth_fails.clear()
        srv._asr_lock = asyncio.Lock()
        srv._llm_lock = asyncio.Lock()

    async def test_auth_lockout_includes_malformed_json(self):
        async def fast_sleep(_):
            pass

        with mock.patch.object(srv.asyncio, 'sleep', side_effect=fast_sleep):
            # 3 malformed JSON + 2 wrong tokens = 5 failures -> lockout on 6th.
            for raw in ['{bad', '{bad', '{bad',
                        json.dumps({'type': 'hello', 'token': '000000'}),
                        json.dumps({'type': 'hello', 'token': '111111'})]:
                ws = FakeWs([raw], remote_address=('10.0.0.9', 1234))
                await srv.handle(ws)
                self.assertEqual(ws.sent[-1],
                                 {'type': 'hello', 'ok': False, 'error': 'auth'})

            ws_locked = FakeWs(
                [json.dumps({'type': 'hello', 'token': srv.TOKEN})],
                remote_address=('10.0.0.9', 1235),
            )
            await srv.handle(ws_locked)
            self.assertEqual(
                ws_locked.sent[-1],
                {'type': 'hello', 'ok': False, 'error': 'rate_limit'},
            )

    async def test_stream_and_asr_never_overlap_under_asr_lock(self):
        active = 0
        max_active = 0
        lock = threading.Lock()

        def fake_asr(_samples):
            nonlocal active, max_active
            with lock:
                active += 1
                max_active = max(max_active, active)
            time.sleep(0.05)
            with lock:
                active -= 1
            return 'ok'

        pcm = _pack_pcm(1.2)
        ws_stream = FakeWs([
            json.dumps({'type': 'hello', 'token': srv.TOKEN}),
            json.dumps({'type': 'stream', 'action': 'audio'}),
            pcm,
            None,
        ])
        ws_asr = FakeWs([
            json.dumps({'type': 'hello', 'token': srv.TOKEN}),
            json.dumps({'type': 'asr', 'id': 1}),
            pcm,
            None,
        ])

        with mock.patch.object(srv, '_asr_blocking', side_effect=fake_asr):
            await asyncio.gather(srv.handle(ws_stream), srv.handle(ws_asr))
            # Let background stream task finish.
            await asyncio.sleep(0.12)

        self.assertEqual(max_active, 1)
        self.assertTrue(any(m.get('type') == 'asr' and m.get('text') == 'ok'
                            for m in ws_asr.sent))

    async def test_stop_not_blocked_by_inflight_stream_and_drops_stale(self):
        started = threading.Event()
        release = threading.Event()

        def blocking_asr(_samples):
            started.set()
            release.wait(timeout=2.0)
            return 'STALE'

        ws = FakeWs([
            json.dumps({'type': 'hello', 'token': srv.TOKEN}),
            json.dumps({'type': 'stream', 'action': 'audio'}),
            _pack_pcm(1.2),
        ])

        with mock.patch.object(srv, '_asr_blocking', side_effect=blocking_asr):
            task = asyncio.create_task(srv.handle(ws))
            # Wait until stream decode is running in worker thread.
            for _ in range(50):
                if started.is_set():
                    break
                await asyncio.sleep(0.01)
            self.assertTrue(started.is_set())

            # Send stop while decode is still blocked: must get '' reply at once.
            ws.push(json.dumps({'type': 'stream', 'action': 'stop'}))
            for _ in range(50):
                if any(m == {'type': 'stream', 'text': ''} for m in ws.sent):
                    break
                await asyncio.sleep(0.01)
            self.assertIn({'type': 'stream', 'text': ''}, ws.sent)

            # Release stale decode; gen mismatch must drop 'STALE'.
            release.set()
            await asyncio.sleep(0.05)
            ws.close_input()
            await task

        self.assertFalse(any(m.get('text') == 'STALE' for m in ws.sent))

    async def test_non_bytes_binary_frame_does_not_crash(self):
        ws = FakeWs([
            json.dumps({'type': 'hello', 'token': srv.TOKEN}),
            json.dumps({'type': 'asr', 'id': 1}),
            'unexpected text instead of bytes',
            json.dumps({'type': 'stream', 'action': 'audio'}),
            'also not bytes',
            None,
        ])
        await srv.handle(ws)
        self.assertEqual(ws.sent, [{'type': 'hello', 'ok': True}])

    def test_local_ip_prefers_udp_route_and_falls_back(self):
        fake_sock = mock.MagicMock()
        fake_sock.__enter__.return_value = fake_sock
        fake_sock.getsockname.return_value = ('192.168.1.42', 54321)
        with mock.patch.object(srv.socket, 'socket', return_value=fake_sock):
            self.assertEqual(srv._local_ip(), '192.168.1.42')

        with mock.patch.object(srv.socket, 'socket', side_effect=OSError('no route')), \
             mock.patch.object(srv.socket, 'gethostbyname', return_value='10.0.0.5'):
            self.assertEqual(srv._local_ip(), '10.0.0.5')

        with mock.patch.object(srv.socket, 'socket', side_effect=OSError('no route')), \
             mock.patch.object(srv.socket, 'gethostbyname', return_value='127.0.0.1'):
            self.assertIsNone(srv._local_ip())


if __name__ == '__main__':
    unittest.main()
