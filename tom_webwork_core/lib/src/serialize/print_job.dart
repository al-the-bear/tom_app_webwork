/// The D5 §8 print & export pipeline: **one entry point per action**, over the
/// §7 stream.
///
/// The two functions here are the only way anything in Webwork serializes a
/// section for output. That is deliberate and it is audited (seam S21, "one
/// walk"): `WebworkSerializeVisitor` is named nowhere in any package's `lib/`
/// outside this directory, so a backend cannot start a walk of its own with a
/// profile of its own. It is handed a rendering.
///
/// The split between here and the shell follows the one the D9 §6.2 iCalendar
/// export drew: the decision (scope, target, chrome) is the user's, the
/// rendering is the format's, and reaching a printer or a file is the host's —
/// the only part a host is the only one able to do.
library;

import '../model/document.dart';
import '../model/ref_resolver.dart';
import '../model/section.dart';
import '../model/web_embed.dart';
import 'html_document_emitter.dart';
import 'html_emitter.dart';
import 'plain_text_emitter.dart';
import 'serialize_visitor.dart';
import 'serialized_block.dart';

/// Where §8 output goes.
///
/// **Two members, not the three §8 names**, and the missing one is the point.
/// §8 lists printer, PDF file and HTML file, and says all three "render the
/// same HTML-equivalent layout via the platform/print backend" — so on every
/// platform wave 1 targets, *PDF is what the platform's print dialog produces*
/// and is not a separate rendering at all. A third member would be an enum
/// value with no implementation anywhere, which is the shape that invites a
/// later edit to switch on a capability the product does not have; a second
/// Dart-side PDF writer would be worse, since it would be a second layout
/// engine and §7 admits exactly one. D23 owns real file-format export and may
/// add a member when it has a backend behind it.
enum WebworkPrintTarget {
  /// The platform print pipeline, from which the platform's own "Save as PDF"
  /// produces the PDF file §8 asks for — same HTML, same renderer.
  printer,

  /// One self-contained `.html` file: inline styles, no external references.
  htmlFile,
}

/// The label a dialog shows for [target], and the one definition of it.
///
/// Public for the reason the iCalendar scope labels are: a test that asserts
/// the choice is on screen has to name it the way the dialog does.
String webworkPrintTargetLabel(WebworkPrintTarget target) => switch (target) {
      WebworkPrintTarget.printer => 'Printer (or save as PDF from there)',
      WebworkPrintTarget.htmlFile => 'HTML file',
    };

/// §8 headers and footers, each suppressible.
///
/// Three independent switches because §8 names three independent facts. They
/// are not one "chrome on/off" flag: a handout wants the title and not the
/// date, and an archive copy wants the date and not the page count.
class WebworkPrintChrome {
  /// Header: the document title and the path to the printed section.
  final bool titleAndPath;

  /// Footer: the page number.
  ///
  /// Emitted as a CSS Paged Media `@page` margin box, which is the standard
  /// way to say it and is honoured by paged renderers. A browser that does not
  /// implement margin boxes supplies its own page numbers from its print
  /// dialog instead, where the user controls them — so this flag governs *the
  /// document's own* chrome, which is the only chrome the document owns.
  final bool pageNumbers;

  /// Footer: the date the output was produced.
  final bool printDate;

  const WebworkPrintChrome({
    this.titleAndPath = true,
    this.pageNumbers = true,
    this.printDate = true,
  });

  /// Nothing at all — the naked document.
  static const none = WebworkPrintChrome(
    titleAndPath: false,
    pageNumbers: false,
    printDate: false,
  );

  WebworkPrintChrome copyWith({
    bool? titleAndPath,
    bool? pageNumbers,
    bool? printDate,
  }) =>
      WebworkPrintChrome(
        titleAndPath: titleAndPath ?? this.titleAndPath,
        pageNumbers: pageNumbers ?? this.pageNumbers,
        printDate: printDate ?? this.printDate,
      );
}

