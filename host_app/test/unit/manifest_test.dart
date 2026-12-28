import 'dart:convert';

import 'package:cacophony/core/bundle.dart';
import 'package:cacophony/core/manifest.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/world.dart';

const _files = {'host.html', 'participant.html', 'game.js', 'img/a.png'};

Map<String, Object?> _valid([Map<String, Object?> changes = const {}]) => {
  'id': 'org.example.game',
  'name': 'Game',
  'version': '1.0.0',
  'sdkVersion': 1,
  'description': 'A game.',
  'hostEntry': 'host.html',
  'participantEntry': 'participant.html',
  ...changes,
};

void main() {
  test('a minimal manifest is valid and restrictive', () {
    final m = ModuleManifest.parse(_valid(), files: _files);
    expect(m.supportsLateJoin, isFalse);
    expect(m.persistentStorage, isFalse);
    expect(m.isParticipantAsset('participant.html'), isTrue);
    expect(m.isParticipantAsset('host.html'), isFalse);
    expect(m.isParticipantAsset('game.js'), isFalse);
  });

  test('directories in participantAssets cover their contents only', () {
    final m = ModuleManifest.parse(_valid({'participantAssets': ['img/']}), files: _files);
    expect(m.isParticipantAsset('img/a.png'), isTrue);
    expect(m.isParticipantAsset('img-secret.png'), isFalse);
  });

  final broken = <String, Map<String, Object?>>{
    'an id that is not reverse-DNS': {'id': 'game'},
    'an id with a path in it': {'id': 'org.example/../x'},
    'a missing name': {'name': null},
    'a wrong SDK version': {'sdkVersion': 2},
    'a bad version': {'version': 'one'},
    'a traversal entry path': {'hostEntry': '../host.html'},
    'an absolute entry path': {'participantEntry': '/participant.html'},
    'an entry that does not exist': {'hostEntry': 'missing.html'},
    'an entry that is not a page': {'hostEntry': 'game.js'},
    'a missing asset': {'participantAssets': ['nope.js']},
    'a host page published to guests': {'participantAssets': ['host.html']},
    'one page for both roles': {'participantEntry': 'host.html'},
    'inverted limits': {'minParticipants': 5, 'maxParticipants': 2},
    'a flag that is not a boolean': {'supportsLateJoin': 'yes'},
    'a bad storage block': {'storage': 'lots'},
  };
  broken.forEach((what, change) {
    test('rejects $what', () {
      expect(() => ModuleManifest.parse(_valid(change), files: _files), throwsA(isA<ManifestException>()));
    });
  });

  test('all problems are reported together', () {
    try {
      ModuleManifest.parse({}, files: _files);
      fail('should have thrown');
    } on ManifestException catch (e) {
      expect(e.problems.length, greaterThan(4));
    }
  });

  test('invalid and duplicate modules are excluded with a reason; others still load', () async {
    final bundle = await testBundle(extra: [
      {'source': 'broken', 'manifest': _valid({'sdkVersion': 9}), 'files': {'host.html': 'a', 'participant.html': 'b'}},
      {'source': 'copycat', 'manifest': _valid({'id': quizId}), 'files': {'host.html': 'a', 'participant.html': 'b'}},
    ]);
    expect(bundle.modules, hasLength(2));
    expect(bundle.invalid.map((m) => m.label), ['broken', 'copycat']);
    expect(bundle.invalid.first.reason, contains('SDK 9'));
    expect(jsonEncode(bundle.modules.map((m) => m.manifest.id).toList()), contains(quizId));
  });

  test('unknown file types are not served', () => expect(WebBundle.contentType('a.exe'), isNull));
}
