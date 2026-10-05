import '../serialize/plain_text_emitter.dart';
import '../serialize/section_projection.dart';
import '../serialize/serialized_block.dart';
import 'asset.dart';
import 'ref.dart';
import 'rich_text_sets.dart';
import 'section.dart';
import 'web_embed.dart';
import '../yaml/section_codec.dart' show webworkDeepEquals;

/// Rich-text content schema identifier stored in `content.format` (§5.3): the
/// body of a `text` section is the `appflowy_editor` document JSON,
/// YAML-encoded on save.
const String webworkDocFormat = 'appflowy-doc/1';

/// Names the section a reference points at, or null when it does not resolve
/// — what lets a projection give an embed its headline (D6 §5).
typedef WebworkEmbedResolver = WebworkSection? Function(WebworkRef ref);

/// The reference a `webwork_embed` block's stored `ref` holds, or null when it
/// holds none: absent, not a string, or not a §4.1 reference (D6 §3.1
/// validation — such a node renders as the D5 §3.3 placeholder).
WebworkRef? webworkEmbedRef(Object? raw) {
  if (raw is! String || raw.isEmpty) return null;
  try {
    final ref = WebworkRef.parse(raw);
    return ref.sectionId.isEmpty ? null : ref;
  } on FormatException {
    return null;
  }
}

/// The placeholder text of an embed whose stored `ref` is [raw] and is not a
/// reference (D5 §3.3: the marker and the raw ref string).
String webworkInvalidEmbedLabel(Object? raw) => raw == null
    ? '[webwork-embed without a reference]'
    : '[webwork-embed with an invalid reference: $raw]';

/// [blocks] — a `text` body's `content.blocks` — as the write path stores it
/// (D6 §2.3, §3.1, seam S20). Returns a fresh structure; [blocks] is not
/// touched.
///
/// Three rules, applied on every write of an editor body and nowhere else:
///
/// * **Every delta is normalized** ([webworkNormalizeDelta]): adjacent runs
///   with identical attributes merge, and empty runs go. Without it a body
///   edited one character at a time stores a run per keystroke.
/// * **An embed carries no children.** Nesting comes from the referenced
///   section's own content; nodes stored under a `webwork_embed` block are not
///   part of the body, and the write drops them.
/// * **A `web_embed` fragment is sanitized** (D29 §9.3, "on store"): a valid
///   `html` block's `html` is replaced by [webworkSanitizeEmbedHtml]'s output
///   against [embedHosts]. An invalid block is kept exactly as it was, like
///   any content this build cannot use; [onSanitized] hears each report that
///   removed something, for the author's sanitization report.
///
/// Everything else — an unknown block, an unknown attribute, a key this build
/// does not read — is kept as it was (§2.2, §2.3).
List<Object?> webworkNormalizeTextBlocks(
  List<Object?> blocks, {
  Iterable<String> embedHosts = webworkDefaultEmbedHosts,
  void Function(WebworkSanitizationReport report)? onSanitized,
}) =>
    [
      for (final block in blocks)
        _normalizeBlock(block, embedHosts, onSanitized),
    ];

Object? _normalizeBlock(
  Object? block,
  Iterable<String> embedHosts,
  void Function(WebworkSanitizationReport report)? onSanitized,
) {
  if (block is! Map) return block;
  final out = <String, Object?>{
    for (final entry in block.entries) '${entry.key}': entry.value,
  };
  for (final key in const ['data', 'attributes']) {
    final data = out[key];
    if (data is Map && data['delta'] is List) {
      out[key] = <String, Object?>{
        for (final entry in data.entries) '${entry.key}': entry.value,
        'delta': webworkNormalizeDelta(data['delta'] as List),
      };
    }
    final current = out[key];
    if (out['type'] == WebworkBlockType.webEmbed.wire && current is Map) {
      final stored =
          webworkSanitizeWebEmbedForStore(current, embedHosts: embedHosts);
      if (stored != null) {
        out[key] = stored.attributes;
        if (!stored.report.isClean) onSanitized?.call(stored.report);
      }
    }
  }
  if (out['type'] == webworkEmbedBlockType) {
    out.remove('children');
  } else if (out['children'] is List) {
    out['children'] = webworkNormalizeTextBlocks(
      out['children'] as List,
      embedHosts: embedHosts,
      onSanitized: onSanitized,
    );
  }
  return out;
}

