import 'dart:convert';
import 'dart:typed_data';

import 'manifest.dart';

/// Reads one file of the generated bundle (assets/bundle/) by its flat name.
typedef BundleReader = Future<Uint8List> Function(String assetName);

class InstalledModule {
  InstalledModule(this.manifest, this._files);
  final ModuleManifest manifest;
  final Map<String, String> _files;

  /// Asset name for a module-relative [path], or null when it does not exist
  /// or is not visible to the role.
  String? resolve(String path, {required bool host}) {
    if (!host && !manifest.isParticipantAsset(path)) return null;
    return _files[path];
  }
}

class InvalidModule {
  InvalidModule(this.label, this.reason);
  final String label;
  final String reason;
}

/// The web files shipped inside the app: participant shell, SDK and modules.
///
/// The registry is generated from module build outputs, so this class knows
/// nothing about any particular module.
class WebBundle {
  WebBundle._(this._read, this._shell, this._sdk, this.modules, this.invalid);

  final BundleReader _read;
  final Map<String, String> _shell;
  final Map<String, String> _sdk;
  final List<InstalledModule> modules;
  final List<InvalidModule> invalid;
  final _cache = <String, Uint8List>{};

  static Future<WebBundle> load(BundleReader read) async {
    final registry = jsonDecode(utf8.decode(await read('registry.json'))) as Map<String, Object?>;
    Map<String, String> files(Object? m) => (m as Map).cast<String, String>();
    final modules = <InstalledModule>[];
    final invalid = <InvalidModule>[];
    final seen = <String>{};
    for (final raw in registry['modules'] as List) {
      final entry = raw as Map<String, Object?>;
      final label = '${entry['source']}';
      try {
        final f = files(entry['files']);
        final manifest = ModuleManifest.parse(entry['manifest'], files: f.keys.toSet());
        if (!seen.add(manifest.id)) {
          throw ManifestException(['another module already uses the id ${manifest.id}']);
        }
        modules.add(InstalledModule(manifest, f));
      } on ManifestException catch (e) {
        invalid.add(InvalidModule(label, '$e'));
      }
    }
    return WebBundle._(
      read,
      files(registry['shell']),
      files(registry['sdk']),
      List.unmodifiable(modules),
      List.unmodifiable(invalid),
    );
  }

  InstalledModule? module(String id) {
    for (final m in modules) {
      if (m.manifest.id == id) return m;
    }
    return null;
  }

  String? shellAsset(String path) => _shell[path];

  /// Files available to every module in both roles (party-sdk.js, party-ui.css).
  String? sdkAsset(String path) => _sdk[path];

  Future<Uint8List> bytes(String assetName) async =>
      _cache[assetName] ??= await _read(assetName);

  static const _types = {
    'html': 'text/html; charset=utf-8',
    'js': 'text/javascript; charset=utf-8',
    'mjs': 'text/javascript; charset=utf-8',
    'css': 'text/css; charset=utf-8',
    'json': 'application/json; charset=utf-8',
    'svg': 'image/svg+xml',
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'gif': 'image/gif',
    'webp': 'image/webp',
    'ico': 'image/x-icon',
    'woff': 'font/woff',
    'woff2': 'font/woff2',
    'ttf': 'font/ttf',
    'mp3': 'audio/mpeg',
    'ogg': 'audio/ogg',
    'wav': 'audio/wav',
    'wasm': 'application/wasm',
    'txt': 'text/plain; charset=utf-8',
  };

  /// Returns null for file types the platform does not serve.
  static String? contentType(String path) =>
      _types[path.substring(path.lastIndexOf('.') + 1).toLowerCase()];
}
