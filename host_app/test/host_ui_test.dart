// Behaviour of the native host screens, with a real room and real guests. Only
// the WebView and the network scan are replaced.
import 'dart:async';
import 'dart:io';

import 'package:cacophony/core/activity.dart';
import 'package:cacophony/core/log.dart';
import 'package:cacophony/core/network.dart';
import 'package:cacophony/core/session.dart';
import 'package:cacophony/core/storage.dart';
import 'package:cacophony/ui/home_screen.dart';
import 'package:cacophony/ui/people.dart';
import 'package:cacophony/ui/services.dart';
import 'package:cacophony/ui/system.dart';
import 'package:cacophony/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'support/world.dart';

class _FakeHostView extends StatefulWidget {
  const _FakeHostView(this.url, this.lifecycle);
  final Uri url;
  final List<String> lifecycle;
  @override
  State<_FakeHostView> createState() => _FakeHostViewState();
}

class _FakeHostViewState extends State<_FakeHostView> {
  @override
  void initState() {
    super.initState();
    widget.lifecycle.add('created');
  }

  @override
  void dispose() {
    widget.lifecycle.add('disposed');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Text('module view');
}

/// Widget tests run on a fake clock. The room's sockets need the real one.
class _RealTimeSession extends SessionController {
  _RealTimeSession({
    required super.bundle,
    required super.storage,
    required super.log,
    required super.findAddresses,
  }) : super(preferredPort: 0, networkPoll: const Duration(milliseconds: 50));

  @override
  Future<void> start({String title = '', bool requireApproval = false}) =>
      Zone.root.run(() => super.start(title: title, requireApproval: requireApproval));

  @override
  Future<void> end() => Zone.root.run(super.end);

  @override
  void approve(String id) => Zone.root.run(() => super.approve(id));

  @override
  void reject(String id) => Zone.root.run(() => super.reject(id));

  @override
  void remove(String id) => Zone.root.run(() => super.remove(id));

  @override
  void rename(String id, String name) => Zone.root.run(() => super.rename(id, name));

  @override
  void launch(String id) => Zone.root.run(() => super.launch(id));

  @override
  void startActivity() => Zone.root.run(() => super.startActivity());

  @override
  void restartActivity() => Zone.root.run(() => super.restartActivity());

  @override
  void endActivity() => Zone.root.run(() => super.endActivity());

  @override
  void setPaused(bool paused) => Zone.root.run(() => super.setPaused(paused));
}

class _FakePhone extends PhoneSystem {
  var access = LanAccess.allowed;
  var answer = LanAccess.allowed;
  final calls = <String>[];

  @override
  Future<LanAccess> lanAccess() async => access;

  @override
  Future<LanAccess> requestLanAccess() async {
    calls.add('asked');
    return access = answer;
  }

  @override
  Future<void> openSettings() async => calls.add('settings');
}

class HostApp {
  HostApp(this.tester);
  final WidgetTester tester;
  final dir = Directory.systemTemp.createTempSync('cacophony_ui_');
  final hostViews = <String>[];
  var network = const [LanAddress('wlan0', '127.0.0.1', 0)];
  final phone = _FakePhone();
  late AppServices services;
  late SessionController room;
  final guests = <Peer>[];
  FakeModule? module;

  Future<void> open({Size size = const Size(390, 844), double textScale = 1}) async {
    HttpOverrides.global = null; // The guests in these tests use real sockets.
    tester.view
      ..physicalSize = size * 2
      ..devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    final bundle = (await tester.runAsync(testBundle))!;
    services = AppServices(
      bundle: bundle,
      storage: PlatformStorage(dir),
      log: PartyLog(),
      buildHostView: (_, url) => _FakeHostView(url, hostViews),
      system: phone,
      sessionFactory: (s) => room = _RealTimeSession(
        bundle: s.bundle,
        storage: s.storage,
        log: s.log,
        findAddresses: () async => network,
      ),
    );
    await tester.pumpWidget(MaterialApp(theme: partyTheme(), home: HomeScreen(services: services)));
  }

  /// Lets real I/O and Flutter's fake clock make progress together.
  Future<void> waitFor(String what, bool Function() ok) async {
    for (var i = 0; i < 400; i++) {
      if (ok()) {
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));
        return;
      }
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    fail('Timed out waiting for $what');
  }

  Future<void> see(Finder f) => waitFor('$f', () => f.evaluate().isNotEmpty);