/// What the §8 dialog collected.
class WebworkPrintRequest {
  /// The §8 tree cut — subtree (deep) or this page (shallow).
  final WebworkSerializeScope scope;
  final WebworkPrintTarget target;
  final WebworkPrintChrome chrome;

  const WebworkPrintRequest({
    this.scope = WebworkSerializeScope.subtree,
    this.target = WebworkPrintTarget.printer,
    this.chrome = const WebworkPrintChrome(),
  });
}

/// A finished §8 rendering, plus everything a caller needs to report it.
class WebworkPrintRendering {
  /// One self-contained HTML document — the canonical §8 rendering, which the
  /// printer path lays out and the file path writes verbatim.
  final String html;

  /// §7 notes: a truncated embed, a cycle, an unresolved ref, an excluded
  /// password. The caller surfaces them; this layer never swallows one.
  final List<String> warnings;

  /// How many §8 *pages* (sections) the cut produced — not sheets of paper,
  /// which only the renderer knows.
  final int pageCount;

  /// `<headline-slug>.html`, for a host that has to name a file.
  final String suggestedFileName;

  /// Documents this rendering reached for and could not see.
  ///
  /// A caller that can load them should: load, render again, and the set either
  /// empties or shrinks. Non-empty output with a non-empty set is a *partial*
  /// rendering — which is exactly the failure this reporting exists for, since
  /// the artifact otherwise looks finished.
  final Set<String> unloadedDocuments;

  const WebworkPrintRendering({
    required this.html,
    required this.warnings,
    required this.pageCount,
    required this.suggestedFileName,
    this.unloadedDocuments = const {},
  });
}

/// Both clipboard flavors of one section cut, produced together.
///
/// §7: "copy with formatting" puts **HTML and plain text** on the clipboard,
/// both flavors always. They are one object rather than two calls precisely so
/// that a host cannot place one and forget the other — the failure that
/// sentence exists to forbid is not a missing feature, it is a paste that
/// silently lost its formatting because one branch returned early.
class WebworkClipboardRendering {
  final String html;
  final String text;
  final List<String> warnings;

  /// Documents this rendering reached for and could not see — see
  /// [WebworkPrintRendering.unloadedDocuments].
  final Set<String> unloadedDocuments;

  const WebworkClipboardRendering({
    required this.html,
    required this.text,
    required this.warnings,
    this.unloadedDocuments = const {},
  });
}

/// Renders [rootId] of [document] for §8 output.
///
/// [sectionPath] is the trail of headlines from the document root to the
/// printed section, for the header. The **caller** supplies it rather than
/// this function deriving it, because the shell already computes exactly that
/// trail for the breadcrumb (`WebworkTreeBuilder.pathTo`) and a second
/// ancestor walk here would be a second answer to the same question — the one
/// that drifts, being the one no breadcrumb test covers.
///
/// [embedHosts] is the D3 §1.2 `publishing.embedHosts` setting: the print is
/// an HTML target, so a D29 `web_embed` renders live, sanitized against it.
WebworkPrintRendering webworkRenderPrint({
  required WebworkDocument document,
  required String rootId,
  required WebworkPrintRequest request,
  List<String> sectionPath = const [],
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  DateTime? printedAt,
  WebworkSerializeVisitor? visitor,
  List<String> embedHosts = webworkDefaultEmbedHosts,
}) {
  final stream = (visitor ?? WebworkSerializeVisitor()).serialize(
    document,
    rootId,
    profile: WebworkSerializeProfile(
      scope: request.scope,
      target: WebworkSerializeTarget.print,
      embedHosts: embedHosts,
    ),
    resolver: resolver,
  );
  final html = const WebworkHtmlDocumentEmitter().emit(
    stream,
    documentTitle: _documentTitle(document),
    sectionPath: sectionPath,
    chrome: request.chrome,
    printedAt: printedAt,
    // §8: "each top-level child section in subtree scope SHOULD start a new
    // page". In `thisPage` scope there are no child pages to break before, so
    // the rule is not suppressed here — it simply has nothing to apply to.
    pageBreakPerTopLevelChild: request.scope == WebworkSerializeScope.subtree,
  );
  return WebworkPrintRendering(
    html: html,
    warnings: stream.warnings,
    pageCount: stream.pages.length,
    suggestedFileName: _fileName(document, rootId),
    unloadedDocuments: stream.unloadedDocuments,
  );
}

