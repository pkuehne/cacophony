import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'ids.dart';

class StorageException implements Exception {
  StorageException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => message;
}

class StorageQuota {
  const StorageQuota({
    this.maxDocumentBytes = 256 * 1024,
    this.maxDocuments = 500,
    this.maxAssetBytes = 5 * 1024 * 1024,
    this.maxTotalBytes = 25 * 1024 * 1024,
  });
  final int maxDocumentBytes;
  final int maxDocuments;
  final int maxAssetBytes;
  final int maxTotalBytes;
}

class StorageUsage {
  const StorageUsage(this.documents, this.assets, this.bytes);
  final int documents;
  final int assets;
  final int bytes;
}

/// Durable storage for all modules, one directory per module id.
///
/// Layout: `<root>/<moduleId>/docs/<hex(key)>.json` and
/// `<root>/<moduleId>/assets/<hex(id)>.bin`. Every write goes to a temporary
/// file that is flushed and then renamed over the target, so a failed write
/// leaves the previous version intact.
class PlatformStorage {
  PlatformStorage(this.root, {this.quota = const StorageQuota()});
  final Directory root;
  final StorageQuota quota;
  final _open = <String, ModuleStorage>{};

  ModuleStorage forModule(String moduleId, {int? schemaVersion}) {
    if (!RegExp(r'^[a-z0-9._]+$').hasMatch(moduleId) || moduleId.contains('..')) {
      throw ArgumentError.value(moduleId, 'moduleId');
    }
    final s = _open[moduleId] ??= ModuleStorage._(
      Directory(p.join(root.path, moduleId)),
      quota,
    );
    if (schemaVersion != null) s._schemaVersion = schemaVersion;
    return s;
  }

  /// Module ids that hold data, including modules no longer installed.
  Future<Map<String, StorageUsage>> usage() async {
    final out = <String, StorageUsage>{};
    if (!await root.exists()) return out;
    await for (final dir in root.list()) {
      if (dir is! Directory) continue;
      final id = p.basename(dir.path);
      final u = await forModule(id).usage();
      if (u.bytes > 0) out[id] = u;
    }
    return out;
  }
}

class ModuleStorage {
  ModuleStorage._(this._dir, this._quota);
  final Directory _dir;
  final StorageQuota _quota;
  int _schemaVersion = 1;
  Future<void> _tail = Future.value();

  Directory get _docs => Directory(p.join(_dir.path, 'docs'));
  Directory get _assets => Directory(p.join(_dir.path, 'assets'));

  static const _assetTypes = {
    'image/png',
    'image/jpeg',
    'image/gif',
    'image/webp',
    'audio/mpeg',
    'audio/ogg',
    'audio/wav',
  };

  /// Serialises operations so quota checks and writes cannot interleave.
  Future<T> _locked<T>(Future<T> Function() body) {
    final run = _tail.then((_) => body());
    _tail = run.then<void>((_) {}, onError: (_) {});
    return run.onError<FileSystemException>(
      (e, _) => throw StorageException(
        'io_error',
        'The device could not complete the storage operation. It may be full.',
      ),
    );
  }

  static String _fileName(Object? key, String extension) {
    if (key is! String || key.isEmpty) {
      throw StorageException('bad_key', 'Storage keys must be non-empty strings.');
    }
    final bytes = utf8.encode(key);
    if (bytes.length > 100) {
      throw StorageException('bad_key', 'Storage keys are limited to 100 bytes.');
    }
    return '${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}.$extension';
  }

  static String _keyOf(String path) {
    final hex = p.basenameWithoutExtension(path);
    return utf8.decode([
      for (var i = 0; i + 1 < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16),
    ]);
  }

  static Future<List<File>> _files(Directory dir, String ext) async => await dir.exists()
      ? [
          await for (final f in dir.list())
            if (f is File && f.path.endsWith(ext)) f,
        ]
      : [];

  Future<StorageUsage> _usage() async {
    final docs = await _files(_docs, '.json');
    final assets = await _files(_assets, '.bin');
    var bytes = 0;
    for (final f in [...docs, ...assets]) {
      bytes += await f.length();
    }
    return StorageUsage(docs.length, assets.length, bytes);
  }