/// A stored delta with adjacent identically-attributed text runs merged and
/// empty text runs dropped — through the projection's one merge function
/// ([webworkMergeAdjacentRuns], seam S20).
///
/// "Identically attributed" is the **stored** attributes compared whole,
/// unknown ones included, so a merge never loses or invents an attribute
/// (§2.3: unknown inline attributes are preserved verbatim). An absent and an
/// empty `attributes` are the same marks. An operation that is not a plain
/// text insert — an embedded object, a key this build does not read — is kept
/// as it is and never merged across.
List<Object?> webworkNormalizeDelta(List<Object?> delta) =>
    webworkMergeAdjacentRuns<Object?>(
      delta,
      textOf: (op) => op is Map &&
              op['insert'] is String &&
              op.keys.every((k) => k == 'insert' || k == 'attributes')
          ? op['insert'] as String
          : null,
      same: (a, b) => _sameAttributes(
        (a as Map)['attributes'],
        (b as Map)['attributes'],
      ),
      withText: (op, text) => <String, Object?>{
        for (final entry in (op as Map).entries) '${entry.key}': entry.value,
        'insert': text,
      },
    );

bool _sameAttributes(Object? a, Object? b) {
  bool none(Object? x) => x == null || (x is Map && x.isEmpty);
  if (none(a) || none(b)) return none(a) && none(b);
  return webworkDeepEquals(a, b);
}

typedef _ProjectionInputs = ({
  WebworkEmbedResolver? resolve,
  Iterable<String> embedHosts,
  void Function(String message) warn,
});

/// The C1 `text` body's **projection** into the D5 §7 IR — the type's own
/// rendering, and the only one.
///
/// This reads the stored `content.blocks` tree directly rather than going
/// through the editor's in-memory `Document`. That is not a shortcut: the
/// stored tree is the normative body (format spec §5.3), and `tom_webwork_core`
/// is plain Dart and must not depend on `tom_webwork_documents` — whose codec
/// exists only to bridge to the editor widget. A projection that needed the
/// widget package could not be used by a headless export, which is exactly the
/// path §7 is for.
///
/// Unknown block types degrade to a paragraph of their delta text rather than
/// disappearing: a body written by a newer build must still print.
class WebworkRichTextCodec {
  const WebworkRichTextCodec();

  /// The blocks of a `text` section body, in document order.
  ///
  /// An embed is projected as a [WebworkEmbedBlock] marking where it sits and
  /// what it points at; expanding it is the D5 §7 visitor's job. [resolve],
  /// when given, names the section a reference points at, and the embed then
  /// carries that section's **headline** — which is all an embed contributes
  /// to the D6 §5 plain-text projection and to search: the section indexes
  /// itself.
  ///
  /// A `web_embed` block is sanitized here again against [embedHosts] (D29
  /// §9.3, "on render"); [warn] hears what that pass removed and why a block
  /// was not shown.
  List<WebworkSerializedBlock> project(
    Map<String, Object?> content, {
    WebworkEmbedResolver? resolve,
    Iterable<String> embedHosts = webworkDefaultEmbedHosts,
    void Function(String message)? warn,
  }) {
    final blocks = content['blocks'];
    if (blocks is! List) return const [];
    final out = <WebworkSerializedBlock>[];
    _projectNodes(blocks, 0, out, (
      resolve: resolve,
      embedHosts: embedHosts,
      warn: warn ?? _ignore,
    ));
    return out;
  }

  static void _ignore(String message) {}

  /// [project] over a `text` section — the [WebworkSectionProjection] the §7
  /// registry binds.
  List<WebworkSerializedBlock> projectBody(WebworkProjectionContext context) {
    final section = context.section;
    if (section.type != WebworkSectionType.text) {
      throw StateError('Section ${section.id} is ${section.type.name}, not text');
    }
    return project(
      section.content,
      embedHosts: context.embedHosts,
      warn: context.warn,
    );
  }

  /// The plain-text flavor of [project] — derived, never written twice.
  ///
  /// The **reader's** flavor: headings keep their `#`, bold keeps its `**`,
  /// because this is what a print, an export or a copy-with-formatting
  /// renders. For the words alone, use [textLines].
  ///
  /// An embed contributes its section's headline alone (D6 §5), which needs
  /// [resolve]; without one it contributes nothing.
  List<String> plainTextLines(
    Map<String, Object?> content, {
    WebworkEmbedResolver? resolve,
  }) =>
      const WebworkPlainTextEmitter().emit(project(content, resolve: resolve));

