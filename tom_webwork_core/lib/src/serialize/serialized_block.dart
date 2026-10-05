import '../model/asset.dart';
import '../model/ref.dart';
import '../model/web_embed.dart';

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

/// The **undecorated** text of one block — what it says, with no markup.
///
/// The counterpart of [WebworkPlainTextEmitter], which renders the same IR for
/// a *reader* (`# Heading`, `**bold**`). This one is for a consumer that wants
/// the words: the D2 §5.2 search index, and a script asking a block what it
/// says. Both used to walk the stored block tree themselves, which made three
/// flattenings of one body — this is the second emitter over the one walk,
/// rather than a second walk.
///
/// The `switch` is **exhaustive over the sealed set**, so a tenth block type is
/// a compile error here instead of a block that silently contributes nothing.
/// The words of [blocks], one entry per block, **with every embedded section
/// expanded in place** — the undecorated flavor of what a reader sees.
///
/// [webworkSerializedBlockText] gives an embed its headline alone, which is
/// right for the D2 §5.2 index (the embedded section is indexed on its own
/// account) and wrong for a caller asking what a section *says*: the embedded
/// section's words are part of it. So this recurses into an embed's blocks,
/// which the §7 walk has already filled in. A reference the walk could not
/// expand is a marker block and contributes its marker text, so a hole is
/// named rather than silent. Empty entries are dropped.
List<String> webworkSerializedTextLines(List<WebworkSerializedBlock> blocks) => [
      for (final block in blocks)
        if (block is WebworkEmbedBlock && block.blocks.isNotEmpty)
          ...webworkSerializedTextLines(block.blocks)
        else if (webworkSerializedBlockText(block) case final text
            when text.isNotEmpty)
          text,
    ];

String webworkSerializedBlockText(WebworkSerializedBlock block) =>
    switch (block) {
      WebworkHeadingBlock(:final text) => text,
      WebworkParagraphBlock(:final text) => text,
      WebworkListItemBlock(:final text) => text,
      WebworkCodeBlock(:final source) => source,
      WebworkMarkerBlock(:final text) => text,
      WebworkTableBlock(:final rows) => [
          for (final row in rows)
            for (final cell in row)
              if (cell.isNotEmpty) cell,
        ].join(' '),
      // An embed says its section's headline and nothing more (D6 §5): the
      // embedded section is indexed on its own account, so its body here would
      // be found twice under two section ids. Empty when the reference did not
      // resolve.
      WebworkEmbedBlock(:final headline) => headline,
      // A web embed says its caption and what it shows: the text of its
      // fragment, or the address of its page.
      WebworkWebEmbedBlock(:final caption, :final text, :final src) => [
          caption,
          if (text.isNotEmpty) text else ?src,
        ].where((part) => part.isNotEmpty).join(' '),
      // These carry no words of their own: a divider, an image and a page
      // break have nothing to say — which is a decision spelled out rather
      // than a case forgotten.
      WebworkDividerBlock() => '',
      WebworkImageBlock() => '',
      WebworkPageBreakBlock() => '',
    };

/// One run of text with the D6 §2.3 inline attributes that apply to it.
///
/// §7 says "text → rich text **verbatim**", and until `woneprpc24` it was
/// verbatim in structure only: the projection concatenated a block's delta runs
/// into one string, so a bold phrase and a link were gone before the IR existed.
/// "Copy **with formatting**" is the name of the feature, and every other
/// consumer of this stream — print, PDF, HTML export, D22 slides, the D23
/// office backends — lost the same thing for the same reason.
///
/// The attribute set is D6 §2.3's and is **closed** (seam S20): `bold`,
/// `italic`, `underline`, `strikethrough`, `code`, `href`, `font_color`,
/// `bg_color`. Anything else a body carries is kept in [extra] rather than
/// dropped, because §2.3 also says unknown inline attributes are preserved
/// verbatim — a run this build cannot render is still a run a later one can.
class WebworkInlineSpan {
  final String text;
  final bool bold;
  final bool italic;
  final bool underline;
  final bool strikethrough;

  /// Inline code. **Innermost** of the marks, and the only one whose content is
  /// literal — which is why an emitter must not put another mark inside it.
  final bool code;

