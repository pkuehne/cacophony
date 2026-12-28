import 'dart:io';
import 'dart:typed_data';

import 'package:cacophony/core/storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late PlatformStorage storage;
  const quota = StorageQuota(maxDocumentBytes: 1000, maxDocuments: 3, maxAssetBytes: 500, maxTotalBytes: 1500);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('cacophony_storage_');
    storage = PlatformStorage(dir, quota: quota);
  });
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Matcher code(String c) => throwsA(isA<StorageException>().having((e) => e.code, 'code', c));

  test('modules cannot see each other', () async {
    final a = storage.forModule('org.a'), b = storage.forModule('org.b');
    await a.put('k', 'mine');
    expect(await b.get('k'), isNull);
    expect(await b.list(), isEmpty);
    await b.put('k', 'other');
    await b.clear();
    expect((await a.get('k'))!['value'], 'mine');
    expect((await storage.usage()).keys, ['org.a']);
  });

  test('hostile keys stay inside the namespace', () async {
    final a = storage.forModule('org.a');
    await a.put('../../org.b/docs/x', 1);
    expect(await storage.forModule('org.b').list(), isEmpty);
    expect((await a.list()).single['key'], '../../org.b/docs/x');
  });

  test('hostile module ids are refused', () {
    for (final id in ['..', 'a/../b', 'a/b', '']) {
      expect(() => storage.forModule(id), throwsArgumentError);
    }
  });

  test('limits: key, document size, document count, total', () async {
    final a = storage.forModule('org.a');
    expect(() => a.put('', 1), code('bad_key'));
    expect(() => a.put(5, 1), code('bad_key'));
    expect(() => a.put('k' * 101, 1), code('bad_key'));
    expect(() => a.put('k', 'x' * 1000), code('too_large'));
    await a.put('1', 'x' * 700);
    await expectLater(a.put('2', 'x' * 700), code('quota_exceeded'));
    await a.put('1', 'x' * 800); // Replacing counts only the difference.
    await a.put('2', 1);
    await a.put('3', 1);
    await expectLater(a.put('4', 1), code('quota_exceeded'));
  });

  test('a failed write leaves the previous version and no debris', () async {
    final a = storage.forModule('org.a');
    await a.put('1', 'x' * 700);
    await expectLater(a.put('2', 'x' * 800), code('quota_exceeded'));
    await a.put('1', 'good');
    final docs = Directory('${dir.path}/org.a/docs');
    // Make the rename target impossible to replace.
    final target = docs.listSync().single.path;
    File(target).deleteSync();
    Directory('$target/block').createSync(recursive: true);
    await expectLater(a.put('1', 'new'), code('io_error'));
    expect(docs.listSync().where((f) => f.path.endsWith('.tmp')), isEmpty);
  });

  test('a damaged document is an error, not silent loss', () async {
    final a = storage.forModule('org.a');
    await a.put('k', 1);
    final f = Directory('${dir.path}/org.a/docs').listSync().single as File;
    f.writeAsStringSync('{broken');
    await expectLater(a.get('k'), code('corrupt'));
    expect(f.existsSync(), isTrue);
  });

  test('concurrent writes cannot jointly exceed the quota', () async {
    final a = storage.forModule('org.a');
    final results = await Future.wait([
      for (var i = 0; i < 3; i++)
        a.put('$i', 'x' * 700).then((_) => true, onError: (_) => false),
    ]);
    expect(results.where((ok) => ok), hasLength(1));
  });

  test('assets round-trip and are type- and size-checked', () async {
    final a = storage.forModule('org.a');
    final bytes = Uint8List.fromList([10, 0, 255, 10]);
    await a.putAsset('pic', 'image/png', bytes);
    final got = (await a.getAsset('pic'))!;
    expect(got.contentType, 'image/png');
    expect(got.bytes, bytes);
    expect(() => a.putAsset('x', 'text/html', bytes), code('bad_type'));
    expect(() => a.putAsset('x', 'image/svg+xml', bytes), code('bad_type'));
    expect(() => a.putAsset('x', 'image/png', Uint8List(501)), code('too_large'));
    expect(await a.deleteAsset('pic'), isTrue);
    expect(await a.getAsset('pic'), isNull);
  });

  test('looking at usage does not change the schema version', () async {
    final a = storage.forModule('org.a', schemaVersion: 4);
    await a.put('k', 1);
    await storage.usage();
    await a.put('k', 2);
    expect((await a.get('k'))!['schemaVersion'], 4);
  });
}