  /// The **undecorated** text of each block, in order.
  ///
  /// The other emitter over the same walk (see [webworkSerializedBlockText]).
  /// The D2 §5.2 search index wants the words and not the markup — searching
  /// for `bold` must not depend on whether it was written bold — and so does a
  /// script asking a block what it says. Both hand-walked the stored block tree
  /// before this, which made three flattenings of one body.
  ///
  /// An embed contributes its section's headline alone (D6 §5), as in
  /// [plainTextLines].
  List<String> textLines(
    Map<String, Object?> content, {
    WebworkEmbedResolver? resolve,
  }) =>
      [
        for (final block in project(content, resolve: resolve))
          webworkSerializedBlockText(block),
      ];

  void _projectNodes(
    List<Object?> nodes,
    int indent,
    List<WebworkSerializedBlock> out,
    _ProjectionInputs inputs,
  ) {
    for (final node in nodes) {
      if (node is! Map) continue;
      _projectNode(node, indent, out, inputs);
    }
  }

  void _projectNode(
    Map<Object?, Object?> node,
    int indent,
    List<WebworkSerializedBlock> out,
    _ProjectionInputs inputs,
  ) {
    final resolve = inputs.resolve;
    final type = node['type'];
    final attributes = node['data'] is Map
        ? (node['data'] as Map)
        : (node['attributes'] is Map
            ? (node['attributes'] as Map)
            : const <Object?, Object?>{});
    final runs = _runs(attributes['delta']);
    final text = webworkSpanText(runs);

    // Total over the block set: a block added to D6 §2.2 has no arm here, and
    // that does not compile. A name outside the set is the `null` arm.
    switch (WebworkBlockType.tryParse(type)) {
      case WebworkBlockType.paragraph:
        if (text.isNotEmpty) {
          out.add(WebworkParagraphBlock.rich(runs, indent: indent));
        }
      case WebworkBlockType.heading:
        // Local level: the section headline is 1, so a document-level `h1`
        // inside the body is a level-2 heading of the section.
        final level = (attributes['level'] as num?)?.toInt() ?? 1;
        out.add(WebworkHeadingBlock.rich(level + 1, runs));
      case WebworkBlockType.bulletedList:
        out.add(WebworkListItemBlock.rich(runs, indent: indent));
      case WebworkBlockType.numberedList:
        out.add(WebworkListItemBlock.rich(runs, indent: indent, ordered: true));
      case WebworkBlockType.todoList:
        out.add(WebworkListItemBlock.rich(
          runs,
          indent: indent,
          checked: attributes['checked'] == true,
        ));
      case WebworkBlockType.quote:
        out.add(WebworkParagraphBlock.rich(runs, indent: indent, quote: true));
      case WebworkBlockType.code:
        // Deliberately **not** rich: a code block's content is literal, and an
        // emitter that put a `<strong>` inside a `<pre>` would be rendering a
        // mark the reader has to assume is part of the code.
        out.add(WebworkCodeBlock(
          language: (attributes['language'] as String?) ?? '',
          source: text,
        ));
      case WebworkBlockType.divider:
        out.add(const WebworkDividerBlock());
      case WebworkBlockType.pageBreak:
        out.add(const WebworkPageBreakBlock());
      case WebworkBlockType.table:
        // A §2.2 table is a grid of cell nodes held as *children*.
        out.add(_table(node, attributes));
        // Explicitly **not** walked below: the cells are the table.
        return;
      case WebworkBlockType.image:
        // D21 §2.2: a node breaking the one-of rule is shown as the placeholder
        // with its raw attributes, never dropped. The IR carries the
        // *reference* and never the bytes: rasterizing, or inlining, is the
        // exporter's decision (D5 §7).
        final problem = webworkImageBlockProblem(attributes);
        if (problem != null) {
          final raw = {
            for (final e in attributes.entries)
              if (e.key != 'delta') '${e.key}': e.value,
          };
          out.add(WebworkMarkerBlock(
            WebworkMarkerKind.invalidImage,
            '[image not shown: $problem — attributes kept: $raw]',
          ));
          return;
        }
        out.add(WebworkImageBlock(
          url: attributes['url'] as String?,
          assetId: attributes['asset'] as String?,
          kind: WebworkAssetKind.tryParse(attributes['kind'])!,
          alt: (attributes['alt'] as String?) ?? '',
        ));
      case WebworkBlockType.webEmbed:
        // D29 §9.2: a block failing validation is kept as stored and shown as
        // the marker. A valid one is sanitized again here — the render half
        // of §9.3 — and what a target does with it is the visitor's call
        // (§9.4), not this projection's.
        final problem = webworkWebEmbedBlockProblem(attributes,
            embedHosts: inputs.embedHosts);
        if (problem != null) {
          inputs.warn('A web embed is not shown: $problem.');
          out.add(WebworkMarkerBlock(
            WebworkMarkerKind.invalidWebEmbed,
            webworkInvalidWebEmbedLabel(problem),
          ));
        } else {
          final caption = attributes[webworkWebEmbedCaptionKey];
          final embed = WebworkWebEmbedBlock.sanitize(
            mode: WebworkWebEmbedMode.tryParse(
                attributes[webworkWebEmbedModeKey])!,
            html: attributes[webworkWebEmbedHtmlKey] as String?,
            src: attributes[webworkWebEmbedSrcKey] as String?,
            caption: caption is String ? caption : '',
            embedHosts: inputs.embedHosts,
            indent: indent,
          );
          if (!embed.report.isClean) {
            inputs.warn('A web embed was sanitized again when rendered: '
                '${embed.report.messages.join('; ')}.');
          }
          out.add(embed);
        }
      case WebworkBlockType.embed:
        // The projection marks *where* the embed sits and *what* it points at;
        // expanding it is the visitor's job, because only the visitor knows
        // the §6 host level, the depth budget, and the ancestor path.
        //
        // A `ref` that is missing or not a §4.1 reference is the D5 §3.3
        // placeholder (D6 §3.1 validation), carrying what was stored — never
        // an exception out of a projection every reader of the body runs.
        final ref = webworkEmbedRef(attributes[webworkEmbedRefKey]);
        if (ref == null) {
          out.add(WebworkMarkerBlock(
            WebworkMarkerKind.unresolvedReference,
            webworkInvalidEmbedLabel(attributes[webworkEmbedRefKey]),
          ));
        } else {
          final target = resolve?.call(ref);
          out.add(WebworkEmbedBlock(
            ref: ref,
            sectionId: target?.id ?? '',
            headline: target?.headline ?? '',
            blocks: const [],
            indent: indent,
          ));
        }
        // §3.1: an embed carries no editor children. Nesting comes from the
        // referenced section's own content, never from nodes stored under the
        // block, so anything stored there is not part of the body.
        return;
      case null:
        // Outside the set. It degrades to its text and does not disappear: a
        // body written by a newer build must still print.
        if (text.isNotEmpty) {
          out.add(WebworkParagraphBlock.rich(runs, indent: indent));
        }
    }

    final children = node['children'];
    if (children is List && children.isNotEmpty) {
      _projectNodes(children, indent + 1, out, inputs);
    }
  }

