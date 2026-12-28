// Packs the participant shell, SDK and every module under modules/ into
// host_app/assets/bundle/. Modules are discovered by manifest.json, so adding
// one needs no change here or anywhere else in the platform.
//
//   dart run tool/bundle.dart
import 'dart:convert';
import 'dart:io';

import 'package:cacophony/core/bundle.dart';
import 'package:cacophony/core/manifest.dart';
import 'package:path/path.dart' as p;

void main() {
  final app = p.dirname(p.dirname(p.fromUri(Platform.script)));
  final root = p.dirname(app);
  final out = Directory(p.join(app, 'assets', 'bundle'));
  if (out.existsSync()) {
    for (final f in out.listSync()) {
      if (p.basename(f.path) != '.gitkeep') f.deleteSync(recursive: true);
    }
  } else {
    out.createSync(recursive: true);
  }

  Map<String, String> pack(String prefix, Directory dir) {
    final files = <String, String>{};
    for (final f in dir.listSync(recursive: true).whereType<File>()) {
      final rel = p.split(p.relative(f.path, from: dir.path)).join('/');
      if (rel.endsWith('.map')) continue; // Source maps are never shipped.
      if (!ModuleManifest.isSafePath(rel) || WebBundle.contentType(rel) == null) {
        stderr.writeln('  skipped $prefix/$rel (unsupported name or type)');
        continue;
      }
      final asset = '${prefix}__${rel.replaceAll('/', '__')}';
      if (files.containsValue(asset)) {
        stderr.writeln('$prefix: "$rel" collides with another file once flattened.');
        exit(1);
      }
      f.copySync(p.join(out.path, asset));
      files[rel] = asset;
    }
    return files;
  }

  var failed = false;
  final ids = <String, String>{};
  final modules = <Object>[];
  final dirs = Directory(p.join(root, 'modules')).listSync().whereType<Directory>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final dir in dirs) {
    final source = p.basename(dir.path);
    final manifestFile = File(p.join(dir.path, 'manifest.json'));
    if (!manifestFile.existsSync()) continue;
    try {
      final dist = Directory(p.join(dir.path, 'dist'));
      if (!dist.existsSync()) throw ManifestException(['dist/ is missing; build the module first']);
      final json = jsonDecode(manifestFile.readAsStringSync());
      final files = pack('m_$source', dist);
      final m = ModuleManifest.parse(json, files: files.keys.toSet());
      final other = ids[m.id];
      if (other != null) throw ManifestException(['id ${m.id} is already used by $other']);
      ids[m.id] = source;
      modules.add({'source': source, 'manifest': json, 'files': files});
      stdout.writeln('  ${m.id} ${m.version} (${files.length} files)');
    } on ManifestException catch (e) {
      stderr.writeln('modules/$source: $e');
      failed = true;
    } on FormatException catch (e) {
      stderr.writeln('modules/$source/manifest.json: ${e.message}');
      failed = true;
    }
  }
  if (failed) exit(1);

  File(p.join(out.path, 'registry.json')).writeAsStringSync(
    const JsonEncoder.withIndent(' ').convert({
      'shell': pack('shell', Directory(p.join(root, 'participant_shell'))),
      'sdk': pack('sdk', Directory(p.join(root, 'module_sdk', 'dist'))),
      'modules': modules,
    }),
  );
  stdout.writeln('Bundled ${modules.length} modules.');
}
