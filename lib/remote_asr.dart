import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:web_socket_channel/web_socket_channel.dart';

/// 區網電腦退回本地引擎的種類（供 UI 顯示一次性提示）。
enum RemoteFallbackKind { asr, stream, translate }

/// 區網電腦設定 — enabled/host/port/token 來自 kSettings；isolate 間可傳送。
class RemoteConfig {
  final bool enabled;
  final String host;
  final int port;
  final String token;
  const RemoteConfig({
    this.enabled = true,
    this.host = '',
    this.port = 8766,
    this.token = '',
  });

  bool get isConfigured => host.isNotEmpty && token.isNotEmpty;
  bool get isActive => enabled && isConfigured;

  @override
  bool operator ==(Object other) =>
      other is RemoteConfig &&
      other.enabled == enabled &&
      other.host == host &&
      other.port == port &&
      other.token == token;

  @override
  int get hashCode => Object.hash(enabled, host, port, token);
}

/// 區網電腦 WS client — 三種請求（asr / translate / stream）共用一條連線。
///
/// 無 Flutter 依賴，ASR isolate、VAD isolate、UI isolate 各自持有實例。
/// 連線是惰性的：首次請求才連，斷線後帶冷卻地重連；失敗一律回 null，
/// 呼叫端負責退回本地路徑。
class RemoteClient {
  RemoteClient({
    required RemoteConfig config,
    this.onStreamText,
    this.onUp,
    this.onDown,
  }) : _cfg = config;

  RemoteConfig _cfg;
  final void Function(String text)? onStreamText;
  final void Function()? onUp;
  final void Function()? onDown;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  bool _authed = false;
  bool _connecting = false;
  DateTime _lastAttempt = DateTime.fromMillisecondsSinceEpoch(0);
  int _seq = 0;
  Completer<bool>? _hello;
  bool _streamMuted = false;
  final Map<int, Completer<dynamic>> _pending = {};
  static const _connectCooldown = Duration(seconds: 3);

  bool get healthy => _authed;

  void configure(RemoteConfig config) {
    if (_cfg == config) return;
    _cfg = config;
    _drop(silent: true);
  }

  Future<bool> connect() async {
    if (_authed || _connecting || !_cfg.isActive) return _authed;
    final now = DateTime.now();
    if (now.difference(_lastAttempt) < _connectCooldown) return _authed;
    _lastAttempt = now;
    _connecting = true;
    try {
      final ch = WebSocketChannel.connect(
        Uri.parse('ws://${_cfg.host}:${_cfg.port}'),
      );
      await ch.ready.timeout(const Duration(seconds: 3));
      _channel = ch;
      _hello = Completer<bool>();
      _sub = ch.stream.listen(_onData, onDone: _onDown, onError: (_) => _onDown());
      _send(jsonEncode({'type': 'hello', 'token': _cfg.token}));
      // 等握手結果 — 伺服器回 {"type":"hello","ok":true} 或關閉連線。
      final ok = await _hello!.future.timeout(const Duration(seconds: 3));
      if (!ok) {
        _drop(silent: true);
        return false;
      }
      _authed = true;
      onUp?.call();
      return true;
    } catch (_) {
      _drop(silent: true);
      return false;
    } finally {
      _connecting = false;
    }
  }

  /// 整段精修 — 回 null 表示失敗/逾時（呼叫端退回本地）。
  Future<String?> transcribe(
      Float32List samples, int sampleRate, Duration timeout) async {
    return _request({
      'type': 'asr',
      'sampleRate': sampleRate,
      'numSamples': samples.length,
    }, binary: samples, timeout: timeout);
  }

  /// 字幕翻譯 — [context] 為前段譯文（舊→新，至多 2 條）。
  Future<String?> translate(
      String text, String source, String target, List<String> context,
      {Duration timeout = const Duration(seconds: 10)}) {
    return _request({
      'type': 'translate',
      'text': text,
      'source': source,
      'target': target,
      'context': context,
    }, timeout: timeout);
  }

  /// 共同形：connect → id/pending → 送 JSON(+二進位) → 等回覆 → 清理。
  Future<String?> _request(Map<String, dynamic> payload,
      {Float32List? binary, required Duration timeout}) async {
    if (!await connect()) return null;
    final id = ++_seq;
    final done = Completer<dynamic>();
    _pending[id] = done;
    _send(jsonEncode({...payload, 'id': id}));
    if (binary != null) _sendBinary(binary);
    try {
      final reply = await done.future.timeout(timeout);
      return reply is String ? reply : null;
    } catch (_) {
      return null;
    } finally {
      _pending.remove(id);
    }
  }

  /// 偽串流：送出音訊塊（伺服器自行節流、回傳視窗文字）。
  void feedStream(Float32List samples) {
    if (!_authed) return;
    _streamMuted = false;
    _send(jsonEncode({
      'type': 'stream',
      'action': 'audio',
      'sampleRate': 16000,
      'numSamples': samples.length,
    }));
    _sendBinary(samples);
  }

  /// 段落結束 — 伺服器清空視窗緩衝。靜音到下次 feedStream：擋掉伺服器
  /// 在飛解碼的過期文字（否則舊段內容會復活成草稿，畫面出現 2 段）。
  void stopStream() {
    if (!_authed) return;
    _streamMuted = true;
    _send(jsonEncode({'type': 'stream', 'action': 'stop'}));
  }

  void _send(Object message) {
    try {
      _channel?.sink.add(message);
    } catch (_) {
      _onDown();
    }
  }

  void _sendBinary(Float32List samples) {
    final bytes = BytesBuilder();
    final header = ByteData(8);
    header.setInt32(0, 16000, Endian.little);
    header.setInt32(4, samples.length * 4, Endian.little);
    bytes.add(header.buffer.asUint8List());
    bytes.add(samples.buffer.asUint8List(
        samples.offsetInBytes, samples.length * 4));
    try {
      _channel?.sink.add(bytes.takeBytes());
    } catch (_) {
      _onDown();
    }
  }

  void _onData(dynamic message) {
    if (message is! String) return;
    final Map<String, dynamic> msg;
    try {
      final decoded = jsonDecode(message);
      if (decoded is! Map<String, dynamic>) return;
      msg = decoded;
    } catch (_) {
      return;
    }
    switch (msg['type']) {
      case 'hello':
        if (_hello != null && !_hello!.isCompleted) {
          _hello!.complete(msg['ok'] == true);
        }
      case 'asr' || 'translate':
        _pending.remove(msg['id'])?.complete(msg['text'] ?? msg['translation']);
      case 'stream':
        if (_streamMuted) return;
        onStreamText?.call(msg['text'] as String? ?? '');
    }
  }

  void _onDown() {
    if (!_authed && _channel == null) return;
    _drop(silent: false);
  }

  void _drop({required bool silent}) {
    final wasUp = _authed;
    _authed = false;
    if (_hello != null && !_hello!.isCompleted) _hello!.complete(false);
    _hello = null;
    for (final p in _pending.values) {
      if (!p.isCompleted) p.complete(null);
    }
    _pending.clear();
    _sub?.cancel();
    _sub = null;
    _channel?.sink.close();
    _channel = null;
    if (wasUp && !silent) onDown?.call();
  }

  void dispose() => _drop(silent: true);
}
