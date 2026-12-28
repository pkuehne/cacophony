import 'dart:async';
import 'dart:io';

import 'bundle.dart';
import 'http_util.dart';
import 'json_socket.dart';
import 'session.dart';
import 'storage.dart';

/// The only listener reachable from other devices.
///
/// Routes: `/` and shell files, `/ws`, and `/m/<capability>/…` for the active
/// module's participant files. There is no administrative or host route.
class LanServer {
  LanServer._(this._session, this._server, this.ip) : port = _server.port;

  final SessionController _session;
  final HttpServer _server;
  final String ip;
  int _sockets = 0;


  /// Kept separately: the OS may close [_server] while the app is suspended.
  final int port;
  String get authority => '$ip:$port';
  String get origin => 'http://$authority';

  static Future<LanServer> bind(SessionController session, String ip, int preferredPort) async {
    HttpServer server;
    try {
      server = await HttpServer.bind(ip, preferredPort);
    } on SocketException {
      server = await HttpServer.bind(ip, 0);
    }
    server
      ..idleTimeout = const Duration(seconds: 30)
      ..serverHeader = null;
    final s = LanServer._(session, server, ip);
    server.listen(s._safely, onError: (_) {});
    return s;
  }

  Future<void> close() => _server.close(force: true);
  Future<bool> isAlive() => canConnect(InternetAddress(ip), port);

  Future<void> _safely(HttpRequest req) async {
    try {
      await _handle(req);
    } catch (e) {
      _session.log.warn('lan.request_failed', {'error': e.runtimeType});
      try {
        await sendStatus(req, HttpStatus.internalServerError);
      } catch (_) {
        // Headers were already sent or the peer is gone.
      }
    }
  }

  Future<void> _handle(HttpRequest req) async {
    // Exact Host match defeats DNS rebinding.
    if (req.headers.value('host') != authority) {
      return sendStatus(req, HttpStatus.misdirectedRequest, 'Unexpected host.');
    }
    final path = safeSegments(req);
    if (path == null) return sendStatus(req, HttpStatus.badRequest);
    if (path.length == 1 && path[0] == 'ws') return _webSocket(req);
    if (req.method != 'GET' && req.method != 'HEAD') {
      return sendStatus(req, HttpStatus.methodNotAllowed);
    }
    if (path.length > 2 && path[0] == 'm') return _module(req, path);

    final name = path.isEmpty ? 'index.html' : path.join('/');
    final asset = _session.bundle.shellAsset(name);
    final type = WebBundle.contentType(name);
    if (asset == null || type == null) return sendStatus(req, HttpStatus.notFound);
    await sendBytes(req, await _session.bundle.bytes(asset), type, csp: _shellCsp);
  }

  // Explicit origins accompany 'self' because older WebKit does not match
  // 'self' for ws: URLs or inside sandboxed frames.
  String get _shellCsp => [
    "default-src 'none'",
    "script-src 'self'",
    "style-src 'self'",
    "img-src 'self' data:",
    "connect-src 'self' ws://$authority",
    "frame-src 'self' $origin",
    "base-uri 'none'",
    "form-action 'none'",
    "frame-ancestors ${_ancestors(const [])}",
  ].join('; ');

  String get _moduleCsp => [
    "default-src 'none'",
    "script-src 'self' $origin",
    "style-src 'self' $origin 'unsafe-inline'",
    "img-src 'self' $origin data: blob:",
    "media-src 'self' $origin data: blob:",
    "font-src 'self' $origin data:",
    "connect-src 'self' $origin",
    "base-uri 'none'",
    "form-action 'none'",
    "frame-ancestors ${_ancestors(["'self'", origin])}",
  ].join('; ');

  String _ancestors(List<String> own) {
    final all = [...own, ..._session.devFrameAncestors];
    return all.isEmpty ? "'none'" : all.join(' ');
  }

  Future<void> _webSocket(HttpRequest req) async {
    if (req.headers.value('origin') != origin) {
      _session.log.warn('lan.ws_origin_rejected');
      return sendStatus(req, HttpStatus.forbidden, 'Unexpected origin.');
    }
    if (_sockets >= _session.limits.maxSockets) {
      return sendStatus(req, HttpStatus.serviceUnavailable, 'Too many connections.');
    }
    _sockets++;
    JsonSocket? socket;
    try {
      socket = await JsonSocket.accept(
        req,
        limits: _session.limits,
        maxMessageBytes: _session.limits.maxClientMessageBytes,
      );
    } finally {
      if (socket == null) _sockets--;
    }
    if (socket == null) return;
    unawaited(socket.done.whenComplete(() => _sockets--));
    _session.acceptParticipantSocket(socket);
  }

  Future<void> _module(HttpRequest req, List<String> path) async {
    final a = _session.activity;
    final participantId = a?.assetTokens[path[1]];
    if (a == null || participantId == null || !a.eligible.contains(participantId)) {
      return sendStatus(req, HttpStatus.notFound);
    }
    // Participant pages run in a sandboxed frame with an opaque origin, so
    // their own module scripts and fetches need CORS. The capability in the
    // path, not the origin, is what authorises the request.
    req.response.headers.set('Access-Control-Allow-Origin', '*');

    if (path[2] == '~asset') {
      final id = path.length == 4 ? path[3] : '';
      if (!a.exposedAssets.contains(id)) return await sendStatus(req, HttpStatus.notFound);
      try {
        final asset = await _session.storageFor(a).getAsset(id);
        if (asset == null) return await sendStatus(req, HttpStatus.notFound);
        return await sendBytes(req, asset.bytes, asset.contentType, csp: _moduleCsp);
      } on StorageException {
        return await sendStatus(req, HttpStatus.notFound);
      }
    }
    final name = path.sublist(2).join('/');
    final asset = _session.bundle.sdkAsset(name) ?? a.module.resolve(name, host: false);
    final type = WebBundle.contentType(name);
    if (asset == null || type == null) return sendStatus(req, HttpStatus.notFound);
    await sendBytes(req, await _session.bundle.bytes(asset), type, csp: _moduleCsp);
  }
}
