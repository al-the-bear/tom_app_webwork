import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// Converts between the `appflowy_editor` in-memory [Document] and the
/// `content` map of a Webwork `text` section (strategy §2.3 C1, point s).
///
/// The editor's model is block JSON; Webwork stores the **YAML encoding** of
/// that JSON in `content.blocks` — the section codec then emits the whole
/// section (including the blocks) as one YAML fragment, so the plaintext
/// bundle is genuinely YAML, not embedded JSON strings.
class WebworkBlocksCodec {
  const WebworkBlocksCodec();

  /// Builds the `text` section `content` map from an editor [document].
  ///
  /// `blocks` is the root node's `children` list (the root itself is always
  /// the implicit `page` node, so it is not stored).
  Map<String, Object?> contentFromDocument(Document document) {
    final root = document.root.toJson();
    final blocks = (root['children'] as List?) ?? const [];
    return <String, Object?>{
      'format': webworkDocFormat,
      'blocks': toPlain(blocks),
    };
  }

  /// Rebuilds the editor [Document] from a `text` section `content` map.
  /// An **absent** `format` means [webworkDocFormat], not a rejection.
  ///
  /// D6 §2.1 states `content.format` *is* `appflowy-doc/1`; it does not make
  /// the key load-bearing on the way in, and core already reads it that way
  /// (`generated_text.dart` writes `content['format'] ?? webworkDocFormat`).
  /// The strictness exists to catch a body written in a **different** dialect,
  /// and rejecting a missing key catches none of those — it only rejects every
  /// hand-written and older body, which is the overwhelmingly common case.
  Document documentFromContent(Map<String, Object?> content) {
    final format = content['format'] ?? webworkDocFormat;
    if (format != webworkDocFormat) {
      throw StateError(
        'Unsupported rich-text content format: $format '
        '(expected $webworkDocFormat)',
      );
    }
    final blocks = (toPlain(content['blocks']) as List?) ?? const [];
    return Document.fromJson({
      'document': {'type': 'page', 'children': blocks},
    });
  }

  /// Rebuilds the editor [Document] from a Webwork `text` [section].
  Document documentFromSection(WebworkSection section) {
    if (section.type != WebworkSectionType.text) {
      throw StateError(
        'Section ${section.id} is ${section.type.name}, not text',
      );
    }
    return documentFromContent(section.content);
  }

  /// Stores the editor [document] into [section], returning the D2 §7 inverse
  /// (null when the body was already what it is being set to).
  ///
  /// Written through the §2.3 mutation API like every other body write, so an
  /// edit made in the AppFlowy editor reaches the §8.2 stream — and therefore
  /// the search index, the TOC and the dirty indicator — by the same route as
  /// one made anywhere else.
  WebworkSectionEdit? storeDocumentInSection(
    WebworkSection section,
    Document document, {
    String label = 'Edit document',
  }) =>
      webworkWriteContent(
        section,
        contentFromDocument(document),
        label: label,
      );
}