  Future<StorageUsage> usage() => _locked(_usage);

  Future<void> _write(File target, List<int> bytes) async {
    final old = await target.exists() ? await target.length() : 0;
    final used = await _usage();
    if (used.bytes - old + bytes.length > _quota.maxTotalBytes) {
      throw StorageException(
        'quota_exceeded',
        'This activity has used all of its storage. Delete something and try again.',
      );
    }
    await target.parent.create(recursive: true);
    final tmp = File('${target.path}.${randomToken(6)}.tmp');
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(target.path);
    } catch (_) {
      if (await tmp.exists()) await tmp.delete();
      rethrow;
    }
  }

  Future<Map<String, Object?>> _readDoc(File f) async {
    try {
      return jsonDecode(await f.readAsString()) as Map<String, Object?>;
    } on FormatException {
      throw StorageException('corrupt', 'A saved document could not be read.');
    }
  }

  Future<List<Map<String, Object?>>> list([String prefix = '']) => _locked(() async {
    final out = <Map<String, Object?>>[];
    for (final f in await _files(_docs, '.json')) {
      final key = _keyOf(f.path);
      if (!key.startsWith(prefix)) continue;
      final stat = await f.stat();
      out.add({'key': key, 'bytes': stat.size, 'updatedAt': stat.modified.toUtc().toIso8601String()});
    }
    out.sort((a, b) => (a['key'] as String).compareTo(b['key'] as String));
    return out;
  });

  /// `{value, schemaVersion, updatedAt}`, or null when [key] does not exist.
  Future<Map<String, Object?>?> get(Object? key) {
    final name = _fileName(key, 'json');
    return _locked(() async {
      final f = File(p.join(_docs.path, name));
      return await f.exists() ? _readDoc(f) : null;
    });
  }

  Future<void> put(Object? key, Object? value) {
    final name = _fileName(key, 'json');
    final bytes = utf8.encode(
      jsonEncode({
        'schemaVersion': _schemaVersion,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
        'value': value,
      }),
    );
    if (bytes.length > _quota.maxDocumentBytes) {
      throw StorageException('too_large', 'The document is larger than the platform allows.');
    }
    return _locked(() async {
      final target = File(p.join(_docs.path, name));
      if (!await target.exists() &&
          (await _files(_docs, '.json')).length >= _quota.maxDocuments) {
        throw StorageException('quota_exceeded', 'This activity has saved too many documents.');
      }
      await _write(target, bytes);
    });
  }

  Future<bool> delete(Object? key) => _delete(_docs, _fileName(key, 'json'));

  Future<bool> _delete(Directory dir, String name) => _locked(() async {
    final f = File(p.join(dir.path, name));
    if (!await f.exists()) return false;
    await f.delete();
    return true;
  });

  /// Asset files are `<content type>\n<bytes>`, so type and data commit together.
  Future<void> putAsset(Object? id, String contentType, Uint8List bytes) {
    final name = _fileName(id, 'bin');
    if (!_assetTypes.contains(contentType)) {
      throw StorageException('bad_type', 'Assets must be a common image or audio type.');
    }
    if (bytes.length > _quota.maxAssetBytes) {
      throw StorageException('too_large', 'The asset is larger than the platform allows.');
    }
    return _locked(
      () => _write(File(p.join(_assets.path, name)), [...ascii.encode('$contentType\n'), ...bytes]),
    );
  }

  Future<({String contentType, Uint8List bytes})?> getAsset(Object? id) {
    final name = _fileName(id, 'bin');
    return _locked(() async {
      final f = File(p.join(_assets.path, name));
      if (!await f.exists()) return null;
      final all = await f.readAsBytes();
      final split = all.indexOf(10);
      return (
        contentType: ascii.decode(all.sublist(0, split)),
        bytes: Uint8List.sublistView(all, split + 1),
      );
    });
  }

  Future<bool> deleteAsset(Object? id) => _delete(_assets, _fileName(id, 'bin'));

  Future<void> clear() => _locked(() async {
    if (await _dir.exists()) await _dir.delete(recursive: true);
  });
}