  /// A link target. Outermost of the marks: a link wraps its styled label.
  final String? href;

  /// `#RRGGBB`-style colors, rendered by flavors that have a spelling for them.
  final String? fontColor;
  final String? bgColor;

  /// Inline attributes this build does not know, kept verbatim (D6 §2.3).
  final Map<String, Object?> extra;

  const WebworkInlineSpan(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strikethrough = false,
    this.code = false,
    this.href,
    this.fontColor,
    this.bgColor,
    this.extra = const {},
  });

  /// Whether this run carries no formatting at all.
  bool get isPlain =>
      !bold &&
      !italic &&
      !underline &&
      !strikethrough &&
      !code &&
      href == null &&
      fontColor == null &&
      bgColor == null &&
      extra.isEmpty;

  /// Whether [other] carries exactly the same marks, so the two runs may merge.
  ///
  /// Seam S20 requires adjacent-identical-run merging as part of delta
  /// normalization: without it a body edited one character at a time acquires a
  /// run per keystroke, and every flavor emits a tag per run.
  bool sameMarks(WebworkInlineSpan other) =>
      bold == other.bold &&
      italic == other.italic &&
      underline == other.underline &&
      strikethrough == other.strikethrough &&
      code == other.code &&
      href == other.href &&
      fontColor == other.fontColor &&
      bgColor == other.bgColor &&
      _sameExtra(other.extra);

  WebworkInlineSpan withText(String text) => WebworkInlineSpan(
        text,
        bold: bold,
        italic: italic,
        underline: underline,
        strikethrough: strikethrough,
        code: code,
        href: href,
        fontColor: fontColor,
        bgColor: bgColor,
        extra: extra,
      );

  bool _sameExtra(Map<String, Object?> other) {
    if (extra.length != other.length) return false;
    for (final entry in extra.entries) {
      if (!other.containsKey(entry.key) || other[entry.key] != entry.value) {
        return false;
      }
    }
    return true;
  }
}

/// The plain text of [spans], which is what a block's `text` always is.
String webworkSpanText(List<WebworkInlineSpan> spans) =>
    spans.map((span) => span.text).join();

/// [spans] with adjacent identically-marked runs merged and empty runs dropped
/// (seam S20).
List<WebworkInlineSpan> webworkMergeSpans(List<WebworkInlineSpan> spans) =>
    webworkMergeAdjacentRuns(
      spans,
      textOf: (span) => span.text,
      same: (a, b) => a.sameMarks(b),
      withText: (span, text) => span.withText(text),
    );

/// **The one adjacent-run merge** of seam S20 (D6 §2.3): [runs] with every
/// empty run dropped and every run that [same] says carries the marks of the
/// one before it folded into that one.
///
/// Generic because a run has two shapes — the projection's
/// [WebworkInlineSpan] and the stored delta operation the editor writes — and
/// S20 makes merging part of *normalization*, which is both: the projection
/// merges what it reads ([webworkMergeSpans]) and the write path merges what it
/// stores (`webworkNormalizeDelta`). Two loops would be two rules about when a
/// run is empty and which neighbour wins; this is one. [textOf] answers null
/// for a run that has no text to merge (an embedded object in a delta), which
/// is kept as it is and never merged across.
List<T> webworkMergeAdjacentRuns<T>(
  Iterable<T> runs, {
  required String? Function(T run) textOf,
  required bool Function(T previous, T next) same,
  required T Function(T run, String text) withText,
}) {
  final out = <T>[];
  for (final run in runs) {
    final text = textOf(run);
    if (text != null && text.isEmpty) continue;
    if (text != null && out.isNotEmpty) {
      final previous = out.last;
      final before = textOf(previous);
      if (before != null && same(previous, run)) {
        out[out.length - 1] = withText(previous, before + text);
        continue;
      }
    }
    out.add(run);
  }
  return out;
}

/// A heading at **local** level [level] — the section headline itself is 1,
/// a heading inside its body is 2 or deeper.
///
/// The level is deliberately local and un-rebased: §6 rebasing is the
/// visitor's job, and a projection that already knew its host level could not
/// be reused at a different one.
class WebworkHeadingBlock extends WebworkSerializedBlock {
  final int level;

