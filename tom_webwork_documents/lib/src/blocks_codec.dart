import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:tom_basics/utilities.dart';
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
  ///
  /// The blocks are stored **normalized** ([webworkNormalizeTextBlocks]): every
  /// delta has its adjacent identically-attributed runs merged (D6 §2.3, seam
  /// S20), and a `webwork_embed` block is stored without children (§3.1).
  /// Everything else — an unknown block, an unknown inline attribute — is
  /// written as the editor holds it, which is as it was read (§2.2, §2.3).
  Map<String, Object?> contentFromDocument(Document document) {
    final root = document.root.toJson();
    final blocks = (root['children'] as List?) ?? const [];
    _stampIds(document.root.children, blocks);
    return <String, Object?>{
      'format': webworkDocFormat,
      'blocks': webworkNormalizeTextBlocks(tomYamlToPlain(blocks) as List),
    };
  }

  /// Copies each node's runtime `id` into its stored JSON (woneprpc67).
  ///
  /// **Without this a `text` block has no identity at all**, and D2 §4.1's
  /// block anchor is unreachable for the one content type it matters most in.
  /// `Node.toJson` does not emit `id` and `Node.fromJson` does not read one —
  /// every load mints a fresh `nanoid(6)` — so `content.blocks` carried no
  /// `id` key, `webworkSectionPlainText(section, blockId: …)` could never
  /// match a block, and an anchor recorded in one session named nothing in the
  /// next. Both halves had to be fixed together: an id that is written but not
  /// restored is a *new* id on every reload, which orphans every annotation on
  /// the section each time it is opened.
  ///
  /// Walked in lockstep rather than re-encoded, so the stored shape stays the
  /// editor's own. The two trees are isomorphic by construction — the JSON was
  /// produced from these nodes one call earlier.
  static void _stampIds(List<Node> nodes, List<Object?> json) {
    for (var i = 0; i < nodes.length && i < json.length; i++) {
      final block = json[i];
      if (block is! Map) continue;
      block['id'] = nodes[i].id;
      final children = block['children'];
      if (children is List) _stampIds(nodes[i].children, children);
    }
  }

  /// The inverse of [_stampIds]: gives each freshly parsed node back the id it
  /// was stored with, so an anchor survives a save and reload.
  ///
  /// A block with no stored `id` keeps the one `Node.fromJson` minted. That is
  /// the case for every body written before this and for anything a person
  /// hand-edited, and it is the right answer: a new id is not *wrong*, it is
  /// simply not yet stable, and the next write makes it so.
  static void _restoreIds(List<Node> nodes, List<Object?> json) {
    for (var i = 0; i < nodes.length && i < json.length; i++) {
      final block = json[i];
      if (block is! Map) continue;
      final id = block['id'];
      if (id is String && id.isNotEmpty) nodes[i].id = id;
      final children = block['children'];
      if (children is List) _restoreIds(nodes[i].children, children);
    }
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
    final blocks = (tomYamlToPlain(content['blocks']) as List?) ?? const [];
    final document = Document.fromJson({
      'document': {'type': 'page', 'children': blocks},
    });
    _restoreIds(document.root.children, blocks);
    return document;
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

  /// Stores the editor [document] into [section], answering whether the
  /// section changed.
  ///
  /// Written through the §2.3 mutation API like every other body write, so an
  /// edit made in the AppFlowy editor reaches the §8.2 stream — and therefore
  /// the search index, the TOC and the dirty indicator — by the same route as
  /// one made anywhere else. An embed block the edit deleted takes its child
  /// slot with it, in the same undo group ([webworkWriteTextBody], D6 §3.3).
  bool storeDocumentInSection(
    WebworkSection section,
    Document document, {
    String label = 'Edit document',
  }) =>
      webworkWriteTextBody(
        section,
        contentFromDocument(document),
        label: label,
      );
}