/// Renders both §7 clipboard flavors of [rootId].
///
/// Same visitor, same walk, one difference from [webworkRenderPrint]: the
/// target is `clipboard`, and the HTML is a **fragment** rather than a
/// document. A pasted `<!DOCTYPE html>` is not a paste, it is an attachment.
WebworkClipboardRendering webworkRenderClipboard({
  required WebworkDocument document,
  required String rootId,
  WebworkSerializeScope scope = WebworkSerializeScope.subtree,
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  WebworkSerializeVisitor? visitor,
}) {
  final stream = (visitor ?? WebworkSerializeVisitor()).serialize(
    document,
    rootId,
    profile: WebworkSerializeProfile(
      scope: scope,
      target: WebworkSerializeTarget.clipboard,
    ),
    resolver: resolver,
  );
  return WebworkClipboardRendering(
    html: const WebworkHtmlEmitter().emit(stream.blocks),
    text: const WebworkPlainTextEmitter().emitText(stream.blocks),
    warnings: stream.warnings,
    unloadedDocuments: stream.unloadedDocuments,
  );
}

/// What [webworkRenderText] answers: a section's words, embeds expanded.
class WebworkTextRendering {
  /// One entry per block, in reading order, the section's own headline not
  /// among them.
  final List<String> lines;
  final List<String> warnings;

  /// Documents the walk needed and did not have — a cross-document embed
  /// whose document is not loaded reads as a marker until it is.
  final Set<String> unloadedDocuments;

  const WebworkTextRendering({
    required this.lines,
    this.warnings = const [],
    this.unloadedDocuments = const {},
  });

  String get text => lines.join('\n');
}

/// The words of [rootId] as a reader would see them: its own body with every
/// **embedded** section expanded in place (D5 §7, `thisPage` scope — its
/// sub-sections are separate pages and not part of it), undecorated.
///
/// The fourth entrance to the one walk, beside [webworkRenderPrint],
/// [webworkRenderClipboard] and [webworkRenderContext], and there for the same
/// reason they are: a caller that wants what a section says must not start a
/// walk of its own (seam S10), because a second walk is a second profile and
/// two profiles is how two readings of one section come to differ. The D32
/// text view reads through this. The clipboard target, so what a script reads
/// is what a paste would carry: a password section contributes nothing.
///
/// The root's own headline is not a line — [WebworkTextContentView.text] never
/// included it, and a section's text is its body. An embedded section's
/// headline is, because on the page it is a heading the reader sees.
WebworkTextRendering webworkRenderText({
  required WebworkDocument document,
  required String rootId,
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  WebworkSerializeVisitor? visitor,
}) {
  final stream = (visitor ?? WebworkSerializeVisitor()).serialize(
    document,
    rootId,
    profile: const WebworkSerializeProfile(
      scope: WebworkSerializeScope.thisPage,
      target: WebworkSerializeTarget.clipboard,
    ),
    resolver: resolver,
  );
  final blocks = stream.pages.isEmpty
      ? const <WebworkSerializedBlock>[]
      : stream.pages.first.blocks;
  final body = blocks.isNotEmpty && blocks.first is WebworkHeadingBlock
      ? blocks.sublist(1)
      : blocks;
  return WebworkTextRendering(
    lines: webworkSerializedTextLines(body),
    warnings: stream.warnings,
    unloadedDocuments: stream.unloadedDocuments,
  );
}

/// A document's name is its **root section's headline** — the model carries no
/// separate title field, and the shell names a document the same way.
String _documentTitle(WebworkDocument document) =>
    document.sections[document.rootId]?.headline.trim() ?? '';

