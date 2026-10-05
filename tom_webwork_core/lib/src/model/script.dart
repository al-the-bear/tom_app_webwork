import '../ops/section_refs.dart';
import '../serialize/plain_text_emitter.dart';
import '../serialize/section_projection.dart';
import '../serialize/serialized_block.dart';
import 'document.dart';
import 'mutation.dart';
import 'rich_text.dart' show WebworkEmbedResolver;
import 'section.dart';

/// The C9 `script` body (D33 §2): `content: {language, source}`, where
/// `source` is the one designated block-scalar key of the format spec's §3.4
/// rule 4.
class WebworkScript {
  /// Source language; `dart` is the only value wave 1 defines.
  final String language;

  /// The script source, verbatim.
  final String source;

  const WebworkScript({this.language = defaultLanguage, required this.source});

  static const String defaultLanguage = 'dart';
}

/// The D33 §2.4 ingest normalization of a script `source` — the one function
/// every writer runs a source through before it reaches the model.
///
/// 1. `\r\n` and a lone `\r` become `\n`;
/// 2. each tab in a line's **leading** whitespace becomes two spaces (a tab
///    after the first non-whitespace character is content and is kept);
/// 3. trailing spaces and tabs are stripped from every line;
/// 4. trailing newlines collapse to at most one.
///
/// A source with no non-whitespace character normalizes to `''`, which is the
/// value §2.3 rule 4 emits for it — so the model holds what the file holds.
///
/// Idempotent, and applied on **write only**: a reader takes whatever string
/// the fragment decodes to (§2.3 rule 5), so a hand-written file is never
/// altered by being opened — only by being saved.
///
/// Why every writer and not only the codec: the canonical literal block
/// scalar of §2.3 can only represent a normalized string (YAML folds `\r`,
/// forbids tabs in indentation and needs `|+` for two trailing newlines), and
/// a model that held anything else would be a document whose in-memory state
/// differs from what its next save writes.
String webworkNormalizeScriptSource(String source) {
  if (source.isEmpty) return source;
  final lines = source
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n');
  for (var i = 0; i < lines.length; i++) {
    lines[i] = _normalizeLine(lines[i]);
  }
  var out = lines.join('\n');
  if (out.trim().isEmpty) return '';
  var end = out.length;
  while (end > 1 &&
      out.codeUnitAt(end - 1) == 0x0A &&
      out.codeUnitAt(end - 2) == 0x0A) {
    end--;
  }
  if (end != out.length) out = out.substring(0, end);
  return out;
}

String _normalizeLine(String line) {
  var end = line.length;
  while (end > 0) {
    final c = line.codeUnitAt(end - 1);
    if (c != 0x20 && c != 0x09) break;
    end--;
  }
  if (end == 0) return '';
  var lead = 0;
  while (lead < end) {
    final c = line.codeUnitAt(lead);
    if (c != 0x20 && c != 0x09) break;
    lead++;
  }
  final indent = line.substring(0, lead);
  final body = line.substring(lead, end);
  return indent.contains('\t')
      ? '${indent.replaceAll('\t', '  ')}$body'
      : '$indent$body';
}

/// [content] with its `source` run through [webworkNormalizeScriptSource] —
/// for the writers that hold a `script` body as a map rather than as a
/// [WebworkScript]. Anything that is not a string `source` is left alone.
Map<String, Object?> webworkNormalizeScriptContent(
    Map<String, Object?> content) {
  final source = content['source'];
  if (source is! String) return content;
  final normalized = webworkNormalizeScriptSource(source);
  if (identical(normalized, source) || normalized == source) return content;
  return {...content, 'source': normalized};
}

/// Codec between [WebworkScript] and the C9 `script` `content` map, plus the
/// type's D5 §7 projection.
class WebworkScriptCodec {
  const WebworkScriptCodec();

  WebworkScript scriptFromContent(Map<String, Object?> content) => WebworkScript(
        language:
            (content['language'] as String?) ?? WebworkScript.defaultLanguage,
        source: (content['source'] as String?) ?? '',
      );

  WebworkScript scriptFromSection(WebworkSection section) {
    if (section.type != WebworkSectionType.script) {
      throw StateError(
          'Section ${section.id} is ${section.type.name}, not script');
    }
    return scriptFromContent(section.content);
  }

  /// The `content` map for [script]; the source is normalized (§2.4) on the
  /// way in, which is what makes every writer built on this codec — the
  /// editor, D5 extraction, inlining, the D32 view — normalize without
  /// knowing it has to.
  Map<String, Object?> contentFromScript(WebworkScript script) => {
        'language': script.language,
        'source': webworkNormalizeScriptSource(script.source),
      };