  /// The plain text — always the concatenation of [spans] when there are any.
  final String text;

  /// Inline runs, or empty when the block carries no inline structure.
  ///
  /// Empty is the default so that **no other projection had to change**: a type
  /// that hands over a string gets one unstyled run from [runs], and `text`
  /// stays exactly what it always was, which is what keeps the woneprpb7
  /// equality assertions and the search extractors untouched.
  final List<WebworkInlineSpan> spans;

  const WebworkHeadingBlock(this.level, this.text) : spans = const [];

  /// A heading whose text carries inline formatting.
  factory WebworkHeadingBlock.rich(int level, List<WebworkInlineSpan> spans) {
    final merged = webworkMergeSpans(spans);
    return WebworkHeadingBlock._(level, webworkSpanText(merged), merged);
  }

  const WebworkHeadingBlock._(this.level, this.text, this.spans);

  /// The inline runs, always at least one.
  List<WebworkInlineSpan> get runs =>
      spans.isEmpty ? [WebworkInlineSpan(text)] : spans;
}

/// A paragraph. [strong] marks the §6 "deeper than level 6 renders as a
/// level-6 bold paragraph" case and the quote-like emphases a type may need.
class WebworkParagraphBlock extends WebworkSerializedBlock {
  final String text;
  final int indent;
  final bool strong;
  final bool quote;

  /// Inline runs, or empty when the block carries no inline structure.
  final List<WebworkInlineSpan> spans;

  const WebworkParagraphBlock(
    this.text, {
    this.indent = 0,
    this.strong = false,
    this.quote = false,
  }) : spans = const [];

  /// A paragraph whose text carries inline formatting.
  factory WebworkParagraphBlock.rich(
    List<WebworkInlineSpan> spans, {
    int indent = 0,
    bool strong = false,
    bool quote = false,
  }) {
    final merged = webworkMergeSpans(spans);
    return WebworkParagraphBlock._(
      webworkSpanText(merged),
      merged,
      indent,
      strong,
      quote,
    );
  }

  const WebworkParagraphBlock._(
    this.text,
    this.spans,
    this.indent,
    this.strong,
    this.quote,
  );

  /// This paragraph [by] indent steps deeper — D5 §6's composition of a host
  /// indent with a local one.
  WebworkParagraphBlock indentedBy(int by) => by == 0
      ? this
      : WebworkParagraphBlock._(text, spans, indent + by, strong, quote);

  /// The inline runs, always at least one.
  List<WebworkInlineSpan> get runs =>
      spans.isEmpty ? [WebworkInlineSpan(text)] : spans;
}

/// One list item. [checked] is `null` for a plain bullet/number, `false` for
/// an unchecked box and `true` for a checked one.
class WebworkListItemBlock extends WebworkSerializedBlock {
  final String text;
  final int indent;
  final bool ordered;
  final bool? checked;

  /// Inline runs, or empty when the block carries no inline structure.
  final List<WebworkInlineSpan> spans;

  const WebworkListItemBlock(
    this.text, {
    this.indent = 0,
    this.ordered = false,
    this.checked,
  }) : spans = const [];

  /// A list item whose text carries inline formatting.
  factory WebworkListItemBlock.rich(
    List<WebworkInlineSpan> spans, {
    int indent = 0,
    bool ordered = false,
    bool? checked,
  }) {
    final merged = webworkMergeSpans(spans);
    return WebworkListItemBlock._(
      webworkSpanText(merged),
      merged,
      indent,
      ordered,
      checked,
    );
  }

  const WebworkListItemBlock._(
    this.text,
    this.spans,
    this.indent,
    this.ordered,
    this.checked,
  );

  /// This item [by] indent steps deeper — D5 §6's composition of a host
  /// indent with a local one.
  WebworkListItemBlock indentedBy(int by) => by == 0
      ? this
      : WebworkListItemBlock._(text, spans, indent + by, ordered, checked);

  /// The inline runs, always at least one.
  List<WebworkInlineSpan> get runs =>
      spans.isEmpty ? [WebworkInlineSpan(text)] : spans;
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
  /// Each cell's plain text — always the concatenation of its runs when the
  /// table carries any.
  final List<List<String>> rows;
  final bool hasHeader;

