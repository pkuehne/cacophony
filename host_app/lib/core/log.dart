import 'dart:async';
import 'dart:collection';

enum LogLevel { debug, info, warning, error }

class LogEntry {
  LogEntry(this.time, this.level, this.event, this.fields);
  final DateTime time;
  final LogLevel level;
  final String event;
  final Map<String, Object?> fields;

  @override
  String toString() {
    final t = time.toIso8601String().substring(11, 23);
    final f = fields.entries.map((e) => '${e.key}=${e.value}').join(' ');
    return '$t ${level.name.toUpperCase()} $event${f.isEmpty ? '' : ' $f'}';
  }
}

/// Bounded, structured, on-device log. Never leaves the host.
///
/// Fields whose key looks sensitive are redacted, so a careless call site
/// cannot leak a credential or a participant's name.
class PartyLog {
  PartyLog({this.capacity = 400, this.echo});

  final int capacity;
  final void Function(LogEntry)? echo;
  final _entries = ListQueue<LogEntry>();
  final _changes = StreamController<void>.broadcast();

  static final _sensitive = RegExp(
    r'(secret|token|credential|invite|name|payload)',
    caseSensitive: false,
  );

  List<LogEntry> get entries => List.unmodifiable(_entries);
  Stream<void> get changes => _changes.stream;

  void log(LogLevel level, String event, [Map<String, Object?> fields = const {}]) {
    final safe = {
      for (final e in fields.entries)
        e.key: _sensitive.hasMatch(e.key) ? '[redacted]' : e.value,
    };
    final entry = LogEntry(DateTime.now(), level, event, safe);
    _entries.addLast(entry);
    while (_entries.length > capacity) {
      _entries.removeFirst();
    }
    echo?.call(entry);
    _changes.add(null);
  }

  void info(String e, [Map<String, Object?> f = const {}]) => log(LogLevel.info, e, f);
  void warn(String e, [Map<String, Object?> f = const {}]) => log(LogLevel.warning, e, f);
  void error(String e, [Map<String, Object?> f = const {}]) => log(LogLevel.error, e, f);
}
