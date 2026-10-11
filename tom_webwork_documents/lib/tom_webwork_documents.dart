/// Webwork document (rich text) content type — `appflowy_editor` driven from
/// Webwork's own persistence (strategy §2.3 C1):
///
/// * [WebworkBlocksCodec] — the editor's block JSON stored as YAML in
///   `content.blocks` (§5.3), converted JSON↔YAML on load/save;
/// * [WebworkTextSectionBody] — the type's registered body, the stored blocks
///   drawn as widgets, scope-rebasing its headings by the §3.7 depth;
/// * the `webwork-embed` custom block — a `$ref` payload rendered inline
///   through `WebworkSectionView`, the scope-aware §3.7 frame;
/// * the `code` and `webwork_page_break` block components — the two D6 §2.2
///   blocks the editor package does not draw.
///
/// That **frame** is not here, and the body is: the frame dispatches over every
/// section type, so it belongs to no single one of them and lives in
/// `tom_webwork_ui` beside the registry it shares a job with; the body renders
/// one type's blocks and belongs to the package that owns that type.
library;

export 'src/blocks_codec.dart';
export 'src/code_block.dart';
export 'src/document_editor.dart';
export 'src/editor_state.dart';
export 'src/embed_block.dart';
export 'src/markdown_codec.dart';
export 'src/markdown_editor.dart';
export 'src/page_break_block.dart';
export 'src/text_body.dart';
export 'src/rich_text_sink.dart';
