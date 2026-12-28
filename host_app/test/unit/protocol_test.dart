import 'package:cacophony/core/ids.dart';
import 'package:cacophony/core/log.dart';
import 'package:cacophony/core/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('envelopes round-trip', () {
    final m = Inbound.parse(envelope('module.action', {'a': 1}, sessionId: 's', instanceId: 'i'))!;
    expect((m.type, m.payload['a'], m.sessionId, m.instanceId), ('module.action', 1, 's', 'i'));
  });

  test('anything off-schema is null', () {
    final good = envelope('a.b', const {});
    for (final bad in <Object?>[
      null,
      [],
      'a',
      {...good, 'protocolVersion': 2},
      {...good, 'type': 5},
      {...good, 'type': 'no-dot'},
      {...good, 'type': 'a.${'b' * 60}'},
      {...good, 'payload': []},
      {...good, 'sessionId': 7},
    ]) {
      expect(Inbound.parse(bad), isNull, reason: '$bad');
    }
  });

  test('tokens are long, URL-safe and unique', () {
    final t = {for (var i = 0; i < 1000; i++) randomToken()};
    expect(t, hasLength(1000));
    expect(t, everyElement(matches(r'^[A-Za-z0-9_-]{22}$')));
  });

  test('secret comparison', () {
    expect(secretEquals('abc', 'abc'), isTrue);
    expect(secretEquals('abc', 'abd'), isFalse);
    expect(secretEquals('abc', 'ab'), isFalse);
  });

  test('the log is bounded and redacts sensitive fields', () {
    final log = PartyLog(capacity: 3);
    for (var i = 0; i < 5; i++) {
      log.info('e$i', {'credential': 'xyzzy', 'displayName': 'Ann', 'n': i});
    }
    expect(log.entries, hasLength(3));
    expect('${log.entries}', allOf(isNot(contains('xyzzy')), isNot(contains('Ann')), contains('n=4')));
  });
}
