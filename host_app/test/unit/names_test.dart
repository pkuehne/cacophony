import 'package:cacophony/core/names.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('trims and collapses whitespace', () => expect(cleanName('  Ann \t Lee '), 'Ann Lee'));
  test('counts characters, not UTF-16 units', () {
    expect(cleanName('🎉' * 24), isNotNull);
    expect(cleanName('🎉' * 25), isNull);
  });
  test('strips invisible and direction-changing characters', () {
    expect(cleanName('A\u202Enn\u200B'), 'Ann');
    expect(cleanName('\u200B\u202E'), isNull);
  });
  test('keeps joiners inside emoji', () => expect(cleanName('👩\u200d🚀'), '👩\u200d🚀'));
  test('rejects anything that is not text', () {
    for (final v in [null, 1, <String>[], 'x' * 500]) {
      expect(cleanName(v), isNull);
    }
  });
}
