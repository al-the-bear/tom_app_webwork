/// Webwork document (rich text) content type — `appflowy_editor` driven from
/// Webwork's own persistence (strategy §2.3 C1):
///
/// * [WebworkBlocksCodec] — the editor's block JSON stored as YAML in
///   `content.blocks` (§5.3), converted JSON↔YAML on load/save;
/// * the `webwork-embed` custom block — a `$ref` payload rendered inline
///   through `WebworkSectionView`, the scope-aware §3.7 renderer.
///
/// That renderer is **not** here: it dispatches over every section type, so it
/// belongs to no single one of them and lives in `tom_webwork_ui` beside the
/// content-view registry it shares a job with.
library;

export 'src/blocks_codec.dart';
export 'src/embed_block.dart';
