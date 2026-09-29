import '../serialize/plain_text_emitter.dart';
import '../serialize/section_projection.dart';
import '../serialize/serialized_block.dart';
import 'ref.dart';
import 'section.dart';

/// Rich-text content schema identifier stored in `content.format` (§5.3): the
/// body of a `text` section is the `appflowy_editor` document JSON,
/// YAML-encoded on save.
const String webworkDocFormat = 'appflowy-doc/1';

/// Node type of the custom `webwork-embed` block (D6 §2.2) — a `$ref` to
/// another section, expanded in place by the §7 visitor.
const String webworkEmbedBlockType = 'webwork_embed';

/// Attribute of [webworkEmbedBlockType] holding the encoded [WebworkRef].
const String webworkEmbedRefKey = 'ref';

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
  List<WebworkSerializedBlock> project(Map<String, Object?> content) {
    final blocks = content['blocks'];
    if (blocks is! List) return const [];
    final out = <WebworkSerializedBlock>[];
    _projectNodes(blocks, 0, out);
    return out;
  }

  /// [project] over a `text` section — the [WebworkSectionProjection] the §7
  /// registry binds.
  List<WebworkSerializedBlock> projectBody(WebworkProjectionContext context) {
    final section = context.section;
    if (section.type != WebworkSectionType.text) {
      throw StateError('Section ${section.id} is ${section.type.name}, not text');
    }
    return project(section.content);
  }

  /// The plain-text flavor of [project] — derived, never written twice.
  ///
  /// The **reader's** flavor: headings keep their `#`, bold keeps its `**`,
  /// because this is what a print, an export or a copy-with-formatting
  /// renders. For the words alone, use [textLines].
  List<String> plainTextLines(Map<String, Object?> content) =>
      const WebworkPlainTextEmitter().emit(project(content));

  /// The **undecorated** text of each block, in order.
  ///
  /// The other emitter over the same walk (see [webworkSerializedBlockText]).
  /// The D2 §5.2 search index wants the words and not the markup — searching
  /// for `bold` must not depend on whether it was written bold — and so does a
  /// script asking a block what it says. Both hand-walked the stored block tree
  /// before this, which made three flattenings of one body.
  List<String> textLines(Map<String, Object?> content) =>
      [for (final block in project(content)) webworkSerializedBlockText(block)];

  void _projectNodes(
    List<Object?> nodes,
    int indent,
    List<WebworkSerializedBlock> out,
  ) {
    for (final node in nodes) {
      if (node is! Map) continue;
      _projectNode(node, indent, out);
    }
  }

  void _projectNode(
    Map<Object?, Object?> node,
    int indent,
    List<WebworkSerializedBlock> out,
  ) {
    final type = node['type'];
    final attributes = node['data'] is Map
        ? (node['data'] as Map)
        : (node['attributes'] is Map
            ? (node['attributes'] as Map)
            : const <Object?, Object?>{});
    final runs = _runs(attributes['delta']);
    final text = webworkSpanText(runs);

    switch (type) {
      case 'heading':
        // Local level: the section headline is 1, so a document-level `h1`
        // inside the body is a level-2 heading of the section.
        final level = (attributes['level'] as num?)?.toInt() ?? 1;
        out.add(WebworkHeadingBlock.rich(level + 1, runs));
      case 'bulleted_list':
        out.add(WebworkListItemBlock.rich(runs, indent: indent));
      case 'numbered_list':
        out.add(WebworkListItemBlock.rich(runs, indent: indent, ordered: true));
      case 'todo_list':
        out.add(WebworkListItemBlock.rich(
          runs,
          indent: indent,
          checked: attributes['checked'] == true,
        ));
      case 'quote':
        out.add(WebworkParagraphBlock.rich(runs, indent: indent, quote: true));
      case 'code':
        // Deliberately **not** rich: a code block's content is literal, and an
        // emitter that put a `<strong>` inside a `<pre>` would be rendering a
        // mark the reader has to assume is part of the code.
        out.add(WebworkCodeBlock(
          language: (attributes['language'] as String?) ?? '',
          source: text,
        ));
      case 'divider':
        out.add(const WebworkDividerBlock());
      case 'webwork_page_break':
        // §2.2 declares it and D5 §8 promises to honour it; until woneprpc24
        // the projection had no case for it, so the one block whose whole
        // purpose is to reach the print backend never reached the IR at all.
        out.add(const WebworkPageBreakBlock());
      case 'table':
        // A §2.2 table is a grid of cell nodes held as *children*. Without a
        // case here it fell to `default`, which emits nothing for a node with
        // no delta — and then the children walk below rendered every cell as a
        // loose indented paragraph, so a two-by-two table printed as four
        // stray lines.
        out.add(_table(node, attributes));
        // Explicitly **not** walked below: the cells are the table.
        return;
      case 'image':
      case 'webwork_image':
        out.add(WebworkImageBlock(
          url: attributes['url'] as String?,
          assetId: attributes['assetId'] as String?,
          alt: (attributes['alt'] as String?) ?? '',
        ));
      case webworkEmbedBlockType:
        // The projection marks *where* the embed sits and *what* it points at;
        // expanding it is the visitor's job, because only the visitor knows
        // the §6 host level, the depth budget, and the ancestor path.
        final raw = attributes[webworkEmbedRefKey];
        out.add(WebworkEmbedBlock(
          ref: raw is String
              ? WebworkRef.parse(raw)
              : const WebworkRef(sectionId: ''),
          sectionId: '',
          headline: '',
          blocks: const [],
        ));
      case 'page':
        // A nested page node is a container of children, not content itself.
        break;
      default:
        if (text.isNotEmpty) {
          out.add(WebworkParagraphBlock.rich(runs, indent: indent));
        }
    }

    final children = node['children'];
    if (children is List && children.isNotEmpty) {
      _projectNodes(children, indent + 1, out);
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
    bool flag(String key) => attributes[key] == true;
    String? string(String key) {
      final value = attributes[key];
      return value is String && value.isNotEmpty ? value : null;
    }

    const known = {
      'bold',
      'italic',
      'underline',
      'strikethrough',
      'code',
      'href',
      'font_color',
      'bg_color',
    };
    final extra = <String, Object?>{
      for (final entry in attributes.entries)
        if (!known.contains('${entry.key}')) '${entry.key}': entry.value,
    };

    return WebworkInlineSpan(
      text,
      bold: flag('bold'),
      italic: flag('italic'),
      underline: flag('underline'),
      strikethrough: flag('strikethrough'),
      code: flag('code'),
      href: string('href'),
      fontColor: string('font_color'),
      bgColor: string('bg_color'),
      extra: extra,
    );
  }
}