  /// A §2.2 `table` node as a [WebworkTableBlock].
  ///
  /// Cells are the node's children, placed by `rowPosition`/`colPosition` when
  /// the body carries them and in document order when it does not — the editor
  /// writes the positions, a hand-written body may not, and a table that lost
  /// its shape because one attribute was missing would be worse than one laid
  /// out in reading order.
  ///
  /// Cells keep their inline runs, so a bold word or a link in a cell reaches
  /// both flavors as it does from a paragraph.
  static WebworkTableBlock _table(
    Map<Object?, Object?> node,
    Map<Object?, Object?> attributes,
  ) {
    final children = node['children'];
    final cells = <Map<Object?, Object?>>[
      for (final child in children is List ? children : const [])
        if (child is Map<Object?, Object?>) child,
    ];
    if (cells.isEmpty) return const WebworkTableBlock([]);

    final columns = (attributes['colsLen'] as num?)?.toInt() ?? 0;
    final positioned = cells.every((cell) =>
        _position(cell, 'rowPosition') != null &&
        _position(cell, 'colPosition') != null);

    final grid = <int, Map<int, List<WebworkInlineSpan>>>{};
    for (var index = 0; index < cells.length; index++) {
      final cell = cells[index];
      final row = positioned
          ? _position(cell, 'rowPosition')!
          : (columns > 0 ? index ~/ columns : 0);
      final column = positioned
          ? _position(cell, 'colPosition')!
          : (columns > 0 ? index % columns : index);
      (grid[row] ??= {})[column] = _cellRuns(cell);
    }

    final rows = grid.keys.toList()..sort();
    final width = grid.values
        .expand((row) => row.keys)
        .fold<int>(0, (a, b) => b + 1 > a ? b + 1 : a);
    return WebworkTableBlock.rich([
      for (final row in rows)
        [
          for (var column = 0; column < width; column++)
            grid[row]![column] ?? const <WebworkInlineSpan>[],
        ],
    ]);
  }

