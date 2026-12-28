import 'dart:io';
import 'dart:typed_data';

/// Headers applied to every response from either listener.
void secureHeaders(HttpResponse res, {String? csp}) {
  res.headers
    ..set('X-Content-Type-Options', 'nosniff')
    ..set('Referrer-Policy', 'no-referrer')
    ..set('Cache-Control', 'no-store');
  if (csp != null) res.headers.set('Content-Security-Policy', csp);
}

Future<void> sendStatus(HttpRequest req, int status, [String text = '']) async {
  req.response.statusCode = status;
  secureHeaders(req.response);
  req.response.headers.contentType = ContentType.text;
  req.response.write(text);
  await req.response.close();
}

Future<void> sendBytes(HttpRequest req, Uint8List bytes, String type, {String? csp}) async {
  final res = req.response;
  secureHeaders(res, csp: csp);
  res.headers.set(HttpHeaders.contentTypeHeader, type);
  res.headers.contentLength = bytes.length;
  if (req.method != 'HEAD') res.add(bytes);
  await res.close();
}

/// Decoded path segments, or null when the request path is malformed.
///
/// Lookups are map-based, so traversal cannot reach the file system; rejecting
/// dot segments here is a second layer.
List<String>? safeSegments(HttpRequest req) {
  try {
    final s = req.uri.pathSegments;
    return s.any((x) => x == '..' || x == '.' || x.contains('/') || x.contains(r'\')) ? null : s;
  } catch (_) {
    return null;
  }
}

Future<bool> canConnect(InternetAddress address, int port) async {
  try {
    final s = await Socket.connect(address, port, timeout: const Duration(seconds: 1));
    s.destroy();
    return true;
  } catch (_) {
    return false;
  }
}
