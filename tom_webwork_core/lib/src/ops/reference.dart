/// D5 §3.2 — referencing an existing part: pure transclusion.
///
/// Nothing moves. The host gains a reference to a section that already
/// exists, in this document or another, and a reference that would make a
/// section transitively embed itself is refused before it is written.
library;

import 'package:path/path.dart' as p;

import '../model/rich_text_sets.dart';
import '../model/ref.dart';
import '../model/ref_resolver.dart';
import '../model/rich_text.dart';
import '../model/script.dart';
import '../model/section.dart';
import '../model/sheet.dart';
import 'section_refs.dart';

/// Raised when a reference is refused. Nothing has been written.
class WebworkReferenceRefused implements Exception {
  final String reason;

  /// The cycle the reference would close, host first, as section headlines
  /// (ids where a section has none). Empty for any other refusal.
  final List<String> cycle;

  const WebworkReferenceRefused(this.reason, {this.cycle = const []});

  @override
  String toString() => 'WebworkReferenceRefused: $reason';
}

/// [to] as a locator **relative to** the document at [from] (format spec
/// §4.1), when both are paths in the same place; [to] unchanged otherwise.
///
/// A locator with a scheme is relative only to another of the same scheme and
/// authority — `github:owner/repo/a` cannot be written relative to a file on
/// disk, and an absolute locator is then the only true one.
String webworkRelativeLocator({required String from, required String to}) {
  final scheme = RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:');
  final fromScheme = scheme.firstMatch(from)?.group(0);
  final toScheme = scheme.firstMatch(to)?.group(0);
  if (fromScheme != toScheme) return to;
  final prefix = fromScheme ?? '';
  final fromPath = from.substring(prefix.length);
  final toPath = to.substring(prefix.length);
  if (prefix.isNotEmpty) {
    // Same scheme: relative only inside the same first two segments
    // (owner/repo), which is what makes the two the same container.
    final a = fromPath.split('/');
    final b = toPath.split('/');
    if (a.length < 3 || b.length < 3 || a[0] != b[0] || a[1] != b[1]) {
      return to;
    }
  }
  return p.posix.relative(toPath, from: p.posix.dirname(fromPath));
}

/// The locator [ref] names, as seen from the document at [base] — the inverse
/// of [webworkRelativeLocator].
///
/// A locator with a scheme (`github:…`, `mem:…`) or an absolute path is
/// already absolute and comes back unchanged; a relative one is joined to
/// [base]'s directory and normalized, inside [base]'s scheme. So the pair
/// round-trips: `webworkAbsoluteLocator(base: from, ref:
/// webworkRelativeLocator(from: from, to: to)) == to` for any two locators in
/// the same container.
String webworkAbsoluteLocator({required String base, required String ref}) {
  final scheme = RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:');
  if (scheme.hasMatch(ref) || ref.startsWith('/')) return ref;
  final prefix = scheme.firstMatch(base)?.group(0) ?? '';
  final basePath = base.substring(prefix.length);
  final joined = p.posix.join(p.posix.dirname(basePath), ref);
  return '$prefix${p.posix.normalize(joined)}';
}

/// The cycle adding [ref] to [host] would close, as the sections on it, host
/// first — or null when it would close none.
///
/// Follows every reference a section holds, in its slots and in its body, and
/// crosses into another document wherever [resolver] can see it. A document
/// that is not loaded cannot be followed, and is not.
List<WebworkSection>? webworkReferenceCycle({
  required WebworkSection host,
  required WebworkRef ref,
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
}) {
  final document = host.document;
  if (document == null) return null;
  final target = document.resolveRef(ref, resolver: resolver);
  if (target == null) return null;
  if (identical(target, host)) return [host, host];

  final seen = <WebworkSection>{};
  List<WebworkSection>? walk(WebworkSection section) {
    if (!seen.add(section)) return null;
    final owner = section.document;
    if (owner == null) return null;
    for (final next in webworkOutgoingRefs(section)) {
      final resolved = owner.resolveRef(next, resolver: resolver);
      if (resolved == null) continue;
      if (identical(resolved, host)) return [section, host];
      final rest = walk(resolved);
      if (rest != null) return [section, ...rest];
    }
    return null;
  }

  final path = walk(target);
  return path == null ? null : [host, ...path];
}