  Future<void> tap(Finder f) async {
    await see(f);
    await tester.ensureVisible(f.first);
    await tester.pump();
    await tester.tap(f.first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> createRoom({bool approval = false}) async {
    await tap(find.text('Create a room'));
    if (approval) await tap(find.text('Approve each person'));
    await tap(find.text('Open the room'));
    await see(find.byType(QrImageView));
  }

  Future<Peer> guest(String name) async {
    final p = (await tester.runAsync(() => Peer.connect(room.lanOrigin!)))!;
    guests.add(p);
    p.send('client.join', {'invite': Uri.parse(room.joinUrl!).fragment.substring(2), 'name': name});
    await waitFor('$name to be answered', () => p.inbox.isNotEmpty);
    return p;
  }

  Future<void> launch(String name) async {
    await tap(find.text(name));
    await see(find.text('module view'));
    module = await tester.runAsync(() => FakeModule.load(room));
    await waitFor('the module', () => room.activity?.ready ?? false);
  }

  Future<void> _drain(int rounds) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> close() async {
    module?.stop();
    await tester.pumpWidget(const SizedBox());
    await _drain(40);
    tester.view.reset();
    tester.platformDispatcher.clearAllTestValues();
    dir.deleteSync(recursive: true);
  }
}

void scenario(String name, Future<void> Function(HostApp app) body) {
  testWidgets('Scenario: $name', (tester) async {
    final app = HostApp(tester);
    await body(app);
    await app.close();
  });
}

void main() {
  scenario('creating a room shows a code to scan and the activities', (app) async {
    await app.open();
    await app.createRoom();
    expect(find.text('Scan to join'), findsOneWidget);
    final ann = await app.guest('Ann');
    await app.waitFor('Ann to walk straight in', () => ann.place == 'lobby');
    await app.see(find.text('Activities'));
  });

  scenario('letting someone in from the lobby', (app) async {
    await app.open();
    await app.createRoom(approval: true);
    final ann = await app.guest('Ann');
    await app.see(find.text('Waiting to join'));
    await app.tap(find.text('Let in'));
    await app.waitFor('admission', () => ann.place == 'lobby');
    expect(find.text('Waiting to join'), findsNothing);
  });

  scenario('refusing someone', (app) async {
    await app.open();
    await app.createRoom(approval: true);
    final ann = await app.guest('Ann');
    await app.tap(find.text('Refuse'));
    await app.waitFor('refusal', () => ann.place == 'rejected');
    expect(app.room.participants, isEmpty);
  });

  scenario('managing people during an activity never reloads it', (app) async {
    await app.open();
    await app.createRoom();
    final ann = await app.guest('Ann');
    await app.launch('Quiz');
    await app.tap(find.text('Start'));
    expect(app.room.activity!.phase, ActivityPhase.running);

    await app.tap(find.byIcon(Icons.group));
    await app.tap(find.byTooltip('Options for Ann'));
    await app.tap(find.text('Rename'));
    await app.tester.enterText(find.byType(TextField), 'Annie');
    await app.tap(find.widgetWithText(FilledButton, 'Rename'));
    await app.waitFor('new name', () => ann.of('session.renamed').isNotEmpty);

    await app.tap(find.byTooltip('Options for Annie'));
    await app.tap(find.text('Remove'));
    await app.tap(find.widgetWithText(FilledButton, 'Remove'));
    await app.waitFor('removal', () => ann.place == 'removed');

    expect(app.hostViews, ['created']);
    expect(app.room.activity!.phase, ActivityPhase.running);
  });

  scenario('someone asking to join during an activity is announced', (app) async {
    await app.open();
    await app.createRoom(approval: true);
    await app.launch('Quiz');
    await app.guest('Ben');
    await app.see(find.text('Ben wants to join.'));
    await app.tap(find.text('Review'));
    await app.tap(find.text('Let in'));
    expect(app.room.participants.single.name, 'Ben');
  });

  scenario('Start stays disabled, with the reason, until enough people joined', (app) async {
    await app.open();
    await app.createRoom();
    await app.launch('Relay');
    await app.see(find.text('Waiting for 2 more people to join.'));
    expect(app.tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Start')).enabled, isFalse);
    await app.guest('Ann');
    await app.guest('Ben');
    await app.tap(find.text('Start'));
    expect(app.room.activity!.phase, ActivityPhase.running);
  });

  scenario('a crashed activity offers a fresh start', (app) async {
    await app.open();
    await app.createRoom();
    await app.guest('Ann');
    await app.launch('Quiz');
    await app.tap(find.text('Start'));
    app.room.reportHostViewFailure('The activity crashed.');
    await app.see(find.text('The activity crashed.'));
    await app.tap(find.text('Start again'));
    await app.waitFor('a new view', () => app.hostViews.where((e) => e == 'created').length == 2);
    expect(app.hostViews, contains('disposed'));
  });

  scenario('ending a running activity asks first, then returns to the lobby', (app) async {
    await app.open();
    await app.createRoom();
    final ann = await app.guest('Ann');
    await app.launch('Quiz');
    await app.tap(find.text('Start'));
    await app.tap(find.widgetWithText(OutlinedButton, 'End'));
    await app.tap(find.text('Cancel'));
    expect(app.room.activity, isNotNull);
    await app.tap(find.widgetWithText(OutlinedButton, 'End'));
    await app.tap(find.text('End activity'));
    await app.waitFor('lobby', () => ann.place == 'lobby');
    await app.see(find.byType(QrImageView));
  });

  scenario('ending the room disconnects people and returns home', (app) async {
    await app.open();
    await app.createRoom();
    final ann = await app.guest('Ann');
    await app.tap(find.byTooltip('Room menu'));
    await app.tap(find.text('End room'));
    await app.tap(find.widgetWithText(FilledButton, 'End room'));
    await app.waitFor('goodbye', () => ann.place == 'ended');
    await app.see(find.text('Create a room'));
    expect(app.room.phase, RoomPhase.ended);
  });

  scenario('without a network the host is told what to do', (app) async {
    app.network = const [];
    await app.open();
    await app.tap(find.text('Create a room'));
    await app.tap(find.text('Open the room'));
    await app.see(find.textContaining('Connect this device to Wi-Fi'));
    app.network = const [LanAddress('wlan0', '127.0.0.1', 0)];
    await app.see(find.byType(QrImageView));
  });

  scenario('opening a room asks to let guests connect', (app) async {
    app.phone.access = LanAccess.refused;
    await app.open();
    await app.createRoom();
    expect(app.phone.calls, ['asked']);
    expect(find.text('Scan to join'), findsOneWidget);
  });

  scenario('a phone that already allows guests is not asked again', (app) async {
    await app.open();
    await app.createRoom();
    expect(app.phone.calls, isEmpty);
  });

  scenario('refusing hides the useless code, and the host can think again', (app) async {
    app.phone.access = app.phone.answer = LanAccess.refused;
    await app.open();
    await app.tap(find.text('Create a room'));
    await app.tap(find.text('Open the room'));
    await app.see(find.text('People can’t join yet'));
    expect(find.byType(QrImageView), findsNothing);
    app.phone.answer = LanAccess.allowed;
    await app.tap(find.text('Allow'));
    await app.see(find.byType(QrImageView));
    expect(app.phone.calls, ['asked', 'asked']);
  });

  scenario('after a final refusal, settings are the way back', (app) async {
    app.phone
      ..access = LanAccess.refused
      ..answer = LanAccess.blocked;
    await app.open();
    await app.tap(find.text('Create a room'));
    await app.tap(find.text('Open the room'));
    await app.tap(find.text('Open settings'));
    expect(app.phone.calls, ['asked', 'settings']);
    app.phone.access = LanAccess.allowed;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      app.tester.binding.handleAppLifecycleStateChanged(state);
    }
    await app.see(find.byType(QrImageView));
  });

  scenario('losing access during an activity is announced', (app) async {
    await app.open();
    await app.createRoom();
    await app.launch('Quiz');
    app.phone.access = LanAccess.refused;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      app.tester.binding.handleAppLifecycleStateChanged(state);
    }
    await app.see(find.text('This phone is stopping people from connecting.'));
    await app.tap(find.text('Allow'));
    await app.waitFor('the notice to go', () => find.text('Allow').evaluate().isEmpty);
  });

  scenario('disabled activities disappear from the list', (app) async {
    await app.open();
    await app.createRoom();
    await app.tap(find.text('Choose'));
    await app.tap(find.widgetWithText(SwitchListTile, 'Relay'));
    await app.tester.tapAt(const Offset(10, 10));
    await app.waitFor('the sheet to close', () => find.byType(SwitchListTile).evaluate().isEmpty);
    expect(app.room.isModuleEnabled(relayId), isFalse);
    expect(find.text('Relay', skipOffstage: false), findsNothing);
  });

  scenario('clearing one activity’s data asks first and leaves others alone', (app) async {
    await app.open();
    await app.tester.runAsync(() async {
      await app.services.storage.forModule(quizId).put('a', 1);
      await app.services.storage.forModule('org.other').put('a', 1);
    });
    await app.tap(find.text('Saved data'));
    await app.see(find.text('Quiz'));
    final row = find.ancestor(of: find.text('Quiz'), matching: find.byType(ListTile));
    await app.tap(find.descendant(of: row, matching: find.text('Delete')));
    await app.tap(find.widgetWithText(FilledButton, 'Delete'));
    await app.waitFor('Quiz data to go', () => find.text('Quiz').evaluate().isEmpty);
    expect(find.text('org.other'), findsOneWidget);
  });

  // NFR-07: overflow raises an exception, which fails these.
  for (final (label, size, scale) in [
    ('a small phone', const Size(320, 568), 1.0),
    ('a small phone with large text', const Size(320, 568), 2.0),
    ('a tablet', const Size(1024, 768), 1.0),
  ]) {
    scenario('the room fits $label', (app) async {
      await app.open(size: size, textScale: scale);
      await app.createRoom(approval: true);
      await app.guest('Bartholomew Montgomery');
      await app.see(find.text('Waiting to join'));
      await app.tap(find.byIcon(Icons.group));
      await app.see(find.byType(PeopleSheet));
    });
  }

  testWidgets('home screen meets contrast, label and tap-target guidelines', (tester) async {
    final app = HostApp(tester);
    final semantics = tester.ensureSemantics();
    await app.open();
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    semantics.dispose();
    await app.close();
  });
}
