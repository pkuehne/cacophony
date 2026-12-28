import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'protocol.dart';

/// A JSON-over-WebSocket connection with bounded inbound and outbound cost.
///
/// * inbound: frame size cap, token-bucket rate limit, schema strikes
/// * outbound: a queue that drains at the speed of the peer. A peer that falls
///   too far behind is dropped; it reconnects and receives current snapshots.
class JsonSocket {
  JsonSocket._(this._ws, this._raw, this._limits, this._rateLimited)
    : _tokens = _limits.messageBurst.toDouble();

  static const _guid = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';

  /// Completes the WebSocket handshake, or answers 400 and returns null.
  static Future<JsonSocket?> accept(
    HttpRequest req, {
    required Limits limits,
    required int maxMessageBytes,
    bool rateLimited = true,
  }) async {
    final key = req.headers.value('sec-websocket-key');
    if (!WebSocketTransformer.isUpgradeRequest(req) || key == null) {
      req.response.statusCode = HttpStatus.badRequest;
      await req.response.close();
      return null;
    }
    final res = req.response
      ..statusCode = HttpStatus.switchingProtocols
      ..headers.set(HttpHeaders.connectionHeader, 'Upgrade')
      ..headers.set(HttpHeaders.upgradeHeader, 'websocket')
      ..headers.set(
        'Sec-WebSocket-Accept',
        base64.encode(sha1.convert(utf8.encode('$key$_guid')).bytes),
      )
      ..headers.contentLength = 0;
    final raw = await res.detachSocket();
    // Small, latency-sensitive frames.
    raw.setOption(SocketOption.tcpNoDelay, true);
    final ws = WebSocket.fromUpgradedSocket(
      raw,
      serverSide: true,
      compression: CompressionOptions.compressionOff,
      maxPayloadLength: maxMessageBytes,
    );
    return JsonSocket._(ws, raw, limits, rateLimited);
  }

  final WebSocket _ws;
  final Socket _raw;
  final Limits _limits;
  final bool _rateLimited;
  final _queue = ListQueue<String>();
  int _queuedBytes = 0;
  bool _pumping = false;
  bool _closed = false;
  double _tokens;
  int _strikes = 0;
  final _sinceRefill = Stopwatch()..start();
  void Function()? _onClose;
  final Stopwatch lastSeen = Stopwatch()..start();

  bool get isClosed => _closed;

  /// Completes once the connection is finished, however that happened.
  Future<void> get done => _done.future;
  final _done = Completer<void>();

  void listen(void Function(Inbound) onMessage, void Function() onClose) {
    _onClose = onClose;
    _ws.listen(
      (data) {
        if (_closed) return;
        lastSeen.reset();
        if (_rateLimited && !_takeToken()) {
          close(WebSocketStatus.policyViolation, 'rate');
          return;
        }
        Inbound? msg;
        if (data is String) {
          try {
            msg = Inbound.parse(jsonDecode(data));
          } on FormatException {
            msg = null;
          }
        }
        if (msg == null) {
          sendError('bad_message', 'Message did not match the protocol.');
          if (++_strikes >= 5) close(WebSocketStatus.policyViolation, 'malformed');
          return;
        }
        onMessage(msg);
      },
      onError: (_) => _finish(),
      onDone: _finish,
      cancelOnError: true,
    );
  }

  bool _takeToken() {
    _tokens += _sinceRefill.elapsedMicroseconds / 1e6 * _limits.messagesPerSecond;
    _sinceRefill.reset();
    if (_tokens > _limits.messageBurst) _tokens = _limits.messageBurst.toDouble();
    if (_tokens < 1) return false;
    _tokens -= 1;
    return true;
  }

  void sendError(String code, String message) =>
      send(envelope('server.error', {'code': code, 'message': message}));

  void send(Map<String, Object?> message) => sendEncoded(jsonEncode(message));

  void sendEncoded(String text) {
    if (_closed) return;
    if (_queue.length >= _limits.maxQueuedMessages ||
        _queuedBytes + text.length > _limits.maxQueuedBytes) {
      kill();
      return;
    }
    _queue.add(text);
    _queuedBytes += text.length;
    if (!_pumping) unawaited(_pump());
  }

  Future<void> _pump() async {
    _pumping = true;
    try {
      while (_queue.isNotEmpty) {
        final text = _queue.removeFirst();
        // addStream (unlike add) completes only once the peer has taken it.
        await _ws.addStream(Stream<Object>.value(text));
        _queuedBytes -= text.length;
      }
    } catch (_) {
      _finish();
    } finally {
      _pumping = false;
    }
  }

  /// Graceful close: flushes what is queued, then forces the socket shut.
  ///
  /// The returned future completes when the peer has everything, or gave up.
  Future<void> close([int code = WebSocketStatus.normalClosure, String reason = '']) async {
    if (_closed) return;
    _finish();
    final deadline = Stopwatch()..start();
    while (_pumping && deadline.elapsedMilliseconds < 1000) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    try {
      await _ws.close(code, reason).timeout(const Duration(seconds: 2));
    } catch (_) {
      // Fall through to destroy.
    }
    _raw.destroy();
  }

  /// Immediate close, for peers that are not draining.
  void kill() {
    _finish();
    _raw.destroy();
  }

  void _finish() {
    if (_closed) return;
    _closed = true;
    _done.complete();
    final cb = _onClose;
    _onClose = null;
    cb?.call();
  }
}
