import '../model/ref.dart';

/// The D5 §7 serialize intermediate: a small, closed set of block-level items
/// that a section's body projects to.
///
/// **Why an IR and not strings.** §7 requires *two* flavors from *one* stream —
/// HTML (the canonical rendering, hence PDF and print) and a Markdown-shaped
/// plain text — and S21 makes the result a **published intermediate** that a
/// backend this document never anticipated must be able to consume. A list of
/// pre-formatted lines would satisfy neither: the HTML emitter would have to
/// re-parse the Markdown it was just handed, and D23's office backends would
/// have to parse it a third time.
///
/// **What the split buys.** A content type owns *what* its body says — the
/// text of a todo line including its `(priority, due …)` facets, whether the
/// item is checked, which cells a sheet has. A flavor emitter owns *how that
/// looks in its syntax* — `- [x] …` in Markdown, `<input type="checkbox"
/// checked>` in HTML. Neither can drift into the other, because neither can
/// express the other's half.
sealed class WebworkSerializedBlock {
  const WebworkSerializedBlock();
}

/// A heading at **local** level [level] — the section headline itself is 1,
/// a heading inside its body is 2 or deeper.
///
/// The level is deliberately local and un-rebased: §6 rebasing is the
/// visitor's job, and a projection that already knew its host level could not
/// be reused at a different one.
class WebworkHeadingBlock extends WebworkSerializedBlock {
  final int level;
  final String text;

  const WebworkHeadingBlock(this.level, this.text);
}

/// A paragraph. [strong] marks the §6 "deeper than level 6 renders as a
/// level-6 bold paragraph" case and the quote-like emphases a type may need.
class WebworkParagraphBlock extends WebworkSerializedBlock {
  final String text;
  final int indent;
  final bool strong;
  final bool quote;

  const WebworkParagraphBlock(
    this.text, {
    this.indent = 0,
    this.strong = false,
    this.quote = false,
  });
}

/// One list item. [checked] is `null` for a plain bullet/number, `false` for
/// an unchecked box and `true` for a checked one.
class WebworkListItemBlock extends WebworkSerializedBlock {
  final String text;
  final int indent;
  final bool ordered;
  final bool? checked;

  const WebworkListItemBlock(
    this.text, {
    this.indent = 0,
    this.ordered = false,
    this.checked,
  });
}

/// A fenced code region. §7 requires the `script` type to render **as code,
/// never as executable** — no export path runs a script.
class WebworkCodeBlock extends WebworkSerializedBlock {
  final String language;
  final String source;

  const WebworkCodeBlock({required this.language, required this.source});
}

/// A table. [rows] is row-major; when [hasHeader] the first row is the header.
class WebworkTableBlock extends WebworkSerializedBlock {
  final List<List<String>> rows;
  final bool hasHeader;

  const WebworkTableBlock(this.rows, {this.hasHeader = false});
}

/// A horizontal rule.
class WebworkDividerBlock extends WebworkSerializedBlock {
  const WebworkDividerBlock();
}

/// An image reference. Wave 1 carries the block so the text projection does
/// not silently drop one; D21 gives it an asset store.
class WebworkImageBlock extends WebworkSerializedBlock {
  final String? url;
  final String? assetId;
  final String alt;

  const WebworkImageBlock({this.url, this.assetId, this.alt = ''});
}

/// An embedded section expanded **in place** at its `$ref` position (§7 walk
/// order).
///
/// Nested rather than flattened so that S10's "MUST surface `$ref`s to the
/// caller in a rewritable form" is structural: a backend walks the IR and
/// finds every reference with the content it produced still attached to it.
class WebworkEmbedBlock extends WebworkSerializedBlock {
  final WebworkRef ref;
  final String sectionId;
  final String headline;

  /// The embedded section's own blocks, already §6-rebased by the visitor.
  final List<WebworkSerializedBlock> blocks;

  const WebworkEmbedBlock({
    required this.ref,
    required this.sectionId,
    required this.headline,
    required this.blocks,
  });
}

/// Why a reference did not expand into content.
enum WebworkMarkerKind {
  /// §7: a `$ref` that could not be resolved.
  unresolvedReference,

  /// §6: a reference cycle — the repeated section renders as a
  /// **non-expanding** marker.
  cycle,

  /// §6: past the nesting limit of 8 — a collapsed embed marker.
  depthLimit,

  /// §8: a password section reached by traversal rather than by explicit
  /// selection.
  passwordExcluded,

  /// Content this build stores but cannot render.
  ///
  /// The other four are reasons a *reference* did not expand; this one is a
  /// reason a *body* did not. Wave 1's case is a D25 §2.3 section-backed
  /// dataset, whose rows are materialized from the live tree by an index that
  /// is wave-2 work — rendering an empty table for one would assert "no rows"
  /// about a dataset that has them, which is the silent wrong a marker exists
  /// to replace. Every such case also warns on the stream, exactly as the
  /// password exclusion does.
  unsupportedContent,
}

/// A visible marker standing in for content that was deliberately not
/// expanded. Carries the [ref] so a backend can still link or rewrite it.
class WebworkMarkerBlock extends WebworkSerializedBlock {
  final WebworkMarkerKind kind;
  final String text;
  final WebworkRef? ref;

  const WebworkMarkerBlock(this.kind, this.text, {this.ref});
}

/// An explicit page break honored by the print/PDF backends (§8).
class WebworkPageBreakBlock extends WebworkSerializedBlock {
  const WebworkPageBreakBlock();
}
