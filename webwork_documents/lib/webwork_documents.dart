/// Webwork document (rich text) content type — `appflowy_editor` driven from
/// Webwork's own persistence (strategy §2.3 C1, validated by swb2):
///
/// * [WebworkBlocksCodec] — the editor's block JSON stored as YAML in
///   `content.blocks` (§5.3), converted JSON↔YAML on load/save;
/// * the `webwork-embed` custom block — a `$ref` payload rendered inline
///   through Webwork's own renderer, scope-aware per §3.7;
/// * [WebworkSectionView] / [WebworkHeadline] — the scope-aware renderer.
library;

export 'src/blocks_codec.dart';
export 'src/embed_block.dart';
export 'src/embed_ref.dart';
export 'src/section_renderer.dart';
