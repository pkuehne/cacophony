import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'activity.dart';
import 'bundle.dart';
import 'http_util.dart';
import 'json_socket.dart';
import 'session.dart';
import 'storage.dart';

/// Loopback-only listener for the host WebView.
///
/// Everything lives under `/h/<capability>/`, where the capability belongs to
/// one activity instance and dies with it.
class HostServer {
  HostServer._(this._session, this._server) : port = _server.port;

  final SessionController _session;
  final HttpServer _server;


  /// Kept separately: the OS may close [_server] while the app is suspended.
  final int port;
  String get authority => '127.0.0.1:$port';
  String get origin => 'http://$authority';

  static Future<HostServer> bind(SessionController session, {int port = 0}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    server.serverHeader = null;
    final s = HostServer._(session, server);
    server.listen(s._safely, onError: (_) {});
    return s;
  }

  Future<void> close() => _server.close(force: true);
  Future<bool> isAlive() => canConnect(InternetAddress.loopbackIPv4, port);

  Future<void> _safely(HttpRequest req) async {
    try {
      await _handle(req);
    } catch (e) {
      _session.log.warn('host.request_failed', {'error': e.runtimeType});
      try {
        await sendStatus(req, HttpStatus.internalServerError);
      } catch (_) {
        // Headers were already sent or the peer is gone.
      }
    }
  }

  String get _csp => [
    "default-src 'none'",
    "script-src 'self'",
    "style-src 'self' 'unsafe-inline'",
    "img-src 'self' data: blob:",
    "media-src 'self' data: blob:",
    "font-src 'self' data:",
    "connect-src 'self' ws://$authority",
    "base-uri 'none'",
    "form-action 'none'",
    "frame-ancestors ${_session.devFrameAncestors.isEmpty ? "'none'" : _session.devFrameAncestors.join(' ')}",
  ].join('; ');

  Future<void> _handle(HttpRequest req) async {
    final remote = req.connectionInfo?.remoteAddress;
    if (req.headers.value('host') != authority || remote == null || !remote.isLoopback) {
      return sendStatus(req, HttpStatus.misdirectedRequest);
    }
    final path = safeSegments(req);
    final a = _session.activity;
    if (path == null || path.length < 3 || path[0] != 'h' || a == null || path[1] != a.hostToken) {
      return sendStatus(req, HttpStatus.notFound);
    }
    if (path.length == 3 && path[2] == 'ws') {
      if (req.headers.value('origin') != origin) return sendStatus(req, HttpStatus.forbidden);
      final socket = await JsonSocket.accept(
        req,
        limits: _session.limits,
        maxMessageBytes: _session.limits.maxHostMessageBytes,
        rateLimited: false,
      );
      if (socket != null) _session.acceptHostSocket(a, socket);
      return;
    }
    if (path.length == 4 && path[2] == '~asset') return _asset(req, a, path[3]);
    if (req.method != 'GET' && req.method != 'HEAD') {
      return sendStatus(req, HttpStatus.methodNotAllowed);
    }
    final name = path.sublist(2).join('/');
    final asset = _session.bundle.sdkAsset(name) ?? a.module.resolve(name, host: true);
    final type = WebBundle.contentType(name);
    if (asset == null || type == null) return await sendStatus(req, HttpStatus.notFound);
    await sendBytes(req, await _session.bundle.bytes(asset), type, csp: _csp);
  }

  Future<void> _asset(HttpRequest req, Activity a, String id) async {
    try {
      final store = _session.storageFor(a);
      switch (req.method) {
        case 'GET' || 'HEAD':
          final asset = await store.getAsset(id);
          if (asset == null) return await sendStatus(req, HttpStatus.notFound);
          return await sendBytes(req, asset.bytes, asset.contentType, csp: _csp);
        case 'PUT':
          if (req.headers.value('origin') != origin) return await sendStatus(req, HttpStatus.forbidden);
          final max = _session.storage.quota.maxAssetBytes;
          final body = BytesBuilder(copy: false);
          await for (final chunk in req) {
            body.add(chunk);
            if (body.length > max) {
              return await sendStatus(req, HttpStatus.requestEntityTooLarge, 'The asset is too large.');
            }
          }
          await store.putAsset(id, req.headers.contentType?.mimeType ?? '', body.takeBytes());
          return await sendStatus(req, HttpStatus.noContent);
        default:
          return await sendStatus(req, HttpStatus.methodNotAllowed);
      }
    } on StorageException catch (e) {
      return await sendStatus(req, HttpStatus.unprocessableEntity, e.message);
    }
  }
}
