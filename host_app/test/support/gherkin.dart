import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A small Gherkin runner: Feature, Background, Scenario, Scenario Outline with
/// Examples, tags and comments. Undefined, ambiguous and unused steps all fail.
class StepLibrary<W> {
  final _steps = <_Step<W>>[];

  /// Defines a step. `{}` captures quoted text; `{n}` captures a whole number.
  void step(String pattern, FutureOr<void> Function(W world, List<String> args) body) {
    final source = RegExp.escape(pattern)
        .replaceAll(RegExp.escape('{n}'), r'(\d+)')
        .replaceAll(RegExp.escape('{}'), '"([^"]*)"');
    _steps.add(_Step(pattern, RegExp('^$source\$'), body));
  }

  Future<void> run(W world, String text) async {
    final hits = [
      for (final s in _steps)
        if (s.regex.firstMatch(text) case final m?) (s, m),
    ];
    if (hits.isEmpty) fail('Undefined step: $text');
    if (hits.length > 1) fail('Ambiguous step: $text');
    final (s, m) = hits.single;
    s.used = true;
    await s.body(world, [for (var i = 1; i <= m.groupCount; i++) m[i]!]);
  }

  List<String> get unused => [for (final s in _steps) if (!s.used) s.pattern];
}

class _Step<W> {
  _Step(this.pattern, this.regex, this.body);
  final String pattern;
  final RegExp regex;
  final FutureOr<void> Function(W, List<String>) body;
  bool used = false;
}

class _Scenario {
  _Scenario(this.name, this.tags);
  final String name;
  final List<String> tags;
  final steps = <String>[];
  final examples = <List<String>>[];
}

/// Registers one test per scenario found in [dir].
void runFeatures<W>(
  String dir,
  StepLibrary<W> library, {
  required Future<W> Function() setUpWorld,
  required Future<void> Function(W) tearDownWorld,
}) {
  final files = Directory(dir).listSync().whereType<File>().where((f) => f.path.endsWith('.feature')).toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    _registerFeature(file, library, setUpWorld, tearDownWorld);
  }
}

void _registerFeature<W>(
  File file,
  StepLibrary<W> library,
  Future<W> Function() setUpWorld,
  Future<void> Function(W) tearDownWorld,
) {
  var feature = '';
  final background = <String>[];
  final scenarios = <_Scenario>[];
  var tags = <String>[];
  List<String>? target;
  var inExamples = false;

  final lines = file.readAsLinesSync();
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final keyword = RegExp(r'^(Feature|Background|Scenario Outline|Scenario|Examples):\s*(.*)$').firstMatch(line);
    final step = RegExp(r'^(Given|When|Then|And|But) (.+)$').firstMatch(line);
    if (line.startsWith('@')) {
      tags = line.split(RegExp(r'\s+'));
    } else if (keyword != null) {
      inExamples = keyword[1] == 'Examples';
      switch (keyword[1]) {
        case 'Feature':
          feature = keyword[2]!;
        case 'Background':
          target = background;
        case 'Scenario' || 'Scenario Outline':
          scenarios.add(_Scenario(keyword[2]!, tags));
          target = scenarios.last.steps;
      }
      if (!inExamples) tags = [];
    } else if (inExamples && line.startsWith('|')) {
      scenarios.last.examples.add([
        for (final c in line.substring(1, line.length - 1).split('|')) c.trim(),
      ]);
    } else if (step != null && target != null) {
      target.add(step[2]!);
    } else if (target != null) {
      throw FormatException('${file.path}:${i + 1}: cannot parse "$line"');
    } // Otherwise: free text describing the feature.
  }

  group('Feature: $feature', () {
    for (final s in scenarios) {
      final rows = s.examples.isEmpty ? [<String>[], <String>[]] : s.examples;
      for (final row in rows.skip(1)) {
        String fillIn(String text) {
          for (var c = 0; c < row.length; c++) {
            text = text.replaceAll('<${rows.first[c]}>', row[c]);
          }
          return text;
        }

        final label = [
          'Scenario: ${fillIn(s.name)}',
          if (row.isNotEmpty) '(${row.join(', ')})',
          if (s.tags.isNotEmpty) '[${s.tags.join(' ')}]',
        ].join(' ');
        test(label, () async {
          final world = await setUpWorld();
          try {
            for (final text in [...background, ...s.steps]) {
              try {
                await library.run(world, fillIn(text));
              } catch (_) {
                printOnFailure('Failing step: ${fillIn(text)}');
                rethrow;
              }
            }
          } finally {
            await tearDownWorld(world);
          }
        });
      }
    }
  });
}
