import 'dart:convert';
import 'dart:math';

final _rng = Random.secure();

/// URL-safe cryptographically random token. 16 bytes = 128 bits.
String randomToken([int bytes = 16]) => base64Url
    .encode(List<int>.generate(bytes, (_) => _rng.nextInt(256)))
    .replaceAll('=', '');

/// Compares secrets without leaking the position of the first difference.
bool secretEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}
