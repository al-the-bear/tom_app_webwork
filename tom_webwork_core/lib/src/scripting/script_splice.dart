/// D33 §6.3 — splicing: what a script compiles as, once the sections extracted
/// out of it are put back in place.
///
/// Extraction must not change what a script does. A marker whose target is a
/// `script` section is replaced by that section's source, recursively and
/// re-indented to the marker's own indentation. A marker whose target is any
/// other type is documentation: it stays a comment and contributes nothing.
library;

import '../model/ref.dart';
import '../model/ref_resolver.dart';
import '../model/section.dart';
import '../ops/section_refs.dart';

/// Where one line of a spliced source came from.
class WebworkSplicedLine {
  /// The section that holds the line.
  final String sectionId;

  /// Its 1-based line in that section's own source.
  final int line;

  const WebworkSplicedLine(this.sectionId, this.line);

  @override
  bool operator ==(Object other) =>
      other is WebworkSplicedLine &&
      other.sectionId == sectionId &&
      other.line == line;

  @override
  int get hashCode => Object.hash(sectionId, line);

  @override
  String toString() => '$sectionId:$line';
}

/// A script's source with its embedded script sections in place, and the map
/// from every line of it back to the section the author wrote it in.
class WebworkSplicedScript {
  final String source;

  /// One entry per line of [source], in order.
  final List<WebworkSplicedLine> _lineMap;

  const WebworkSplicedScript(this.source, this._lineMap);

  /// Where the 1-based [line] of [source] was written, or null when [source]
  /// has no such line.
  WebworkSplicedLine? origin(int line) =>
      line < 1 || line > _lineMap.length ? null : _lineMap[line - 1];
}

/// Raised when a source cannot be spliced. The run must not start.
class WebworkScriptSpliceRefused implements Exception {
  final String reason;

  /// The cycle, as section headlines (ids where there is none), when that is
  /// the reason.
  final List<String> cycle;

  const WebworkScriptSpliceRefused(this.reason, {this.cycle = const []});

  @override
  String toString() => 'WebworkScriptSpliceRefused: $reason';
}

/// The nesting limit splicing shares with rendering (D5 §6).
///
/// Counted as rendering counts it: the section being run is depth 0, the
/// sections its markers name depth 1, and depth 8 is the deepest that is
/// spliced — the deepest a frame draws before it collapses. A marker that
/// would reach depth 9 refuses the run.
const int webworkSpliceDepthLimit = 8;

/// [section]'s source, spliced.
WebworkSplicedScript webworkSpliceScript(
  WebworkSection section, {
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
}) {
  final lines = <String>[];
  final map = <WebworkSplicedLine>[];

  String name(WebworkSection s) => s.headline.isNotEmpty ? s.headline : s.id;

  void splice(
    WebworkSection current,
    String indent,
    List<WebworkSection> path,
  ) {
    final source = (current.content['source'] as String?) ?? '';
    final own = source.split('\n');
    for (var i = 0; i < own.length; i++) {
      final line = own[i];
      final match = webworkScriptEmbedMarker.firstMatch(line);
      WebworkSection? target;
      if (match != null) {
        try {
          target = current.document?.resolveRef(
            WebworkRef.parse(match.group(2)!),
            resolver: resolver,
          );
        } on FormatException {
          target = null;
        }
      }
      if (target == null || target.type != WebworkSectionType.script) {
        // A comment, a documentation embed, or a marker that resolves to
        // nothing: it compiles as the comment it is.
        lines.add(line.isEmpty ? '' : '$indent$line');
        map.add(WebworkSplicedLine(current.id, i + 1));
        continue;
      }
      if (path.any((s) => identical(s, target))) {
        final cycle = [...path.map(name), name(target)];
        throw WebworkScriptSpliceRefused(
          'the script embeds itself: ${cycle.join(' → ')}.',
          cycle: cycle,
        );
      }
      // [path] holds the run's own section, so the target would sit at depth
      // `path.length`.
      if (path.length > webworkSpliceDepthLimit) {
        throw WebworkScriptSpliceRefused(
          'the script embeds sections more than $webworkSpliceDepthLimit '
          'deep (at ${name(target)}), which is past the limit for embedded '
          'sections.',
        );
      }
      splice(target, '$indent${match!.group(1)}', [...path, target]);
    }
  }

  splice(section, '', [section]);
  return WebworkSplicedScript(lines.join('\n'), map);
}
