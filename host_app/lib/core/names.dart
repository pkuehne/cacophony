/// Display-name rules shared by joining and renaming.
library;

const maxNameLength = 24;

/// Names the platform uses itself.
const _reserved = {'host'};

final _unsafe = RegExp(
  // Control characters, zero-width characters and bidirectional overrides:
  // invisible, and usable to impersonate another participant.
  '[\u0000-\u001f\u007f-\u009f\u200b\u200e\u200f\u2028-\u202e\u2060-\u2069\ufeff]',
);

/// Returns the cleaned name, or null when nothing usable remains.
String? cleanName(Object? raw) {
  if (raw is! String || raw.length > 400) return null;
  final name = raw.replaceAll(_unsafe, '').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (name.isEmpty || name.runes.length > maxNameLength) return null;
  return name;
}

String nameKey(String name) => name.toLowerCase();

bool isReservedName(String name) => _reserved.contains(nameKey(name));
