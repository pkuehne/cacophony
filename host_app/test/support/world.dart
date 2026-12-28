import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cacophony/core/bundle.dart';
import 'package:cacophony/core/log.dart';
import 'package:cacophony/core/network.dart';
import 'package:cacophony/core/protocol.dart';
import 'package:cacophony/core/session.dart';
import 'package:cacophony/core/storage.dart';
import 'package:flutter_test/flutter_test.dart';

const quizId = 'test.modules.quiz';
const relayId = 'test.modules.relay';

/// Synthetic modules, so the platform is tested independently of real ones.
///
/// Quiz: 1–3 players, late join, storage. Relay: 2+ players, no late join, no
/// storage.
Future<WebBundle> testBundle({List<Object> extra = const []}) {
  Map<String, Object?> manifest(String id, String name, Map<String, Object?> more) => {
    'id': id,
    'name': name,
    'version': '1.0.0',
    'sdkVersion': 1,
    'description': 'A module for tests.',
    'hostEntry': 'host.html',
    'participantEntry': 'participant.html',
    ...more,
  };
  final registry = {
    'shell': {'index.html': 'shell.html'},
    'sdk': {'party-sdk.js': 'sdk.js'},
    'modules': [
      {
        'source': 'quiz',
        'manifest': manifest(quizId, 'Quiz', {
          'participantAssets': ['play/'],
          'maxParticipants': 3,
          'supportsLateJoin': true,
          'storage': {'schemaVersion': 2, 'persistent': true},
        }),
        'files': {
          'host.html': 'quiz_host.html',
          'answers.json': 'quiz_answers.json',
          'participant.html': 'quiz_participant.html',
          'play/game.js': 'quiz_game.js',
        },
      },
      {
        'source': 'relay',
        'manifest': manifest(relayId, 'Relay', {'minParticipants': 2}),
        'files': {'host.html': 'relay_host.html', 'participant.html': 'relay_participant.html'},
      },
      ...extra,
    ],
  };
  return WebBundle.load(
    (name) async => Uint8List.fromList(
      utf8.encode(name == 'registry.json' ? jsonEncode(registry) : 'content of $name'),
    ),
  );
}

