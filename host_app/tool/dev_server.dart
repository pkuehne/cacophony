// Runs the real platform core on a desktop, without Flutter, for developing
// modules and for browser tests. Never part of the shipped app.
//
//   dart run tool/bundle.dart && dart run tool/dev_server.dart
//
// Then open the printed console URL. Options:
//   --port=8790      console port
//   --data=DIR       storage directory (default: a temporary one)
//   --lan            also listen on this computer's LAN address, for real phones
import 'dart:convert';
import 'dart:io';

import 'package:cacophony/core/bundle.dart';
import 'package:cacophony/core/log.dart';
import 'package:cacophony/core/network.dart';
import 'package:cacophony/core/session.dart';
import 'package:cacophony/core/storage.dart';
import 'package:path/path.dart' as p;

String? _option(List<String> args, String name) => args
    .where((a) => a.startsWith('--$name='))
    .map((a) => a.substring(name.length + 3))
    .firstOrNull;

Future<void> main(List<String> args) async {
  final app = p.dirname(p.dirname(p.fromUri(Platform.script)));
  final port = int.parse(_option(args, 'port') ?? '8790');
  final data = _option(args, 'data');
  final dir = data == null
      ? Directory.systemTemp.createTempSync('cacophony_dev_')
      : Directory(data);
  final console = 'http://127.0.0.1:$port';
  final log = PartyLog(echo: (e) => stdout.writeln(e));
  final storage = PlatformStorage(dir);
  final bundle = await WebBundle.load(
    (name) => File(p.join(app, 'assets', 'bundle', name)).readAsBytes(),
  );

  Future<SessionController> newSession() async {
    final s = SessionController(
      bundle: bundle,
      storage: storage,
      log: log,
      devFrameAncestors: [console],
      findAddresses: args.contains('--lan')
          ? findLanAddresses
          : () async => const [LanAddress('dev', '127.0.0.1', 0)],
    );
    await s.start(title: 'Dev room', requireApproval: false);
    return s;
  }

  var session = await newSession();

  Map<String, Object?> state() {
    final a = session.activity;
    return {
      'joinUrl': session.joinUrl,
      'hostUrl': session.hostViewUrl?.toString(),
      'phase': session.phase.name,
      'locked': session.locked,
      'requireApproval': session.requireApproval,
      'startBlocker': session.startBlocker,
      'activity': a == null
          ? null
          : {
              'id': a.module.manifest.id,
              'phase': a.phase.name,
              'failure': a.failure,
              'completed': a.completed,
            },
      'participants': [for (final x in session.participants) x.toRoster()],
      'pending': [
        for (final x in session.pending) {'id': x.id, 'name': x.name},
      ],
      'modules': [for (final m in bundle.modules) m.manifest.toPublicJson()],
    };
  }

  Future<void> command(String name, Map<String, Object?> b) async {
    final id = '${b['id']}';
    switch (name) {
      case 'launch':
        session.launch(id);
      case 'start':
        session.startActivity();
      case 'end':
        session.endActivity();
      case 'restart':
        session.restartActivity();
      case 'pause':
        session.setPaused(b['value'] == true);
      case 'approve':
        session.approve(id);
      case 'reject':
        session.reject(id);
      case 'remove':
        session.remove(id);
      case 'rename':
        session.rename(id, '${b['name']}');
      case 'lock':
        session.setLocked(b['value'] == true);
      case 'approval':
        session.setRequireApproval(b['value'] == true);
      case 'rotate':
        session.rotateInvite();
      case 'dropConnections':
        for (final x in session.participants) {
          x.socket?.kill();
        }
      case 'newRoom':
        await session.end();
        session = await newSession();
      default:
        throw SessionException('Unknown command $name');
    }
  }

  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  stdout.writeln('Module console: $console');
  await for (final req in server) {
    final res = req.response;
    final path = req.uri.path;
    try {
      if (req.headers.value('host') != '127.0.0.1:$port') {
        res.statusCode = HttpStatus.misdirectedRequest;
      } else if (path == '/') {
        res.headers.contentType = ContentType.html;
        res.write(await File(p.join(app, 'tool', 'dev_console.html')).readAsString());
      } else if (path == '/state') {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(state()));
      } else if (req.method == 'POST' && req.headers.contentType?.mimeType == 'application/json') {
        // Requiring JSON forces a preflight, which blocks other web pages.
        final body = jsonDecode(await utf8.decodeStream(req)) as Map<String, Object?>;
        await command(path.substring(1), body);
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(state()));
      } else {
        res.statusCode = HttpStatus.notFound;
      }
    } on SessionException catch (e) {
      res.statusCode = HttpStatus.conflict;
      res.write(jsonEncode({'error': e.message}));
    }
    await res.close();
  }
}