/// Inserts a reference to an existing section into [host].
///
/// The child slot is always written. An [embedded] reference in a positional
/// body is also placed **in the body**: [blockIndex] in a text host (appended
/// when null), [cell] in a sheet, [line] (1-based, inserted before it) in a
/// script. A sheet or a script given no position gets the slot alone.
///
/// One undo group.
void webworkInsertReference({
  required WebworkSection host,
  required WebworkRef ref,
  required String Function() newId,
  bool embedded = true,
  String? alias,
  int? childIndex,
  int? blockIndex,
  CellAddress? cell,
  int? line,
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  String label = 'Insert reference',
}) {
  final document = host.document;
  if (document == null) {
    throw StateError('Section ${host.id} has no document');
  }
  if (host.type == WebworkSectionType.password) {
    throw const WebworkReferenceRefused(
        'a password section holds no references.');
  }
  final target = document.resolveRef(ref, resolver: resolver);
  if (target == null) {
    throw WebworkReferenceRefused(
      'the reference ${ref.encode()} does not resolve. Open the document it '
      'names first: a target that cannot be read cannot be checked for a '
      'cycle.',
    );
  }
  final cycle = webworkReferenceCycle(host: host, ref: ref, resolver: resolver);
  if (cycle != null) {
    final names = [
      for (final section in cycle)
        section.headline.isNotEmpty ? section.headline : section.id,
    ];
    throw WebworkReferenceRefused(
      'the reference would make a section embed itself: '
      '${names.join(' → ')}.',
      cycle: names,
    );
  }

  Map<String, Object?>? content;
  if (embedded) {
    switch (host.type) {
      case WebworkSectionType.text:
        final blocks = [...(host.content['blocks'] as List? ?? const [])];
        final at = blockIndex == null || blockIndex > blocks.length
            ? blocks.length
            : (blockIndex < 0 ? 0 : blockIndex);
        blocks.insert(at, {
          'id': newId(),
          'type': webworkEmbedBlockType,
          'data': {webworkEmbedRefKey: ref.encode()},
        });
        content = {...host.content, 'format': webworkDocFormat, 'blocks': blocks};
      case WebworkSectionType.spreadsheet:
        if (cell == null) break;
        const codec = WebworkSheetCodec();
        final sheet = codec.sheetFromSection(host);
        if (sheet.cells.containsKey(cell)) {
          throw WebworkReferenceRefused(
            'cell ${cell.encode()} is not empty. Clear it first, or choose '
            'another cell.',
          );
        }
        sheet.cells[cell] = WebworkSheetCell.section(ref);
        content = {...host.content, ...codec.contentFromSheet(sheet)};
      case WebworkSectionType.script:
        if (line == null) break;
        const codec = WebworkScriptCodec();
        final script = codec.scriptFromSection(host);
        final lines = script.source.split('\n');
        final at = (line - 1).clamp(0, lines.length);
        final indent = at < lines.length
            ? lines[at].substring(
                0, lines[at].length - lines[at].trimLeft().length)
            : '';
        lines.insert(at, webworkScriptEmbedMarkerLine(ref, indent: indent));
        content = {
          ...host.content,
          ...codec.contentFromScript(WebworkScript(
            language: script.language,
            source: lines.join('\n'),
          )),
        };
      default:
        break;
    }
  }

  document.runGroup(label, () {
    if (content != null) {
      document.updateContent(host.id, content, label: label);
    }
    document.insertChild(
      host.id,
      childIndex,
      ref,
      embedded: embedded,
      alias: alias,
      label: label,
    );
  });
}