  /// Replaces [section]'s body with [script]'s, through the D2 §2.3 mutation
  /// API. Returns the inverse, or null when the body was already this.
  WebworkSectionEdit? storeScriptInSection(
    WebworkSection section,
    WebworkScript script, {
    String label = 'Edit script',
  }) {
    if (section.type != WebworkSectionType.script) {
      throw StateError(
          'Section ${section.id} is ${section.type.name}, not script');
    }
    return webworkWriteContent(section, contentFromScript(script),
        label: label);
  }

  /// The D5 §7 projection: **a fenced code region**, rendered as code and
  /// never as executable, with every D33 §6.3 embed marker **placed at its
  /// line**.
  ///
  /// The visitor is pure and no export path runs a script — which is why the
  /// projection is a [WebworkCodeBlock] and not, say, "the script's output".
  /// A Markdown fence in the plain-text flavor; `<pre><code
  /// class="language-dart">` in HTML, hence in PDF and print.
  ///
  /// A marker splits the fence: the code before it is one region, the marker
  /// is a [WebworkEmbedBlock] standing where the line stood — the visitor
  /// expands it there (D5 §7's walk order) — and the code after it is the
  /// next region. The marker line itself is not code: it was the place of the
  /// extraction, and the section it names reads there as it did before (D33
  /// §6.3). [children] are the script's slots, the authority for resolution:
  /// a marker no slot matches is the D5 §3.3 placeholder at its line, resolved
  /// never, and an embedded slot no marker places — it has no line — is the
  /// placeholder **after** the source, in slot order (woneqr49). A region left
  /// empty by a marker on the first or the last line is not emitted. The
  /// marker's own indentation is code indentation, not list depth, and does
  /// not indent the section it places.
  ///
  /// [resolve], when given, names the section a marker points at, and the
  /// embed then carries its headline — all it contributes before the visitor
  /// expands it.
  List<WebworkSerializedBlock> project(
    WebworkScript script, {
    List<WebworkChild> children = const [],
    WebworkEmbedResolver? resolve,
  }) {
    final markers = webworkScriptMarkers(script.source);
    if (markers.isEmpty) {
      return [
        WebworkCodeBlock(language: script.language, source: script.source),
      ];
    }
    final mismatch = webworkScriptEmbedMismatchesOf(script.source, children);
    final unmatched = {for (final m in mismatch.unmatchedMarkers) m.line};
    final lines = script.source.split('\n');
    final out = <WebworkSerializedBlock>[];
    var start = 0;
    void region(int end) {
      if (end <= start) return;
      final source = lines.sublist(start, end).join('\n');
      // The one empty string a terminating newline leaves is no region.
      if (source.isEmpty) return;
      out.add(WebworkCodeBlock(language: script.language, source: source));
    }

    for (final marker in markers) {
      region(marker.line - 1);
      start = marker.line;
      final ref = webworkScriptMarkerRef(marker);
      if (ref == null || unmatched.contains(marker.line)) {
        out.add(WebworkMarkerBlock(
          WebworkMarkerKind.unresolvedReference,
          '[${webworkScriptUnmatchedMarkerLabel(marker.ref)}]',
          ref: ref,
        ));
        continue;
      }
      final target = resolve?.call(ref);
      out.add(WebworkEmbedBlock(
        ref: ref,
        sectionId: target?.id ?? '',
        headline: target?.headline ?? '',
        blocks: const [],
      ));
    }
    region(lines.length);
    for (final slot in mismatch.unmarkedSlots) {
      out.add(WebworkMarkerBlock(
        WebworkMarkerKind.unresolvedReference,
        '[${webworkScriptUnmarkedSlotLabel(slot.ref)}]',
        ref: slot.ref,
      ));
    }
    return out;
  }

  /// [project] over a `script` section — the [WebworkSectionProjection] the §7
  /// registry binds. The section's slots are the markers' authority, and a
  /// marker's target is named through the context's own document and
  /// resolver, as the visitor would name it.
  List<WebworkSerializedBlock> projectBody(WebworkProjectionContext context) =>
      project(
        scriptFromSection(context.section),
        children: context.section.children,
        resolve: (ref) =>
            context.document.resolveRef(ref, resolver: context.resolver),
      );

  /// The plain-text flavor of [project] — derived, never written twice.
  List<String> plainTextLines(WebworkScript script) =>
      const WebworkPlainTextEmitter().emit(project(script));
}
