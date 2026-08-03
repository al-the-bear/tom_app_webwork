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
  List<String> plainTextLines(Map<String, Object?> content) =>
      const WebworkPlainTextEmitter().emit(project(content));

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
    final text = _delta(attributes['delta']);

    switch (type) {
      case 'heading':
        // Local level: the section headline is 1, so a document-level `h1`
        // inside the body is a level-2 heading of the section.
        final level = (attributes['level'] as num?)?.toInt() ?? 1;
        out.add(WebworkHeadingBlock(level + 1, text));
      case 'bulleted_list':
        out.add(WebworkListItemBlock(text, indent: indent));
      case 'numbered_list':
        out.add(WebworkListItemBlock(text, indent: indent, ordered: true));
      case 'todo_list':
        out.add(WebworkListItemBlock(
          text,
          indent: indent,
          checked: attributes['checked'] == true,
        ));
      case 'quote':
        out.add(WebworkParagraphBlock(text, indent: indent, quote: true));
      case 'code':
        out.add(WebworkCodeBlock(
          language: (attributes['language'] as String?) ?? '',
          source: text,
        ));
      case 'divider':
        out.add(const WebworkDividerBlock());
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
          out.add(WebworkParagraphBlock(text, indent: indent));
        }
    }

    final children = node['children'];
    if (children is List && children.isNotEmpty) {
      _projectNodes(children, indent + 1, out);
    }
  }

  /// Concatenates a delta's text runs. Non-string inserts (embeds, mentions)
  /// contribute nothing — they are blocks in their own right or, in wave 1,
  /// not yet modelled.
  static String _delta(Object? delta) {
    if (delta is! List) return '';
    final buffer = StringBuffer();
    for (final op in delta) {
      if (op is Map && op['insert'] is String) {
        buffer.write(op['insert'] as String);
      }
    }
    return buffer.toString();
  }
}
