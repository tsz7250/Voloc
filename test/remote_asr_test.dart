import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voloc/remote_asr.dart';

/// In-process WS server speaking the 區網電腦 protocol — canned replies.
class FakeServer {
  final HttpServer server;
  String asrText = '你好世界';
  Duration asrDelay = Duration.zero;
  final List<Float32List> received = [];
  final List<int> sampleRates = [];
  int streamReplies = 0;
  WebSocket? lastSocket;

  Future<void> kick() => lastSocket!.close();

  FakeServer._(this.server);

  static Future<FakeServer> start({String token = '123456'}) async {
    final srv = await HttpServer.bind('127.0.0.1', 0);
    final fake = FakeServer._(srv);
    srv.listen((req) async {
      final ws = await WebSocketTransformer.upgrade(req);
      Map<String, dynamic>? pending; // 等待二進位幀的請求（asr / stream audio）。
      await for (final message in ws) {
        if (message is! String) {
          if (pending == null) continue;
          final data = Uint8List.fromList(message as List<int>);
          final bd = ByteData.sublistView(data);
          final type = pending['type'];
          if (type == 'asr') {
            fake.sampleRates.add(bd.getInt32(0, Endian.little));
            final n = bd.getInt32(4, Endian.little);
            fake.received.add(
                Float32List.fromList(data.buffer.asFloat32List(8, n ~/ 4)));
            if (fake.asrDelay > Duration.zero) {
              await Future<void>.delayed(fake.asrDelay);
            }
            ws.add(jsonEncode(
                {'type': 'asr', 'id': pending['id'], 'text': fake.asrText}));
          } else if (type == 'stream') {
            fake.streamReplies++;
            ws.add(jsonEncode({'type': 'stream', 'text': 'PARTIAL'}));
          }
          pending = null;
          continue;
        }
        final msg = jsonDecode(message) as Map<String, dynamic>;
        if (msg['type'] == 'hello') {
          if (msg['token'] != token) {
            ws.add(jsonEncode({'type': 'hello', 'ok': false}));
            await ws.close();
            return;
          }
          ws.add(jsonEncode({'type': 'hello', 'ok': true}));
          fake.lastSocket = ws;
          continue;
        }
        final type = msg['type'];
        if (type == 'asr' || (type == 'stream' && msg['action'] == 'audio')) {
          pending = msg; // 二進位幀接著來。
        } else if (type == 'translate') {
          ws.add(jsonEncode({
            'type': 'translate',
            'id': msg['id'],
            'translation': 'translated:${msg['text']}',
          }));
        } else if (type == 'stream' && msg['action'] == 'stop') {
          ws.add(jsonEncode({'type': 'stream', 'text': ''}));
          // 模擬 server 端在飛解碼完成後送出的過期文字。
          ws.add(jsonEncode({'type': 'stream', 'text': 'STALE'}));
        }
      }
    });
    return fake;
  }

  int get port => server.port;
  Future<void> close() => server.close();
}

RemoteConfig cfg(FakeServer s, {String token = '123456'}) =>
    RemoteConfig(host: '127.0.0.1', port: s.port, token: token);

void main() {
  test('connect + transcribe — binary header 與樣本完整送達', () async {
    final server = await FakeServer.start();
    final client = RemoteClient(config: cfg(server));
    expect(await client.connect(), isTrue);
    expect(client.healthy, isTrue);

    final samples = Float32List.fromList([0.1, -0.2, 0.3]);
    final out = await client
        .transcribe(samples, 16000, const Duration(seconds: 5));
    expect(out, '你好世界');
    expect(server.sampleRates.single, 16000);
    expect(server.received.single.length, 3);
    expect(server.received.single[1], closeTo(-0.2, 1e-6));

    client.dispose();
    await server.close();
  });

  test('錯誤配對碼 — 連不上、transcribe 回 null', () async {
    final server = await FakeServer.start();
    final client = RemoteClient(config: cfg(server, token: '000000'));
    expect(await client.connect(), isFalse);
    expect(client.healthy, isFalse);
    final out = await client.transcribe(
        Float32List(16), 16000, const Duration(seconds: 2));
    expect(out, isNull);
    client.dispose();
    await server.close();
  });

  test('逾時 — 回 null 且連線仍健康', () async {
    final server = await FakeServer.start();
    server.asrDelay = const Duration(milliseconds: 500);
    final client = RemoteClient(config: cfg(server));
    await client.connect();
    final out = await client.transcribe(
        Float32List(160), 16000, const Duration(milliseconds: 50));
    expect(out, isNull);
    expect(client.healthy, isTrue);
    client.dispose();
    await server.close();
  });

  test('translate — 回譯文；stream — onStreamText 收到更新', () async {
    final server = await FakeServer.start();
    final texts = <String>[];
    final client = RemoteClient(
        config: cfg(server), onStreamText: texts.add);
    await client.connect();
    final tr = await client.translate('你好', 'zh', 'en', const []);
    expect(tr, 'translated:你好');

    client.feedStream(Float32List(160));
    // 伺服器回 PARTIAL — 等 client callback。
    for (var i = 0; i < 100 && texts.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(texts, contains('PARTIAL'));
    client.stopStream();
    // stop 後靜音 — 伺服器回的 '' 與過期 'STALE' 都不得進 onStreamText。
    for (var i = 0; i < 30; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(texts.where((t) => t == 'STALE'), isEmpty);
    // 下一次 feedStream 解除靜音 — 新推送重新到達。
    final countBefore = texts.length;
    client.feedStream(Float32List(160));
    for (var i = 0; i < 100 && texts.length == countBefore; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(texts.length, greaterThan(countBefore));
    expect(texts.last, 'PARTIAL');
    client.dispose();
    await server.close();
  });

  test('伺服器斷線 — onDown 觸發一次、healthy 變 false', () async {
    final server = await FakeServer.start();
    var downs = 0;
    final client = RemoteClient(
        config: cfg(server), onDown: () => downs++);
    await client.connect();
    expect(client.healthy, isTrue);
    await server.kick();
    for (var i = 0; i < 300 && downs == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(downs, 1);
    expect(client.healthy, isFalse);
    client.dispose();
  });

  test('RemoteConfig(enabled: false) — isActive 為 false 且不連線', () async {
    final server = await FakeServer.start();
    final disabled = RemoteConfig(
        enabled: false, host: '127.0.0.1', port: server.port, token: '123456');
    expect(disabled.isConfigured, isTrue);
    expect(disabled.isActive, isFalse);
    final client = RemoteClient(config: disabled);
    expect(await client.connect(), isFalse);
    expect(client.healthy, isFalse);
    client.dispose();
    await server.close();
  });

  test('壞 JSON 與重複 hello 不會拋出例外', () async {
    final server = await FakeServer.start();
    final client = RemoteClient(config: cfg(server));
    expect(await client.connect(), isTrue);
    // 送異常 JSON 與重複 hello — client 應忽略並維持健康連線。
    server.lastSocket!.add('{not json');
    server.lastSocket!.add(jsonEncode({'type': 'hello', 'ok': true}));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(client.healthy, isTrue);
    final out = await client.transcribe(
        Float32List(16), 16000, const Duration(seconds: 2));
    expect(out, '你好世界');
    client.dispose();
    await server.close();
  });
}
