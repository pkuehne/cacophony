// Runs on a real device or emulator: the parts that need an operating system.
// Real WebView, real loopback cleartext policy, real LAN interface detection,
// real app storage.
import 'dart:async';

import 'package:cacophony/core/activity.dart';
import 'package:cacophony/core/session.dart';
import 'package:cacophony/main.dart' as app;
import 'package:cacophony/ui/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../test/support/world.dart';

const _race = 'io.github.pkuehne.taprace';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('host a room, run a module in the WebView, administer, switch', (tester) async {
    Future<void> waitFor(String what, bool Function() ok, {int seconds = 40}) async {
      final sw = Stopwatch()..start();
      while (!ok()) {
        if (sw.elapsed.inSeconds > seconds) fail('Timed out waiting for $what');
        await tester.pump(const Duration(milliseconds: 100));
      }
      // Long enough for the CI script to photograph each stage.
      await tester.pump(const Duration(seconds: 2));
    }

    Future<void> tap(Finder f) async {
      await waitFor('$f', () => f.evaluate().isNotEmpty);
      await tester.ensureVisible(f.first);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(f.first);
      await tester.pump(const Duration(milliseconds: 600));
    }

    // The list of activities is longer than a small screen.
    Future<void> openActivity(String name) async {
      await waitFor('the lobby', () => find.text('Activities').evaluate().isNotEmpty);
      await tester.scrollUntilVisible(find.text(name), 200, scrollable: find.byType(Scrollable).first);
      await tap(find.text(name));
    }

    // enterText bypasses the system keyboard, which would otherwise attach a
    // moment later and restore the old text.
    tester.testTextInput.register();
    addTearDown(tester.testTextInput.unregister);

    late SessionController room;
    final base = await app.loadServices();
    expect(base.bundle.invalid, isEmpty);
    final services = AppServices(
      bundle: base.bundle,
      storage: base.storage,
      log: base.log,
      sessionFactory: (s) => room = SessionController(bundle: s.bundle, storage: s.storage, log: s.log),
    );
    await tester.pumpWidget(app.CacophonyApp(services: Future.value(services)));

    await tap(find.text('Create a room'));
    await tap(find.text('Approve each person'));
    await tap(find.text('Open the room'));
    await waitFor('the QR code', () => find.byType(QrImageView).evaluate().isNotEmpty);
    debugPrint('Hosting on ${room.address}, found ${room.availableAddresses}');

    final guest = await Peer.connect(room.lanOrigin!);
    final alive = Timer.periodic(const Duration(seconds: 3), (_) => guest.send('client.ping'));
    guest.send('client.join', {'invite': Uri.parse(room.joinUrl!).fragment.substring(2), 'name': 'Ann'});
    await guest.adopt();

    // The module's own JavaScript connects over loopback and reports ready.
    await openActivity('Tap Race');
    await waitFor('the module to run in the WebView', () => room.startBlocker == null);
    final instance = room.activity!.instanceId;
    final page = room.activity!.pageId;
    await tap(find.text('Start'));
    await guest.enterActivity();

    // Administration over the running WebView.
    await tap(find.byIcon(Icons.group));
    await tap(find.byTooltip('Options for Ann'));
    await tap(find.text('Rename'));
    await tester.enterText(find.byType(TextField), 'Annie');
    await tester.pump(const Duration(seconds: 1));
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'Annie');
    await tap(find.widgetWithText(FilledButton, 'Rename'));
    expect((await guest.expectMessage('session.renamed'))['name'], 'Annie');
    await tester.tapAt(const Offset(40, 60));
    await tester.pump(const Duration(seconds: 1));

    // A guest's actions reach the WebView's rules and come back.
    for (var i = 0; i < 3; i++) {
      guest.send('module.action', {'type': 'tap', 'requestId': 't$i', 'payload': {'n': 20}});
      await guest.expectMessage('module.ack', (p) => p['requestId'] == 't$i' && p['ok'] == true);
    }
    await waitFor('the race to finish', () => room.activity!.completed);
    expect(room.activity!.instanceId, instance);
    expect(room.activity!.pageId, page, reason: 'the WebView must not have reloaded');
    expect(room.activity!.phase, ActivityPhase.running);
    expect(room.activity!.module.manifest.id, _race);

    await tap(find.text('Back to lobby'));
    await waitFor('the lobby', () => guest.place == 'lobby');
    await openActivity('Group Vote');
    await waitFor('the second module', () => room.activity?.notReadyReason == 'Write a question.');

    await tap(find.text('Back to lobby'));
    await tap(find.byTooltip('Room menu'));
    await tap(find.text('End room'));
    await tap(find.widgetWithText(FilledButton, 'End room'));
    await waitFor('the goodbye', () => guest.place == 'ended');
    expect(find.text('Create a room'), findsOneWidget);
    alive.cancel();
  });
}
