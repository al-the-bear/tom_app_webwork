import 'package:flutter/widgets.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../lifecycle/referenced_documents.dart';
import 'content_view_registry.dart';
import 'embed_ref.dart';
import 'section_editor_hosting.dart';

/// Everything rendering a section needs that is not the section itself.
///
/// It exists because §3.7 rendering is **recursive**: a section embedded in a
/// spreadsheet cell may itself hold a `webwork-embed` block, and drawing that
/// one needs the same three things over again — which document the rendering is
/// rooted in, the one registry that maps a type to a body, and the resolver
/// that turns a `$ref` into a section. Passed as three parameters they were
/// three chances to drop one; passed as a scope they travel together.
///
/// It is also what keeps the type dispatch single. Before this, an embedded
/// section was drawn by a second `switch` inside the §3.7 renderer, which knew
/// two of the nine types and answered `[spreadsheet section <uuid>]` for the
/// rest. Carrying the [registry] into the recursion is what lets the frame
/// delegate instead of guessing.
class WebworkRenderScope {
  /// The document this rendering is **rooted** in — the one the references
  /// [resolver] reads are written in.
  ///
  /// A cross-document `$ref` resolves to a section owned elsewhere, and its
  /// own references are written relative to *its* document (format spec
  /// §4.1): `#<uuid>` names a section of that document and `../x.webwork` a
  /// file beside its folder. So the frame draws such a section in
  /// [rootedIn] its document, never in this one.
  final WebworkDocument document;

  /// The one type-dispatch table (D4 §1.2).
  final WebworkContentViewRegistry registry;

  /// Turns a `$ref` written in [document] into a section, following
  /// cross-document references through the open set.
  final WebworkSectionResolver resolver;

  /// The open set as the core resolver port — what [rootedIn] resolves a
  /// referenced document's own references through.
  final WebworkDocumentResolver documents;

  /// Where a reference into a document that is not loaded loads it from
  /// (D3 §2.4) — the shell's hidden referenced set — or null where there is no
  /// shell, in which case such a reference renders as unresolved.
  final WebworkReferencedDocuments? references;

  /// Opens a section as a tab of its own, or null where there is no shell to
  /// open one in.
  ///
  /// What a collapsed embed marker offers (D5 §6): the section it declined to
  /// draw is real and can be read, only not here. It is on the scope, and not
  /// looked up from the widget tree, so that the frame stays a widget over a
  /// section, a depth and a scope — it renders with no shell above it, and
  /// then offers nothing.
  final void Function(WebworkSection section)? onOpenSection;

  /// The D2 §3.3 root-context categories a body resolves effective categories
  /// against — a board's `category:` columns, today.
  ///
  /// The shell supplies the workspace's configured defaults
  /// (`WebworkSectionEditorHost.categoryDefaults`); a rendering with no shell above it
  /// has no workspace to take them from and resolves against none, which is
  /// what the empty default states.
  final Set<String> categoryDefaults;

  /// Performs a D7 §6 row/column operation with the whole rewrite — the other
  /// open documents' sheets and the annotation anchors included — as one
  /// history entry, or null where there is no shell.
  ///
  /// A spreadsheet body with none restructures through core alone
  /// (`webworkRestructureSheet`), which is everything that is reachable when
  /// there is no workspace: no other documents and no annotation store.
  final Future<void> Function(WebworkSection section, WebworkSheetShift shift)?
  restructureSheet;

  /// The shell's D7 §2.3 engine registry, or null where there is no shell.
  ///
  /// A spreadsheet body takes its engine from here, so an edit in one sheet
  /// recalculates the cells of every open sheet that reads it, and the body
  /// repaints on [WebworkSheetEngines.recalculated]. Without one a body builds
  /// an engine of its own, which reads other sheets but hears of none of their
  /// edits.
  final WebworkSheetEngines? sheetEngines;

  /// Asks for a spreadsheet section a formula in [host] may read (D7 §2.3,
  /// §5.3) and answers its reference, written relative to [host]'s document —
  /// the shell's section picker over the open documents — or null when the
  /// user picked nothing. Null where there is no shell to ask.
  ///
  /// The formula's own reference is a value, not a transclusion, so the
  /// picker refuses no cycle here: two sheets reading each other is §4.3's
  /// `#CYCLE!`, not a section embedding itself.
  final Future<WebworkRef?> Function(BuildContext context, WebworkSection host)?
  pickSheetReference;

  /// The application around the rendering, or null where there is none: what
  /// a body reaches for the clock, the todo index, the clipboards, notices
  /// and the script services. A body drawn without one works with what it has.
  final WebworkSectionEditorHost? host;

  const WebworkRenderScope({
    required this.document,
    required this.registry,
    required this.resolver,
    this.documents = const WebworkNoExternalDocuments(),
    this.references,
    this.onOpenSection,
    this.categoryDefaults = const {},
    this.restructureSheet,
    this.sheetEngines,
    this.pickSheetReference,
    this.host,
  });

  /// The scope over [document] whose [resolver] reads a reference as written
  /// in [document] — relative to its locator in [documents] — through
  /// [documents]. The one rule a shell's scope and a referenced document's
  /// scope are both built by.
  WebworkRenderScope.over(
    WebworkDocument document, {
    required WebworkContentViewRegistry registry,
    WebworkDocumentResolver documents = const WebworkNoExternalDocuments(),
    WebworkReferencedDocuments? references,
    void Function(WebworkSection section)? onOpenSection,
    Set<String> categoryDefaults = const {},
    Future<void> Function(WebworkSection section, WebworkSheetShift shift)?
        restructureSheet,
    WebworkSheetEngines? sheetEngines,
    Future<WebworkRef?> Function(BuildContext context, WebworkSection host)?
        pickSheetReference,
    WebworkSectionEditorHost? host,
  }) : this(
          document: document,
          registry: registry,
          resolver: (ref) => document.resolveRef(ref, resolver: documents),
          documents: documents,
          references: references,
          onOpenSection: onOpenSection,
          categoryDefaults: categoryDefaults,
          restructureSheet: restructureSheet,
          sheetEngines: sheetEngines,
          pickSheetReference: pickSheetReference,
          host: host,
        );

  /// This scope, re-rooted in [owner] — the document a section being drawn
  /// belongs to. Itself when [owner] is this scope's document (or unknown).
  ///
  /// A section reached through a cross-document reference holds references
  /// written in its own document; drawing it with this scope's [resolver]
  /// would read them from the wrong place, and `../x.webwork` from the wrong
  /// folder.
  WebworkRenderScope rootedIn(WebworkDocument? owner) =>
      owner == null || identical(owner, document)
          ? this
          : WebworkRenderScope.over(
              owner,
              registry: registry,
              documents: documents,
              references: references,
              onOpenSection: onOpenSection,
              categoryDefaults: categoryDefaults,
              restructureSheet: restructureSheet,
              sheetEngines: sheetEngines,
              pickSheetReference: pickSheetReference,
              host: host,
            );
}