  /// Each cell's inline runs, in the shape of [rows], or empty when the table
  /// carries no inline structure.
  ///
  /// Empty is the default for the reason it is on the other three blocks: a
  /// projection whose cells are values — a sheet, a dataset — hands over
  /// strings, stays `const`, and gets one unstyled run per cell from [runsAt].
  final List<List<List<WebworkInlineSpan>>> cells;

  const WebworkTableBlock(this.rows, {this.hasHeader = false})
      : cells = const [];

  /// A table whose cells carry inline formatting.
  factory WebworkTableBlock.rich(
    List<List<List<WebworkInlineSpan>>> cells, {
    bool hasHeader = false,
  }) {
    final merged = [
      for (final row in cells) [for (final cell in row) webworkMergeSpans(cell)],
    ];
    return WebworkTableBlock._(
      [
        for (final row in merged) [for (final cell in row) webworkSpanText(cell)],
      ],
      merged,
      hasHeader,
    );
  }

  const WebworkTableBlock._(this.rows, this.cells, this.hasHeader);

  /// The inline runs of the cell at [row], [column] — one unstyled run for a
  /// plain table, and none for a cell that is empty or outside the grid.
  List<WebworkInlineSpan> runsAt(int row, int column) {
    if (row >= rows.length || column >= rows[row].length) return const [];
    if (cells.isNotEmpty) return cells[row][column];
    final text = rows[row][column];
    return text.isEmpty ? const [] : [WebworkInlineSpan(text)];
  }
}

/// A horizontal rule.
class WebworkDividerBlock extends WebworkSerializedBlock {
  const WebworkDividerBlock();
}

/// A D21 `webwork_image` block, as a **reference** (D5 §7: the visitor never
/// rasterizes). Exactly one of [assetId] / [url] is set — a block that breaks
/// that rule projects as a [WebworkMarkerKind.invalidImage] marker instead.
///
/// The bytes of an [assetId] are the document's `assets` store's to give; an
/// exporter that embeds images reads them there, and one that does not shows
/// the reference.
class WebworkImageBlock extends WebworkSerializedBlock {
  final String? url;
  final String? assetId;
  final WebworkAssetKind kind;
  final String alt;

  const WebworkImageBlock({
    this.url,
    this.assetId,
    required this.kind,
    this.alt = '',
  });
}

/// A D29 §9 `web_embed` block — external HTML or a provider iframe — that
/// passed validation, **already sanitized**.
///
/// The constructor is private and [WebworkWebEmbedBlock.sanitize] is the only
/// way to make one, so a block in the IR cannot hold an unsanitized fragment:
/// every projection of a stored body runs the sanitizer again (D29 §9.3, "on
/// store and again on render"), and a backend that builds IR of its own goes
/// through the same door.
///
/// What a target does with it is decided once, by the D5 §7 visitor
/// ([WebworkSerializeTarget.rendersLiveEmbeds]): an HTML target keeps the
/// block and its emitter draws [html]; every other target receives
/// [degraded] in its place (D29 §9.4).
class WebworkWebEmbedBlock extends WebworkSerializedBlock {
  final WebworkWebEmbedMode mode;

  /// The sanitized fragment an HTML emitter writes verbatim. For an `iframe`
  /// block it is the one `<iframe>` the sanitizer rebuilt from [src].
  final String html;

  /// The provider address, for an `iframe` block; null for `html`.
  final String? src;

  final String caption;

  /// What an `html` fragment says without markup (empty for `iframe`).
  final String text;

  /// What this render's sanitizer pass removed. Non-empty only for a body
  /// that changed outside the app since it was stored, because the store
  /// pass already removed everything once.
  final WebworkSanitizationReport report;

  final int indent;

  const WebworkWebEmbedBlock._({
    required this.mode,
    required this.html,
    required this.src,
    required this.caption,
    required this.text,
    required this.report,
    required this.indent,
  });