Future<void> until(String what, bool Function() ok, {int ms = 5000}) async {
  final sw = Stopwatch()..start();
  while (!ok()) {
    if (sw.elapsedMilliseconds > ms) fail('Timed out waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

/// A protocol-level peer: what a hostile or ordinary browser could send.
class Peer {
  Peer._(this.ws) {
    ws.listen(
      (d) {
        inbox.add(jsonDecode(d as String) as Map<String, Object?>);
      },
      onDone: () => closed = true,
      onError: (_) => closed = true,
    );
  }

  static Future<Peer> connect(String origin, {String? claimedOrigin, String path = '/ws'}) async =>
      Peer._(
        await WebSocket.connect(
          '${origin.replaceFirst('http', 'ws')}$path',
          headers: {'Origin': claimedOrigin ?? origin},
        ),
      );

  final WebSocket ws;
  final inbox = <Map<String, Object?>>[];
  bool closed = false;
  String? credential;
  String? id;
  String? sessionId;
  String? instanceId;
  int _n = 0;

  // In widget tests the caller is on a fake clock, where a write could stall.
  void raw(Object data) => Zone.root.run(() => ws.add(data));

  void send(String type, [Map<String, Object?> payload = const {}, Map<String, Object?> top = const {}]) =>
      raw(jsonEncode({
        'protocolVersion': 1,
        'sessionId': sessionId,
        'activityInstanceId': instanceId,
        'type': type,
        'messageId': 'm${_n++}',
        'payload': payload,
        ...top,
      }));

  Iterable<Map<String, Object?>> of(String type) => inbox.where((m) => m['type'] == type);

  static Map<String, Object?> payload(Map<String, Object?> m) => m['payload'] as Map<String, Object?>;

  Future<Map<String, Object?>> expectMessage(
    String type, [
    bool Function(Map<String, Object?> payload)? where,
  ]) async {
    Iterable<Map<String, Object?>> hits() => of(type).map(payload).where(where ?? (_) => true);
    await until('$type in ${inbox.map((m) => m['type']).toList()}', () => hits().isNotEmpty);
    return hits().last;
  }

  /// Returns once everything the server sent before now has arrived.
  Future<void> settle() async {
    if (closed) return;
    final n = of('server.pong').length;
    send('client.ping');
    await until('pong', () => closed || of('server.pong').length > n);
  }

  Future<void> adopt() async {
    final p = await expectMessage('session.admitted');
    credential = p['credential'] as String? ?? credential;
    id = p['participantId'] as String;
    sessionId = of('session.admitted').last['sessionId'] as String;
  }

  Future<void> enterActivity() async {
    await until('activity.start', () => of('activity.start').isNotEmpty);
    instanceId = of('activity.start').last['activityInstanceId'] as String;
  }

  /// Which screen the shell would show.
  String get place {
    for (final m in inbox.reversed) {
      switch (m['type']) {
        case 'session.lobby' || 'activity.end' || 'session.admitted':
          return 'lobby';
        case 'activity.start':
          return 'activity';
        case 'session.pending':
          return 'waiting';
        case 'session.denied':
          return payload(m)['code'] as String;
      }
    }
    return 'nowhere';
  }
}

/// Stands in for a module's JavaScript inside the host WebView.
class FakeModule {
  FakeModule(this.peer, this.pageId);
  final Peer peer;
  final String pageId;
  bool autoAnswer = true;
  int _answered = 0;
  Timer? _timer;

  static Future<FakeModule> load(SessionController s, {String pageId = 'page-1', bool ready = true}) async {
    final token = s.activity!.hostToken;
    final peer = await Peer.connect(s.hostOrigin!, path: '/h/$token/ws');
    final m = FakeModule(peer, pageId);
    peer.send('host.hello', {'pageId': pageId});
    await until('host init or refusal', () => peer.of('host.init').isNotEmpty || peer.of('host.refused').isNotEmpty);
    if (ready) peer.send('host.ready', {'ready': true});
    m._timer = Timer.periodic(const Duration(milliseconds: 2), (_) => m._answer());
    return m;
  }

  Iterable<Map<String, Object?>> get actions => peer.of('host.action').map(Peer.payload);
  Iterable<Map<String, Object?>> get rosterEvents => peer.of('host.participant').map(Peer.payload);

  void _answer() {
    if (!autoAnswer || peer.closed) return;
    final all = actions.toList();
    while (_answered < all.length) {
      final a = all[_answered++];
      peer.send('host.ack', {
        'actionId': a['actionId'],
        'ok': a['type'] != 'illegal',
        if (a['type'] == 'illegal') 'error': 'Not allowed',
        'result': {'echo': a['payload']},
      });
    }
  }

  Future<Map<String, Object?>> storage(String op, [Map<String, Object?> args = const {}]) async {
    final callId = 'c${DateTime.now().microsecondsSinceEpoch}';
    peer.send('host.storage', {'callId': callId, 'op': op, ...args});
    return peer.expectMessage('host.storageResult', (p) => p['callId'] == callId);
  }

  void stop() => _timer?.cancel();
}

class World {
  World._(this.dir, this.bundle);
  final Directory dir;
  final WebBundle bundle;
  final log = PartyLog(capacity: 5000);
  late PlatformStorage storage = PlatformStorage(dir);
  late SessionController room;
  Limits limits = const Limits();
  List<LanAddress> network = const [LanAddress('wlan0', '127.0.0.1', 0)];
  final people = <String, Peer>{};
  FakeModule? module;
  String? rememberedUrl;
  String? error;
  ({int status, String body})? response;
  Map<String, Object?>? stored;
  final notes = <String, Object?>{};

  static Future<World> create() async =>
      World._(Directory.systemTemp.createTempSync('cacophony_bdd_'), await testBundle());

  Future<void> openRoom({bool approval = false}) async {
    room = SessionController(
      bundle: bundle,
      storage: storage,
      log: log,
      limits: limits,
      findAddresses: () async => network,
      preferredPort: 0,
      networkPoll: const Duration(hours: 1), // Scenarios trigger checks themselves.
    );
    await room.start(title: 'Test room', requireApproval: approval);
  }

  String get invite => Uri.parse(room.joinUrl!).fragment.substring(2);

  Peer person(String name) => people[name] ?? fail('$name is not part of this scenario');

  Future<Peer> ask(String name, {String? invite, String? joinKey}) async {
    final p = await Peer.connect(room.lanOrigin!);
    p.send('client.join', {'invite': invite ?? this.invite, 'name': name, 'joinKey': ?joinKey});
    people[name] = p;
    return p;
  }

  Future<Peer> joinAs(String name) async {
    final p = await ask(name);
    await p.adopt();
    return p;
  }

  Future<Peer> resume(String name, {String? credential}) async {
    final old = person(name);
    final p = await Peer.connect(room.lanOrigin!);
    p.credential = credential ?? old.credential;
    p.send('client.resume', {'credential': p.credential});
    people[name] = p;
    return p;
  }

  Participant member(String name) => room.participants.firstWhere(
    (p) => p.name == name,
    orElse: () => fail('$name is not in the room'),
  );

  Future<void> loadModule({bool ready = true, String pageId = 'page-1'}) async {
    module?.stop();
    module = await FakeModule.load(room, ready: ready, pageId: pageId);
    if (ready) await until('module ready', () => room.activity?.ready ?? false);
  }

  Future<void> run(String id) async {
    room.launch(id);
    await loadModule();
    room.startActivity();
    for (final p in people.values) {
      if (p.closed || !room.activity!.eligible.contains(p.id)) continue;
      final instance = room.activity!.instanceId;
      await until('activity on every screen', () => p.of('activity.start').any((m) => m['activityInstanceId'] == instance));
      await p.enterActivity();
    }
  }

  Future<void> attempt(FutureOr<void> Function() body) async {
    error = null;
    try {
      await body();
    } on SessionException catch (e) {
      error = e.message;
    }
  }

  /// Raw HTTP/1.1, because HttpClient would normalise dot segments away.
  Future<void> request(String url, {String method = 'GET', Map<String, String> headers = const {}}) async {
    final uri = Uri.parse(url.substring(0, url.indexOf('/', 8)));
    final path = url.substring(url.indexOf('/', 8));
    final socket = await Socket.connect(uri.host, uri.port);
    final h = {'Host': uri.authority, 'Connection': 'close', ...headers};
    socket.write('$method $path HTTP/1.1\r\n${h.entries.map((e) => '${e.key}: ${e.value}\r\n').join()}\r\n');
    final text = await utf8.decodeStream(socket);
    socket.destroy();
    response = (status: int.parse(text.substring(9, 12)), body: text);
  }

  Future<void> dispose() async {
    module?.stop();
    if (room.phase != RoomPhase.ended) await room.end();
    for (final p in people.values) {
      unawaited(p.ws.close());
    }
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }
}
