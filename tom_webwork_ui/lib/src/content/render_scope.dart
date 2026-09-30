import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'content_view_registry.dart';
import 'embed_ref.dart';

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
  /// The document this rendering is **rooted** in.
  ///
  /// Not necessarily the document the section being drawn belongs to: a
  /// cross-document `$ref` resolves to a section owned elsewhere, and its
  /// nested refs are still followed through [resolver], which is built from
  /// this document plus the open set. That is the behaviour the renderer has
  /// always had; naming the field "rooted in" is only making it legible.
  final WebworkDocument document;

  /// The one type-dispatch table (D4 §1.2).
  final WebworkContentViewRegistry registry;

  /// Turns a `$ref` into a section, following cross-document references
  /// through the open set.
  final WebworkSectionResolver resolver;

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
  /// (`WebworkAppState.categoryDefaults`); a rendering with no shell above it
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

  const WebworkRenderScope({
    required this.document,
    required this.registry,
    required this.resolver,
    this.onOpenSection,
    this.categoryDefaults = const {},
    this.restructureSheet,
  });
}