/// `<headline-slug>.html`, falling back to the document title and then to a
/// constant — a file name is required and an empty one is not a file name.
String _fileName(WebworkDocument document, String rootId) {
  final headline = document.sections[rootId]?.headline.trim() ?? '';
  final title = _documentTitle(document);
  final base = headline.isNotEmpty
      ? headline
      : (title.isNotEmpty ? title : 'section');
  final slug = base.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-');
  return '${slug.isEmpty ? 'section' : slug}.html';
}

/// One section of a context rendering: its text, and where it sits.
class WebworkContextPage {
  /// The section this page is. For a reference that did not resolve, the id
  /// the reference names.
  final String sectionId;

  /// Section ids from the rendering's root to this page, inclusive.
  final List<String> path;

  /// The page's heading level, rebased to the root (D5 §6).
  final int headingLevel;

  /// The plain-text flavor of the page: its heading, a blank line, its body.
  final String text;

  /// The section the page renders, from whichever document holds it — a page
  /// reached through a `$ref` into another document carries that document's
  /// section. Null for a marker page.
  final WebworkSection? section;

  const WebworkContextPage({
    required this.sectionId,
    required this.path,
    required this.headingLevel,
    required this.text,
    this.section,
  });
}

/// The §7 rendering a model's context is assembled from (D13 §3).
class WebworkContextRendering {
  /// In walk order; the first is the root.
  final List<WebworkContextPage> pages;
  final List<String> warnings;
  final Set<String> unloadedDocuments;

  /// Sections left out because their document is withheld — D13 §4.2's
  /// opt-out, applied by a [WebworkWithholdingResolver]. They are in no page.
  final List<String> excludedSectionIds;

  const WebworkContextRendering({
    required this.pages,
    this.warnings = const [],
    this.unloadedDocuments = const {},
    this.excludedSectionIds = const [],
  });
}

/// Renders [rootId] and everything under it as the text a model is given.
///
/// The third entrance to the one walk, beside [webworkRenderPrint] and
/// [webworkRenderClipboard]: same visitor, same projections, the plain-text
/// flavor. It returns **pages** rather than one string because its caller
/// truncates, and what it drops is a section.
///
/// **Framing.** A page's heading is its first block, and the emitter writes
/// blocks one line after another. Markdown needs a blank line to keep a
/// heading apart from the paragraph under it, so that line is put in here,
/// once, where a page becomes text.
///
/// A reference that does not resolve and a cycle are pages too, each a marker
/// line: a model is told that something it might have expected is not there.
WebworkContextRendering webworkRenderContext({
  required WebworkDocument document,
  required String rootId,
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  WebworkSerializeVisitor? visitor,
}) {
  final stream = (visitor ?? WebworkSerializeVisitor()).serialize(
    document,
    rootId,
    profile: const WebworkSerializeProfile(
      target: WebworkSerializeTarget.context,
    ),
    resolver: resolver,
  );
  const emitter = WebworkPlainTextEmitter();
  return WebworkContextRendering(
    pages: [
      for (final page in stream.pages)
        WebworkContextPage(
          sectionId: page.sectionId,
          path: page.path,
          headingLevel: page.headingLevel,
          text: _framed(emitter, page.blocks),
          section: page.section,
        ),
    ],
    warnings: stream.warnings,
    unloadedDocuments: stream.unloadedDocuments,
    excludedSectionIds: stream.excludedSectionIds,
  );
}

String _framed(
  WebworkPlainTextEmitter emitter,
  List<WebworkSerializedBlock> blocks,
) {
  if (blocks.isEmpty || blocks.first is! WebworkHeadingBlock) {
    return emitter.emitText(blocks);
  }
  final heading = emitter.emitText([blocks.first]);
  final body = emitter.emitText(blocks.sublist(1));
  return body.isEmpty ? heading : '$heading\n\n$body';
}
