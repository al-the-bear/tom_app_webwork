/// Minimal deterministic YAML emitter for the Webwork bundle format.
///
/// `package:yaml` only parses; this emitter produces stable, human-readable
/// block-style YAML for the value shapes the Webwork model uses (maps, lists,
/// strings, numbers, booleans, null). Deterministic output matters: section
/// files are compared byte-wise for history snapshots and round-trip tests.
library;

/// Emits [value] (a map or list) as a YAML document string.
String emitYamlDocument(Object? value) {
  final buffer = StringBuffer();
  _emit(buffer, value, 0, atLineStart: true);
  return buffer.toString();
}

/// Recursively re-orders every mapping in [value] by key.
///
/// A section fragment gets its determinism from a *fixed* key order the schema
/// prescribes (format spec §3.4 rule 1), so it needs none of this. Structures
/// with an **open** key set — document preferences (§5.7) and the settings
/// fragments they resolve against — have no such schema to appeal to, and
/// sorting is the only ordering that stays deterministic when a later
/// specification adds a key this build has never heard of.
Object? deepSortKeys(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((k) => k.toString()).toList()..sort();
    return <String, Object?>{
      for (final key in keys) key: deepSortKeys(value[key]),
    };
  }
  if (value is List) return [for (final item in value) deepSortKeys(item)];
  return value;
}

/// Emits [value] as a **canonical fragment** (§3.4) with sorted keys.
String emitCanonicalFragment(Object? value) =>
    emitYamlDocument(deepSortKeys(value));

final _plainScalarRe = RegExp(r'^[A-Za-z0-9][A-Za-z0-9 _.\/@-]*$');
final _plainKeyRe = RegExp(r'^[A-Za-z0-9_$][A-Za-z0-9_.$-]*$');
const _reservedWords = {'true', 'false', 'null', 'yes', 'no', 'on', 'off'};

String _scalar(Object? value) {
  if (value == null) return 'null';
  if (value is bool || value is num) return value.toString();
  final s = value.toString();
  if (_plainScalarRe.hasMatch(s) &&
      !_reservedWords.contains(s.toLowerCase()) &&
      !s.endsWith(' ') &&
      num.tryParse(s) == null) {
    return s;
  }
  return _quote(s);
}

String _quote(String s) {
  final escaped = s
      .replaceAll(r'\', r'\\')
      .replaceAll('"', r'\"')
      .replaceAll('\n', r'\n')
      .replaceAll('\t', r'\t');
  return '"$escaped"';
}

String _key(String key) => _plainKeyRe.hasMatch(key) ? key : _quote(key);

void _emit(
  StringBuffer out,
  Object? value,
  int indent, {
  required bool atLineStart,
}) {
  final pad = '  ' * indent;
  if (value is Map) {
    if (value.isEmpty) {
      out.writeln(atLineStart ? '$pad{}' : '{}');
      return;
    }
    var first = true;
    for (final entry in value.entries) {
      final prefix = (first && !atLineStart) ? '' : pad;
      first = false;
      final k = _key(entry.key.toString());
      final v = entry.value;
      if (v is Map && v.isNotEmpty) {
        out.writeln('$prefix$k:');
        _emit(out, v, indent + 1, atLineStart: true);
      } else if (v is List && v.isNotEmpty) {
        out.writeln('$prefix$k:');
        _emit(out, v, indent + 1, atLineStart: true);
      } else if (v is Map) {
        out.writeln('$prefix$k: {}');
      } else if (v is List) {
        out.writeln('$prefix$k: []');
      } else {
        out.writeln('$prefix$k: ${_scalar(v)}');
      }
    }
  } else if (value is List) {
    if (value.isEmpty) {
      out.writeln(atLineStart ? '$pad[]' : '[]');
      return;
    }
    for (final item in value) {
      if (item is Map && item.isNotEmpty) {
        out.write('$pad- ');
        _emit(out, item, indent + 1, atLineStart: false);
      } else if (item is List && item.isNotEmpty) {
        out.writeln('$pad-');
        _emit(out, item, indent + 1, atLineStart: true);
      } else if (item is Map) {
        out.writeln('$pad- {}');
      } else if (item is List) {
        out.writeln('$pad- []');
      } else {
        out.writeln('$pad- ${_scalar(item)}');
      }
    }
  } else {
    out.writeln('$pad${_scalar(value)}');
  }
}