  static int? _position(Map<Object?, Object?> cell, String key) {
    final data = cell['data'];
    final value = data is Map ? data[key] : null;
    return value is num ? value.toInt() : null;
  }

  /// One cell's runs: its own delta plus every descendant's, in order.
  ///
  /// A cell in the editor's dialect holds paragraph children rather than a
  /// delta of its own, so reading only the cell's `delta` would render an empty
  /// grid. Blocks inside one cell are joined by an unstyled space: a cell is
  /// one line in both flavors, and the space belongs to neither neighbour's
  /// formatting.
  static List<WebworkInlineSpan> _cellRuns(Map<Object?, Object?> cell) {
    final runs = <WebworkInlineSpan>[];
    void walk(Object? node) {
      if (node is Map) {
        final data = node['data'];
        if (data is Map) {
          final own = _runs(data['delta']);
          if (own.isNotEmpty) {
            if (runs.isNotEmpty) runs.add(const WebworkInlineSpan(' '));
            runs.addAll(own);
          }
        }
        walk(node['children']);
      } else if (node is List) {
        for (final item in node) {
          walk(item);
        }
      }
    }

    walk(cell);
    return runs;
  }

  /// A delta's text runs, **with their D6 §2.3 attributes**.
  ///
  /// This used to concatenate into one string, which is where inline formatting
  /// was lost: the IR never saw it, so no flavor could render it and "copy with
  /// formatting" copied structure only.
  ///
  /// Non-string inserts (embeds, mentions) contribute nothing — they are blocks
  /// in their own right or, in wave 1, not yet modelled. Adjacent identically
  /// marked runs merge (seam S20), because a body edited one character at a
  /// time otherwise acquires a run per keystroke and every flavor emits a tag
  /// per run.
  static List<WebworkInlineSpan> _runs(Object? delta) {
    if (delta is! List) return const [];
    final runs = <WebworkInlineSpan>[];
    for (final op in delta) {
      if (op is! Map || op['insert'] is! String) continue;
      runs.add(_span(op['insert'] as String, op['attributes']));
    }
    return webworkMergeSpans(runs);
  }

  /// One run, reading exactly the §2.3 attribute names.
  ///
  /// Everything else the body carries goes to [WebworkInlineSpan.extra] rather
  /// than being dropped: §2.3 says unknown inline attributes are preserved
  /// verbatim, and a run this build cannot render is still one a later build
  /// can.
  static WebworkInlineSpan _span(String text, Object? attributes) {
    if (attributes is! Map) return WebworkInlineSpan(text);
    bool flag(WebworkDeltaAttribute key) => attributes[key.wire] == true;
    String? string(WebworkDeltaAttribute key) {
      final value = attributes[key.wire];
      return value is String && value.isNotEmpty ? value : null;
    }

    final extra = <String, Object?>{
      for (final entry in attributes.entries)
        if (WebworkDeltaAttribute.tryParse('${entry.key}') == null)
          '${entry.key}': entry.value,
    };

    return WebworkInlineSpan(
      text,
      bold: flag(WebworkDeltaAttribute.bold),
      italic: flag(WebworkDeltaAttribute.italic),
      underline: flag(WebworkDeltaAttribute.underline),
      strikethrough: flag(WebworkDeltaAttribute.strikethrough),
      code: flag(WebworkDeltaAttribute.code),
      href: string(WebworkDeltaAttribute.href),
      fontColor: string(WebworkDeltaAttribute.fontColor),
      bgColor: string(WebworkDeltaAttribute.bgColor),
      extra: extra,
    );
  }
}