  /// A block for [mode] with [html] or [src], sanitized against [embedHosts].
  ///
  /// Throws [ArgumentError] for attributes [webworkWebEmbedBlockProblem]
  /// refuses — a caller validates first and shows a refused block as the
  /// marker, as the projection does.
  factory WebworkWebEmbedBlock.sanitize({
    required WebworkWebEmbedMode mode,
    String? html,
    String? src,
    String caption = '',
    Iterable<String> embedHosts = webworkDefaultEmbedHosts,
    int indent = 0,
  }) {
    final problem = webworkWebEmbedBlockProblem({
      webworkWebEmbedModeKey: mode.wire,
      webworkWebEmbedHtmlKey: ?html,
      webworkWebEmbedSrcKey: ?src,
    }, embedHosts: embedHosts);
    if (problem != null) throw ArgumentError('web_embed: $problem');
    final sanitized = webworkSanitizeEmbedHtml(
      mode == WebworkWebEmbedMode.html
          ? html!
          : '<iframe src="${_attribute(src!)}"></iframe>',
      embedHosts: embedHosts,
    );
    return WebworkWebEmbedBlock._(
      mode: mode,
      html: sanitized.html,
      src: mode == WebworkWebEmbedMode.iframe ? src : null,
      caption: caption,
      text: mode == WebworkWebEmbedMode.html ? sanitized.text : '',
      report: sanitized.report,
      indent: indent,
    );
  }

  static String _attribute(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('"', '&quot;')
      .replaceAll('<', '&lt;');

  /// The D29 §9.4 degrade form, for every target that is not HTML: the
  /// caption, a plain link to [src] (or, for `html`, what the fragment says),
  /// and [webworkWebEmbedOfflineNote]. Never a live embed.
  List<WebworkSerializedBlock> get degraded => [
        if (caption.isNotEmpty) WebworkParagraphBlock(caption, indent: indent),
        if (src != null)
          WebworkParagraphBlock.rich(
            [WebworkInlineSpan(src!, href: src)],
            indent: indent,
          )
        else if (text.isNotEmpty)
          WebworkParagraphBlock(text, indent: indent),
        WebworkParagraphBlock(webworkWebEmbedOfflineNote, indent: indent),
      ];

  WebworkWebEmbedBlock indentedBy(int by) => by == 0
      ? this
      : WebworkWebEmbedBlock._(
          mode: mode,
          html: html,
          src: src,
          caption: caption,
          text: text,
          report: report,
          indent: indent + by,
        );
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
  ///
  /// Their indents are **composed** (D5 §6): a block the section stores at
  /// local indent `n` is carried at [indent] `+ n`, so an emitter draws each
  /// block at its own indent and never adds the embed's a second time.
  final List<WebworkSerializedBlock> blocks;

  /// The list/indent depth of the host position the embed sits at — an embed
  /// nested under a list item is at that item's depth plus one.
  final int indent;

  const WebworkEmbedBlock({
    required this.ref,
    required this.sectionId,
    required this.headline,
    required this.blocks,
    this.indent = 0,
  });

  /// This embed [by] indent steps deeper, with every block it carries moved
  /// by the same amount — so a nested embed composes once per level and never
  /// twice.
  WebworkEmbedBlock indentedBy(int by) => by == 0
      ? this
      : WebworkEmbedBlock(
          ref: ref,
          sectionId: sectionId,
          headline: headline,
          blocks: [for (final block in blocks) webworkIndentedBy(block, by)],
          indent: indent + by,
        );
}

/// [block] moved [by] indent steps deeper (D5 §6: host indent + local indent
/// compose additively). Blocks that carry no indent — headings, tables, code,
/// markers — are returned as they are.
WebworkSerializedBlock webworkIndentedBy(WebworkSerializedBlock block, int by) =>
    switch (block) {
      WebworkParagraphBlock() => block.indentedBy(by),
      WebworkListItemBlock() => block.indentedBy(by),
      WebworkEmbedBlock() => block.indentedBy(by),
      WebworkWebEmbedBlock() => block.indentedBy(by),
      _ => block,
    };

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

  /// D21 §2.2: a `webwork_image` block whose attributes break the one-of rule
  /// — the placeholder, carrying the raw attributes so nothing is lost.
  invalidImage,

  /// D29 §9.2: a `web_embed` block that fails validation — the wrong mode,
  /// both or neither of `html`/`src`, an iframe host not on
  /// `publishing.embedHosts`. The block is kept as stored; the marker says
  /// why it is not shown and never echoes its unsanitized values.
  invalidWebEmbed,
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
