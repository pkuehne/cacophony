import 'protocol.dart';

class ManifestException implements Exception {
  ManifestException(this.problems);
  final List<String> problems;
  @override
  String toString() => problems.join('; ');
}

/// Validated module manifest. The same validation runs at build time (in
/// tool/bundle.dart) and again on the device at startup.
class ModuleManifest {
  ModuleManifest._({
    required this.id,
    required this.name,
    required this.version,
    required this.description,
    required this.icon,
    required this.hostEntry,
    required this.participantEntry,
    required this.participantAssets,
    required this.minParticipants,
    required this.maxParticipants,
    required this.supportsLateJoin,
    required this.supportsHostParticipation,
    required this.persistentStorage,
    required this.storageSchemaVersion,
  });

  final String id;
  final String name;
  final String version;
  final String description;
  final String icon;
  final String hostEntry;
  final String participantEntry;

  /// Paths (or `dir/` prefixes) that may be served to the LAN. Anything not
  /// listed is host-only.
  final List<String> participantAssets;
  final int minParticipants;
  final int maxParticipants;
  final bool supportsLateJoin;
  final bool supportsHostParticipation;
  final bool persistentStorage;
  final int storageSchemaVersion;

  static final _id = RegExp(r'^[a-z][a-z0-9]*(\.[a-z][a-z0-9_]*)+$');
  static final _version = RegExp(r'^\d+\.\d+\.\d+([-+][0-9A-Za-z.-]+)?$');
  static final _segment = RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9._-]*$');

  static bool isSafePath(String path) =>
      path.isNotEmpty && path.length <= 200 && path.split('/').every(_segment.hasMatch);

  bool isParticipantAsset(String path) =>
      path == participantEntry ||
      participantAssets.any((p) => p.endsWith('/') ? path.startsWith(p) : path == p);

  /// Parses [json]. When [files] is given, also checks that declared files exist.
  factory ModuleManifest.parse(Object? json, {Set<String>? files}) {
    if (json is! Map) throw ManifestException(['manifest is not a JSON object']);
    final problems = <String>[];

    String text(String key, int max, {String? fallback}) {
      final v = json[key] ?? fallback;
      if (v is String && v.trim().isNotEmpty && v.length <= max) return v.trim();
      problems.add('"$key" must be a non-empty string of at most $max characters');
      return '';
    }

    int integer(Object? v, String key, int min, int max) {
      if (v is int && v >= min && v <= max) return v;
      problems.add('"$key" must be an integer from $min to $max');
      return min;
    }

    bool boolean(Map<Object?, Object?> m, String key) {
      final v = m[key] ?? false;
      if (v is bool) return v;
      problems.add('"$key" must be true or false');
      return false;
    }

    final id = text('id', 100);
    if (id.isNotEmpty && !_id.hasMatch(id)) {
      problems.add('"id" must be reverse-DNS, such as org.example.voting');
    }
    final version = text('version', 40);
    if (version.isNotEmpty && !_version.hasMatch(version)) {
      problems.add('"version" must be semantic, such as 1.0.0');
    }
    if (json['sdkVersion'] != sdkVersion) {
      problems.add('needs SDK ${json['sdkVersion']}, this app provides SDK $sdkVersion');
    }

    String entry(String key) {
      final path = text(key, 200);
      if (path.isEmpty) return path;
      if (!isSafePath(path) || !path.endsWith('.html')) {
        problems.add('"$key" must be a safe relative path to an .html file');
      } else if (files != null && !files.contains(path)) {
        problems.add('"$key" file $path is missing');
      }
      return path;
    }

    final hostEntry = entry('hostEntry');
    final participantEntry = entry('participantEntry');
    final assets = <String>[];
    final rawAssets = json['participantAssets'] ?? const <Object?>[];
    if (rawAssets is List) {
      for (final a in rawAssets) {
        final bare = a is String && a.endsWith('/') ? a.substring(0, a.length - 1) : a;
        if (a is! String || bare is! String || !isSafePath(bare)) {
          problems.add('"participantAssets" has an unsafe path: $a');
        } else if (files != null &&
            !(a.endsWith('/') ? files.any((f) => f.startsWith(a)) : files.contains(a))) {
          problems.add('"participantAssets" file $a is missing');
        } else {
          assets.add(a);
        }
      }
    } else {
      problems.add('"participantAssets" must be a list');
    }
    if (hostEntry.isNotEmpty && (hostEntry == participantEntry || assets.contains(hostEntry))) {
      problems.add('"hostEntry" must not be served to participants');
    }

    final min = integer(json['minParticipants'] ?? 1, 'minParticipants', 1, 100);
    final max = integer(json['maxParticipants'] ?? 30, 'maxParticipants', 1, 100);
    if (min > max) problems.add('"minParticipants" is greater than "maxParticipants"');

    final storage = json['storage'] ?? const <String, Object?>{};
    var persistent = false;
    var schema = 1;
    if (storage is Map) {
      persistent = boolean(storage, 'persistent');
      schema = integer(storage['schemaVersion'] ?? 1, 'storage.schemaVersion', 1, 1 << 30);
    } else {
      problems.add('"storage" must be an object');
    }

    final manifest = ModuleManifest._(
      id: id,
      name: text('name', 40),
      version: version,
      description: text('description', 200),
      icon: text('icon', 8, fallback: '🎲'),
      hostEntry: hostEntry,
      participantEntry: participantEntry,
      participantAssets: assets,
      minParticipants: min,
      maxParticipants: max,
      supportsLateJoin: boolean(json, 'supportsLateJoin'),
      supportsHostParticipation: boolean(json, 'supportsHostParticipation'),
      persistentStorage: persistent,
      storageSchemaVersion: schema,
    );
    if (problems.isNotEmpty) throw ManifestException(problems);
    return manifest;
  }

  Map<String, Object?> toPublicJson() => {
    'id': id,
    'name': name,
    'version': version,
    'description': description,
    'icon': icon,
  };
}
