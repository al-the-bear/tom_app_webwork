/// D5 §3.2 — referencing an existing part: pure transclusion.
///
/// Nothing moves. The host gains a reference to a section that already
/// exists, in this document or another, and a reference that would make a
/// section transitively embed itself is refused before it is written.
library;

import 'package:tom_core_formula/tom_core_formula.dart';
import '../model/rich_text_sets.dart';
import '../model/ref.dart';
import '../model/ref_resolver.dart';
import '../model/rich_text.dart';
import '../model/script.dart';
import '../model/section.dart';
import '../model/sheet.dart';
import '../model/document.dart';
import '../model/locator.dart';
import '../model/password_exclusion.dart';
import 'section_refs.dart';

/// Which rule refused a reference.
enum WebworkReferenceRefusal {
  /// A password section holds no references.
  passwordHost,

  /// The reference names a document on another storage backend than the
  /// holder's (D3 §2.2). [WebworkReferenceRefused.crossBackend] says which.
  crossBackend,

  /// The target cannot be read, so it cannot be checked for a cycle.
  unresolved,

  /// The reference would make a section embed itself.
  cycle,

  /// The sheet cell it was to be placed in is not empty.
  cellOccupied,
}

/// Raised when a reference is refused. Nothing has been written.
class WebworkReferenceRefused implements Exception {
  /// The rule that refused it — what a caller branches on.
  final WebworkReferenceRefusal kind;

  /// The reason, in a sentence a person can act on.
  final String reason;

  /// The cycle the reference would close, host first, as section headlines
  /// (ids where a section has none). Empty for any other refusal.
  final List<String> cycle;

  /// The crossing, for [WebworkReferenceRefusal.crossBackend].
  final WebworkCrossBackendReference? crossBackend;

  const WebworkReferenceRefused(
    this.kind,
    this.reason, {
    this.cycle = const [],
    this.crossBackend,
  });

  /// The D3 §2.2 refusal of a reference that leaves its holder's backend.
  WebworkReferenceRefused.crossingBackend(WebworkCrossBackendReference crossing)
      : this(
          WebworkReferenceRefusal.crossBackend,
          crossing.message,
          crossBackend: crossing,
        );

  @override
  String toString() => 'WebworkReferenceRefused(${kind.name}): $reason';
}

/// Refuses [ref], to be held by a section of [holder], when its locator names
/// another storage backend (D3 §2.2). [holderLocator] is where [holder] is
/// loaded; when null it is asked of [resolver], and a holder neither can place
/// is not checked — it has no backend to compare against.
///
/// The one check every authoring path runs: [webworkInsertReference], the
/// section picker, and a script's DOM insert.
void webworkCheckReferenceBackend({
  required WebworkDocument holder,
  required WebworkRef ref,
  String? holderLocator,
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
}) {
  final written = ref.documentLocator;
  if (written == null) return;
  final base = holderLocator ?? resolver.locatorOf(holder);
  if (base == null) return;
  final crossing =
      webworkCrossBackendReference(holder: base, written: written);
  if (crossing != null) {
    throw WebworkReferenceRefused.crossingBackend(crossing);
  }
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
/// A reference whose locator names another storage backend than [host]'s
/// document is refused first (D3 §2.2, [webworkCheckReferenceBackend]);
/// [holderLocator] says where that document is loaded when [resolver] cannot.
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
  String? holderLocator,
  String label = 'Insert reference',
}) {
  final document = host.document;
  if (document == null) {
    throw StateError('Section ${host.id} has no document');
  }
  if (webworkWithholdsPasswordContent(host)) {
    throw const WebworkReferenceRefused(
      WebworkReferenceRefusal.passwordHost,
      'a password section holds no references.',
    );
  }
  // Before resolution: a reference across backends never resolves, and
  // "does not resolve" would send the user to open a document that opening
  // cannot help.
  webworkCheckReferenceBackend(
    holder: document,
    ref: ref,
    holderLocator: holderLocator,
    resolver: resolver,
  );
  final target = document.resolveRef(ref, resolver: resolver);
  if (target == null) {
    throw WebworkReferenceRefused(
      WebworkReferenceRefusal.unresolved,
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
      WebworkReferenceRefusal.cycle,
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
            WebworkReferenceRefusal.cellOccupied,
            'cell ${cell.encode()} is not empty. Clear it first, or choose '
            'another cell.',
          );
        }
        sheet.cells[cell] = FormulaCell.embedded(ref);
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
