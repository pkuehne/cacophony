import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cacophony/core/activity.dart';
import 'package:cacophony/core/network.dart';
import 'package:cacophony/core/protocol.dart';
import 'package:cacophony/core/session.dart';
import 'package:cacophony/core/storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/gherkin.dart';
import 'support/world.dart';

String moduleId(String name) => switch (name) {
  'Quiz' => quizId,
  'Relay' => relayId,
  _ => fail('No test module called $name'),
};

Future<bool> answers(String ip, int port) async {
  try {
    (await Socket.connect(ip, port, timeout: const Duration(milliseconds: 500))).destroy();
    return true;
  } on SocketException {
    return false;
  }
}

void main() {
  final lib = StepLibrary<World>();
  final step = lib.step;

  // ───────────────────────────── Room ─────────────────────────────

  step('an open room', (w, _) => w.openRoom());
  step('the room is in the lobby', (w, _) => expect(w.room.phase, RoomPhase.lobby));
  step("the invitation contains the room's address, port and a secret", (w, _) {
    final url = Uri.parse(w.room.joinUrl!);
    expect(url.host, '127.0.0.1');
    expect(url.port, greaterThan(0));
    expect(url.fragment, matches(r'^i=[A-Za-z0-9_-]{22}$'));
  });
  step('the host ends the room', (w, _) async {
    w.notes['lan'] = Uri.parse(w.room.lanOrigin!).port;
    w.notes['loopback'] = Uri.parse(w.room.hostOrigin!).port;
    await w.room.end();
  });
  step('the host ends the room and opens another', (w, _) async {
    w.notes['oldRoom'] = w.room.sessionId;
    w.notes['oldInvite'] = w.invite;
    await w.room.end();
    await w.openRoom();
  });
  step('the new room has a different identity and secret', (w, _) {
    expect(w.room.sessionId, isNot(w.notes['oldRoom']));
    expect(w.invite, isNot(w.notes['oldInvite']));
  });
  step('someone opens the join address', (w, _) => w.request('${w.room.lanOrigin}/'));
  step('the join page is returned', (w, _) {
    expect(w.response!.status, 200);
    expect(w.response!.body, contains('content of shell.html'));
  });
  step('the page may only load content from the host', (w, _) {
    final csp = RegExp('content-security-policy: (.*)', caseSensitive: false).firstMatch(w.response!.body)![1]!;
    expect(csp, contains("default-src 'none'"));
    final sources = RegExp(r'(?:https?|wss?)://[^\s;]+').allMatches(csp).map((m) => m[0]!);
    expect(sources, everyElement(endsWith(Uri.parse(w.room.lanOrigin!).authority)));
  });
  step('neither address accepts connections any more', (w, _) async {
    expect(await answers('127.0.0.1', w.notes['lan'] as int), isFalse);
    expect(await answers('127.0.0.1', w.notes['loopback'] as int), isFalse);
  });
  step('nobody is in the room', (w, _) => expect(w.room.participants, isEmpty));
  step('there is {n} person in the room', (w, a) => until('${a[0]} people', () => w.room.participants.length == int.parse(a[0])));
  step('there are {n} people in the room', (w, a) => until('${a[0]} people', () => w.room.participants.length == int.parse(a[0])));

  // ──────────────────────────── Joining ───────────────────────────

  step('{} has joined', (w, a) => w.joinAs(a[0]));
  step('{n} people have joined', (w, a) async {
    await Future.wait([for (var i = 1; i <= int.parse(a[0]); i++) w.joinAs('Guest $i')]);
  });
  step('{} asks to join', (w, a) async {
    w.notes['before:${a[0]}'] = w.people[a[0]]?.id;
    final p = await w.ask(a[0]);
    await until('an answer', () => p.inbox.isNotEmpty);
    if (p.of('session.admitted').isNotEmpty) await p.adopt();
  });
  step('{} asks to join but never hears back', (w, a) async {
    final p = await w.ask(a[0], joinKey: 'k' * 24);
    await until('admission', () => w.room.participants.isNotEmpty);
    await p.ws.close();
  });
  step('{} repeats the same request', (w, a) async => (await w.ask(a[0], joinKey: 'k' * 24)).adopt());
  step('someone asks to join as {}', (w, a) async {
    final name = a[0].replaceAll(r'\u200b', '\u200b');
    w.people['someone'] = await w.ask(name);
  });
  step('they are asked for a different name because {}', (w, a) => w.person('someone').expectMessage('server.error', (p) => p['code'] == a[0]));
  step('they try again as {}', (w, a) async {
    final p = w.people[a[0]] = w.person('someone');
    p.send('client.join', {'invite': w.invite, 'name': a[0]});
    await p.adopt();
  });
  step('{} is in the lobby', (w, a) => until('${a[0]} in the lobby', () => w.person(a[0]).place == 'lobby'));
  step('{} is in the activity', (w, a) async {
    final p = w.person(a[0]);
    await until('${a[0]} in the activity', () => p.place == 'activity');
    expect(p.of('activity.start').last['activityInstanceId'], w.room.activity!.instanceId);
  });
  step('everyone is in the activity', (w, _) => until('everyone in', () => w.people.values.every((p) => p.place == 'activity')));
  step('{} is in the lobby, waiting for {}', (w, a) => w.person(a[0]).expectMessage('session.lobby', (p) => p['waitingFor'] == a[1]));
  step('{} is waiting for approval', (w, a) async {
    await until('pending', () => w.person(a[0]).place == 'waiting');
    expect(w.room.pending.map((p) => p.name), contains(a[0]));
  });
  step('{} has a credential', (w, a) async {
    await w.person(a[0]).adopt();
    expect(w.person(a[0]).credential, hasLength(greaterThanOrEqualTo(40)));
  });
  step('{} has received no credential', (w, a) async {
    await w.person(a[0]).settle();
    expect(jsonEncode(w.person(a[0]).inbox), isNot(contains('credential')));
  });
  step('{} is told {}', (w, a) async {
    final p = w.person(a[0]);
    await p.expectMessage('session.denied', (m) => m['code'] == a[1]);
    await until('the connection to close', () => p.closed);
  });
  step('nobody is waiting', (w, _) => until('nobody waiting', () => w.room.pending.isEmpty));
  step('{} has a new identity', (w, a) => expect(w.person(a[0]).id, isNot(w.notes['before:${a[0]}'])));

  // ───────────────────────── Administration ───────────────────────

  step('the host requires approval', (w, _) => w.room.setRequireApproval(true));
  step('the host lets {} in', (w, a) => w.room.approve(w.room.pending.singleWhere((p) => p.name == a[0]).id));
  step('the host tries to let {} in', (w, a) => w.attempt(() => w.room.approve(w.room.pending.singleWhere((p) => p.name == a[0]).id)));
  step('the host rejects {}', (w, a) => w.room.reject(w.room.pending.singleWhere((p) => p.name == a[0]).id));
  step('the host locks the room', (w, _) => w.room.setLocked(true));
  step('the room is limited to {n} person', (w, a) => w.room.setMaxParticipants(int.parse(a[0])));
  step('the room is limited to {n} people', (w, a) => w.room.setMaxParticipants(int.parse(a[0])));
  step('the host rotates the invitation', (w, _) {
    w.notes['oldInvite'] = w.invite;
    w.room.rotateInvite();
  });
  step('the old invitation is refused', (w, _) async {
    final p = await w.ask('Stranger', invite: w.notes['oldInvite'] as String);
    await p.expectMessage('session.denied', (m) => m['code'] == 'bad_invite');
    w.people.remove('Stranger');
  });
  step('the host renames {} to {}', (w, a) => w.attempt(() => w.room.rename(w.member(a[0]).id, a[1])));
  step('{} is told the new name {}', (w, a) async {
    await w.person(a[0]).expectMessage('session.renamed', (p) => p['name'] == a[1]);
    w.people[a[1]] = w.person(a[0]);
  });
  step('the host removes {}', (w, a) => w.room.remove(w.member(a[0]).id));
  step('{} leaves', (w, a) => w.person(a[0]).send('client.leave'));
  step('the host is told {}', (w, a) => expect(w.error, a[0]));
  step('the host sees {} as disconnected', (w, a) => until('${a[0]} disconnected', () => !w.member(a[0]).connected));
  step('the host sees {} as connected', (w, a) => expect(w.member(a[0]).connected, isTrue));
  step('{} sends the message {}', (w, a) => w.person(a[0]).send(a[1], {'op': 'get', 'key': 'preset:1', 'callId': 'x'}));
  step('{} gets the error {}', (w, a) => w.person(a[0]).expectMessage('server.error', (p) => p['code'] == a[1]));

  // ────────────────────────── Reconnecting ────────────────────────

  step('{} loses connection', (w, a) async {
    await w.person(a[0]).ws.close();
    await until('the server to notice', () => w.room.participants.every((p) => p.name != a[0] || !p.connected));
  });
  step('{} reconnects', (w, a) async {
    final before = w.person(a[0]);
    w.notes['before:${a[0]}'] = before.id;
    final p = await w.resume(a[0]);
    await p.adopt();
    await until('placement', () => p.of('session.lobby').isNotEmpty || p.of('activity.start').isNotEmpty);
    if (p.place == 'activity') await p.enterActivity();
  });
  step('{} can reconnect', (w, a) async {
    final id = w.person(a[0]).id;
    await (await w.resume(a[0])).adopt();
    expect(w.person(a[0]).id, id);
  });
  step('{} has the same identity as before', (w, a) => expect(w.person(a[0]).id, w.notes['before:${a[0]}']));
  step('{} cannot come back with the old credential', (w, a) async {
    final p = await w.resume(a[0]);
    await p.expectMessage('session.denied', (m) => m['code'] == 'removed' || m['code'] == 'bad_credential');
    expect(p.of('session.admitted'), isEmpty);
  });
  step('{} opens the room in a second tab', (w, a) async {
    w.people['first tab'] = w.person(a[0]);
    await (await w.resume(a[0])).adopt();
  });
  step('the first tab is told {}', (w, a) => w.person('first tab').expectMessage('session.denied', (m) => m['code'] == a[0]));
  step('{} starts with shared state {} and private state {}', (w, a) async {
    final p = await w.person(a[0]).expectMessage('activity.start');
    expect((p['shared'] as Map)['state'], a[1]);
    expect((p['private'] as Map)['state'], a[2]);
  });
  step('{} starts with no state', (w, a) async {
    final p = await w.person(a[0]).expectMessage('activity.start', (_) => true);
    expect(p['shared'], isNull);
    expect(p['private'], isNull);
  });
  step('connections count as lost after 1 second of silence', (w, _) async {
    await w.room.end();
    w.limits = const Limits(idleTimeout: Duration(seconds: 1));
    await w.openRoom();
  });
  step('{} goes silent', (w, _) => Future<void>.delayed(const Duration(milliseconds: 1100)));

  // ─────────────────────────── Activities ─────────────────────────

  step('{} is running', (w, a) async {
    w.notes['previousInstance'] = w.room.activity?.instanceId;
    await w.run(moduleId(a[0]));
  });
  step('the host launches {}', (w, a) => w.room.launch(moduleId(a[0])));
  step('the host tries to launch {}', (w, a) => w.attempt(() => w.room.launch(moduleId(a[0]))));
  step('the host disables {}', (w, a) => w.room.setModuleEnabled(moduleId(a[0]), false));
  step('the module loads', (w, _) => w.loadModule());
  step('the module loads but still needs {}', (w, a) async {
    await w.loadModule(ready: false);
    w.module!.peer.send('host.ready', {'ready': false, 'reason': a[0]});
    await until('reason', () => w.room.activity!.notReadyReason != null);
  });
  step('the module becomes ready', (w, _) async {
    w.module!.peer.send('host.ready', {'ready': true});
    await until('ready', () => w.room.activity!.ready);
  });
  step('the host starts the activity', (w, _) => w.room.startActivity());
  step('the host tries to start', (w, _) => w.attempt(w.room.startActivity));
  step('the host ends the activity', (w, _) => w.room.endActivity());
  step('the host restarts the activity', (w, _) {
    w.notes['previousInstance'] = w.room.activity!.instanceId;
    w.room.restartActivity();
  });
  step('the host pauses the activity', (w, _) => w.room.setPaused(true));
  step('the host resumes the activity', (w, _) => w.room.setPaused(false));
  step('the activity is {}', (w, a) => expect(w.room.activity!.phase, ActivityPhase.values.byName(a[0])));
  step('{} sees the activity {}', (w, a) async {
    await until('phase ${a[1]}', () {
      final phases = w.person(a[0]).of('activity.phase').map((m) => Peer.payload(m)['phase']);
      return phases.isNotEmpty && phases.last == a[1];
    });
  });
  step('everyone kept their identity', (w, _) {
    for (final p in w.people.values) {
      expect(p.of('session.admitted'), hasLength(1));
      expect(w.room.participants.map((x) => x.id), contains(p.id));
    }
  });
  step('this launch has a new identity', (w, _) => expect(w.room.activity!.instanceId, isNot(w.notes['previousInstance'])));
  step("{} remembers the activity's address", (w, a) async {
    final p = await w.person(a[0]).expectMessage('activity.start');
    w.rememberedUrl = '${w.room.lanOrigin}${p['url']}';
    await w.request(w.rememberedUrl!);
    expect(w.response!.status, 200);
  });
  step('the remembered address is not found', (w, _) async {
    await w.request(w.rememberedUrl!);
    expect(w.response!.status, 404);
  });
  step('{} is launched and ended {n} times', (w, a) async {
    for (var i = 0; i < int.parse(a[1]); i++) {
      await w.run(moduleId(a[0]));
      final m = w.module!;
      w.room.endActivity();
      await until('the module connection to close', () => m.peer.closed);
    }
  });
  step("only the room's own listeners remain", (w, _) {
    expect(w.room.activity, isNull);
    expect(w.room.hostViewUrl, isNull);
    expect(w.room.connectedCount, 1);
  });

  // ─────────────────────────── Messaging ──────────────────────────

  step('{} sends the action {} as request {}', (w, a) => w.person(a[0]).send('module.action', {'type': a[1], 'requestId': a[2], 'payload': 1}));
  step('{} sends an action claiming to be {}', (w, a) {
    final other = w.person(a[1]).id;
    w.person(a[0]).send(
      'module.action',
      {'type': 'answer', 'requestId': 'f1', 'participantId': other, 'participant': {'id': other}, 'sender': other},
      {'participantId': other, 'role': 'host', 'sender': other},
    );
  });
  step('the module sees the action as coming from {}', (w, a) async {
    final p = await w.module!.peer.expectMessage('host.action');
    expect((p['participant'] as Map)['id'], w.person(a[0]).id);
  });
  step('{} gets a positive answer to {}', (w, a) => w.person(a[0]).expectMessage('module.ack', (p) => p['requestId'] == a[1] && p['ok'] == true));
  step('{} gets the answer {} to {}', (w, a) => w.person(a[0]).expectMessage('module.ack', (p) => p['requestId'] == a[2] && p['ok'] == false && p['error'] == a[1]));
  step('the module received {n} action', (w, a) => expect(w.module!.actions, hasLength(int.parse(a[0]))));
  step('the module broadcasts {}', (w, a) => w.module!.peer.send('host.broadcast', {'type': 'note', 'payload': a[0]}));
  step('the module broadcasts {n} numbered messages', (w, a) {
    for (var i = 0; i < int.parse(a[0]); i++) {
      w.module!.peer.send('host.broadcast', {'type': 'n', 'payload': i});
    }
  });
  step('{} receives them all in order', (w, a) async {
    final p = w.person(a[0]);
    await until('all messages', () => p.of('module.message').length == 100);
    expect(p.of('module.message').map((m) => Peer.payload(m)['payload']), List.generate(100, (i) => i));
  });
  step('the module sends {} to {}', (w, a) => w.module!.peer.send('host.sendTo', {'participantId': w.person(a[1]).id, 'type': 'note', 'payload': a[0]}));
  step('{} receives {}', (w, a) => w.person(a[0]).expectMessage('module.message', (p) => p['payload'] == a[1]));
  step('{} never sees {}', (w, a) async {
    // The module's next message is a barrier: anything earlier has been routed.
    w.module!.peer.send('host.broadcast', {'type': 'barrier'});
    await w.person(a[0]).expectMessage('module.message', (p) => p['type'] == 'barrier');
    expect(jsonEncode(w.person(a[0]).inbox), isNot(contains(a[1])));
  });
  step('the module shares the state {}', (w, a) async {
    w.module!.peer.send('host.publishShared', {'state': a[0]});
    await until('shared state', () => w.room.activity!.shared?.state == a[0]);
  });
  step('the module gives {} the private state {}', (w, a) async {
    final id = w.member(a[0]).id;
    w.module!.peer.send('host.publishPrivate', {'participantId': id, 'state': a[1]});
    await until('private state', () => w.room.activity!.private[id]?.state == a[1]);
  });
  step('{} sees the private state {}', (w, a) => w.person(a[0]).expectMessage('module.state', (p) => p['scope'] == 'private' && p['state'] == a[1]));
  step('{} sees revisions increase and ends with {}', (w, a) async {
    await w.person(a[0]).expectMessage('module.state', (p) => p['state'] == a[1]);
    final states = w.person(a[0]).of('module.state').map(Peer.payload).toList();
    expect(states.last['state'], a[1]);
    for (var i = 1; i < states.length; i++) {
      expect(states[i]['revision'] as int, greaterThan(states[i - 1]['revision'] as int));
    }
  });
  step('the module hears that {} did {}', (w, a) => w.module!.peer.expectMessage('host.participant', (p) => p['event'] == a[1] && (p['participant'] as Map)['name'] == a[0]));
  step('the module has not heard about {}', (w, a) async {
    w.module!.peer.send('host.storage', {'callId': 'barrier', 'op': 'usage'});
    await w.module!.peer.expectMessage('host.storageResult');
    expect(jsonEncode(w.module!.peer.inbox), isNot(contains(a[0])));
  });

  // ─────────────────────────── Failures ───────────────────────────

  step('the module crashes', (w, _) async {
    w.module!.stop();
    await w.module!.peer.ws.close();
    await until('failure', () => w.room.activity!.failure != null);
  });
  step('the same module page reconnects', (w, _) => w.loadModule());
  step('the module page is reloaded', (w, _) async {
    await w.module!.peer.ws.close();
    await until('failure', () => w.room.activity!.failure != null);
    await w.loadModule(ready: false, pageId: 'page-2');
    expect(w.module!.peer.of('host.refused'), isNotEmpty);
  });
  step('the host is shown the failure {}', (w, a) => until('failure "${a[0]}"', () => w.room.activity!.failure == a[0]));
  step('no failure is shown', (w, _) => expect(w.room.activity!.failure, isNull));
  step('the module stops answering', (w, _) => w.module!.autoAnswer = false);
  step('the module has received it', (w, _) => w.module!.peer.expectMessage('host.action'));
  step('the module freezes for longer than allowed', (w, _) async {
    await w.room.end();
    w.people.clear();
    w.limits = const Limits(hostUnresponsiveAfter: Duration(milliseconds: 500));
    await w.openRoom();
    await w.joinAs('Ann');
    await w.run(quizId); // FakeModule never answers heartbeats.
  });

  // ──────────────────────────── Storage ───────────────────────────

  step('the module saves {} under {}', (w, a) async {
    w.stored = await w.module!.storage('put', {'key': a[1], 'value': a[0]});
    expect(w.stored!['ok'], isTrue);
  });
  step('the module saves something enormous under {}', (w, a) async => w.stored = await w.module!.storage('put', {'key': a[0], 'value': 'x' * 300000}));
  step('the module tries to save', (w, _) async => w.stored = await w.module!.storage('put', {'key': 'k', 'value': 1}));
  step('storage answers {}', (w, a) {
    expect(w.stored!['ok'], isFalse);
    expect(w.stored!['code'], a[0]);
  });
  step('the module can load {} from {}', (w, a) async {
    w.stored = await w.module!.storage('get', {'key': a[1]});
    expect((w.stored!['value'] as Map)['value'], a[0]);
  });
  step('the document carries schema version {n}', (w, a) => expect((w.stored!['value'] as Map)['schemaVersion'], int.parse(a[0])));
  step('listing {} shows {n} document', (w, a) async => expect((await w.module!.storage('list', {'prefix': a[0]}))['value'], hasLength(int.parse(a[1]))));
  step('listing {} shows {n} documents', (w, a) async => expect((await w.module!.storage('list', {'prefix': a[0]}))['value'], hasLength(int.parse(a[1]))));
  step('the module deletes {}', (w, a) => w.module!.storage('delete', {'key': a[0]}));
  step('the app restarts', (w, _) async {
    await w.room.end();
    w.people.clear();
    w.storage = PlatformStorage(w.dir);
    await w.openRoom();
  });
  step('the module stores a picture as {}', (w, a) => w.storage.forModule(quizId).putAsset(a[0], 'image/png', Uint8List.fromList([1, 2, 3])));
  step('the module shares the picture {}', (w, a) async {
    w.module!.peer.send('host.expose', {'assetId': a[0]});
    await until('exposure', () => w.room.activity!.exposedAssets.contains(a[0]));
  });
  Future<void> moduleFile(World w, String who, String file) async {
    final url = (await w.person(who).expectMessage('activity.start'))['url'] as String;
    await w.request('${w.room.lanOrigin}${url.replaceFirst('participant.html', file)}');
  }

  step('{} requests the picture {}', (w, a) => moduleFile(w, a[0], '~asset/${a[1]}'));
  String disk(World w) => w.dir.listSync(recursive: true).whereType<File>().map((f) => utf8.decode(f.readAsBytesSync(), allowMalformed: true)).join('\n');
  step("the phone's storage does not mention {}", (w, a) => expect(disk(w), isNot(contains(a[0]))));
  step("the phone's storage mentions {}", (w, a) => expect(disk(w), contains(a[0])));

  // ─────────────────────────── Security ───────────────────────────

  final hostile = <String, void Function(Peer)>{
    "text that isn't JSON": (p) => p.raw('{nope'),
    'binary data': (p) => p.raw([1, 2, 3]),
    'an oversized message': (p) => p.raw('"${'x' * 100000}"'),
    'the wrong protocol version': (p) => p.send('client.join', {}, {'protocolVersion': 99}),
    'an action before joining': (p) => p.send('module.action', {'type': 'a', 'requestId': 'r'}),
    'a made-up credential': (p) => p.send('client.resume', {'credential': 'x' * 43}),
  };
  hostile.forEach((what, send) {
    step('a stranger connects and sends $what', (w, _) async {
      send(w.people['stranger'] = await Peer.connect(w.room.lanOrigin!));
    });
  });
  step('the stranger is refused', (w, _) async {
    final p = w.person('stranger');
    await until('refusal', () => p.closed || p.of('server.error').isNotEmpty || p.of('session.denied').isNotEmpty);
    expect(p.of('session.admitted'), isEmpty);
    expect(w.room.participants, hasLength(1));
  });
  step('{} can still play', (w, a) async {
    w.person(a[0]).send('module.action', {'type': 'answer', 'requestId': 'after'});
    await w.person(a[0]).expectMessage('module.ack', (p) => p['requestId'] == 'after' && p['ok'] == true);
  });
  step('{} sends {n} messages at once', (w, a) {
    for (var i = 0; i < int.parse(a[1]); i++) {
      w.person(a[0]).send('module.action', {'type': 'spam', 'requestId': 's$i'});
    }
  });
  step('{} is disconnected', (w, a) => until('closure', () => w.person(a[0]).closed));
  step('a page from {} tries to connect', (w, a) async {
    try {
      await Peer.connect(w.room.lanOrigin!, claimedOrigin: a[0]);
      w.notes['refused'] = false;
    } on WebSocketException {
      w.notes['refused'] = true;
    }
  });
  step('the connection is refused', (w, _) => expect(w.notes['refused'], isTrue));
  step('the join page is requested with the host name {}', (w, a) => w.request('${w.room.lanOrigin}/', headers: {'Host': a[0]}));
  step('a guest requests {}', (w, a) => w.request('${w.room.lanOrigin}${a[0]}'));
  step('the response is {n}', (w, a) => expect(w.response!.status, int.parse(a[0])));
  step('the response is refused', (w, _) => expect(w.response!.status, anyOf(400, 404)));
  step('{} requests the module file {}', (w, a) => moduleFile(w, a[0], a[1]));
  step("a guest tries the host module's address on the guest network", (w, _) => w.request('${w.room.lanOrigin}${w.room.hostViewUrl!.path}'));
  step('someone on the phone guesses a key for the host interface', (w, _) => w.request('${w.room.hostOrigin}/h/${'x' * 32}/host.html'));
  step('a stranger tries to resume using the invitation secret', (w, _) async {
    final p = w.people['stranger'] = await Peer.connect(w.room.lanOrigin!);
    p.send('client.resume', {'credential': w.invite});
  });
  step('the stranger is told {}', (w, a) => w.person('stranger').expectMessage('session.denied', (m) => m['code'] == a[0]));
  step('the log mentions neither {} nor any secret', (w, a) {
    final text = w.log.entries.join('\n');
    expect(text, isNotEmpty);
    for (final secret in [a[0], w.invite, w.person(a[0]).credential!, w.room.activity!.hostToken, ...w.room.activity!.assetTokens.keys]) {
      expect(text, isNot(contains(secret)));
    }
  });

  // ──────────────────────────── Network ───────────────────────────

  step('there is no usable network', (w, _) => w.network = const []);
  step('the network disappears', (w, _) async {
    w.network = const [];
    await w.room.checkNetwork();
  });
  step('the network appears at {}', (w, a) async {
    w.network = [LanAddress('wlan0', a[0], 0)];
    await w.room.checkNetwork();
  });
  step('there is no invitation', (w, _) => expect(w.room.joinUrl, isNull));
  step('there is an invitation for {}', (w, a) => expect(Uri.parse(w.room.joinUrl!).host, a[0]));
  step('the host is told how to fix the network', (w, _) => expect(w.room.networkProblem, contains('Wi-Fi')));
  step('the network problem is gone', (w, _) => expect(w.room.networkProblem, isNull));
  step('the host is warned that people may need to scan again', (w, _) => expect(w.room.endpointChanged, isTrue));
  step('the room does not answer on {}', (w, a) async => expect(await answers(a[0], Uri.parse(w.room.lanOrigin!).port), isFalse));
  step("the phone silently closed the app's listeners", (w, _) => w.room.debugCloseListeners());
  step('the host returns to the app', (w, _) => w.room.recoverAfterInterruption());

  // ───────────────────────────── Scale ────────────────────────────

  step('everyone sends {n} actions', (w, a) async {
    final n = int.parse(a[0]);
    final times = <int>[];
    await Future.wait([
      for (final p in w.people.values)
        () async {
          for (var i = 0; i < n; i++) {
            final sw = Stopwatch()..start();
            p.send('module.action', {'type': 'answer', 'requestId': 'q$i', 'payload': i});
            await p.expectMessage('module.ack', (m) => m['requestId'] == 'q$i');
            times.add(sw.elapsedMilliseconds);
          }
        }(),
    ]);
    w.notes['times'] = times..sort();
    w.notes['sent'] = n * w.people.length;
  });
  step('every action was received exactly once', (w, _) {
    final ids = w.module!.actions.map((a) => a['actionId']).toSet();
    expect(w.module!.actions, hasLength(w.notes['sent'] as int));
    expect(ids, hasLength(w.notes['sent'] as int));
  });
  step('{n}% of answers arrived within {n} milliseconds', (w, a) {
    final times = w.notes['times'] as List<int>;
    final p = times[(times.length * int.parse(a[0]) / 100).ceil() - 1];
    printOnFailure('p${a[0]} was $p ms');
    expect(p, lessThan(int.parse(a[1])));
  });
  step('everyone loses connection and returns', (w, _) async {
    await Future.wait([
      for (final name in w.people.keys.toList())
        () async {
          await w.person(name).ws.close();
          await (await w.resume(name)).adopt();
        }(),
    ]);
  });

  runFeatures<World>(
    'test/features',
    lib,
    setUpWorld: World.create,
    tearDownWorld: (w) => w.dispose(),
  );

  tearDownAll(() => expect(lib.unused, isEmpty, reason: 'step definitions no scenario uses'));
}
