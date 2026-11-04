/// What the D12 §3.3 action table judges an action against: where the user
/// is, read from the shell's reports rather than from either host.
///
/// Both hosts render the same `WebworkEditorPane` and the same Explorer, so
/// the reports below come from the same widgets in both, and a focus built
/// from them is the same object whichever host asks.
library;

import 'package:tom_formula/tom_formula.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../navigation/tree.dart';
import '../shell/app_state.dart';
import '../content/section_editor_hosting.dart';

/// The kind of place the user is on.
enum WebworkFocusKind {
  /// Nothing is open.
  none,

  /// A section's editor, with no finer unit reported — a text body, a
  /// calendar, a checklist.
  section,

  /// A row of the Explorer tree.
  treeNode,

  /// A cell of a spreadsheet grid.
  cell,

  /// A card of a board.
  card,
}

/// What a section's body reports about where the user is inside it, and what
/// it performs itself.
///
/// [perform] holds the actions whose work only the body can do — a board's
/// move needs its projection and drop logic, a calendar's new appointment its
/// editor — keyed by the action's `webwork.*` id. An action the body performs
/// is offered only while the body is on screen to perform it.
class WebworkBodyFocus {
  const WebworkBodyFocus({
    required this.kind,
    this.unit,
    this.perform = const {},
  });

  /// [WebworkFocusKind.section], [WebworkFocusKind.cell] or
  /// [WebworkFocusKind.card].
  final WebworkFocusKind kind;

  /// The cell's address, or the card's encoded anchor; null for a section.
  final String? unit;

  final Map<String, Future<void> Function()> perform;
}

/// The Explorer row the user last pointed at.
class WebworkTreeFocus {
  const WebworkTreeFocus({required this.locator, required this.node});

  /// The document whose tree the row is in.
  final String locator;
  final WebworkTreeNode node;

  @override
  bool operator ==(Object other) =>
      other is WebworkTreeFocus &&
      other.locator == locator &&
      other.node.sectionId == node.sectionId &&
      _samePath(other.node.path, node.path);

  @override
  int get hashCode => Object.hash(locator, node.sectionId, node.path.length);

  static bool _samePath(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Where an action would act.
class WebworkActionFocus {
  const WebworkActionFocus._({
    required this.kind,
    this.locator,
    this.section,
    this.unit,
    this.node,
    this.treeLocator,
    this.perform = const {},
  });

  /// Nothing open: every action is unavailable.
  static const none = WebworkActionFocus._(kind: WebworkFocusKind.none);

  /// The focus of [app] now: the Explorer row last pointed at while the
  /// pointer has not gone back into an editor, otherwise the active tab's
  /// section with whatever unit its body last reported.
  factory WebworkActionFocus.of(WebworkAppState app) {
    final tree = app.treeFocus;
    if (tree != null) {
      final focus = WebworkActionFocus.treeNode(app, tree.locator, tree.node);
      if (focus.section != null) return focus;
    }
    return WebworkActionFocus.editorOf(app);
  }

  /// The active tab's focus, ignoring the Explorer.
  factory WebworkActionFocus.editorOf(WebworkAppState app) {
    final tab = app.workspace.activeTab;
    return tab == null ? none : WebworkActionFocus.at(app, tab.target);
  }

  /// [tab]'s section, with whatever unit its body last reported.
  /// [target]'s section, with whatever unit its body last reported.
  factory WebworkActionFocus.at(
    WebworkAppState app,
    WebworkSectionTarget target,
  ) {
    final section = app.workspace.sectionAt(target);
    if (section == null) return none;
    final body = app.bodyFocusFor(target.documentLocator, section.id);
    return WebworkActionFocus._(
      kind: body?.kind ?? WebworkFocusKind.section,
      locator: target.documentLocator,
      section: section,
      unit: body?.unit,
      perform: body?.perform ?? const {},
    );
  }

  /// The Explorer row [node] of [locator]'s tree. The section is looked up in
  /// the open document that holds it, which for a cross-document row is not
  /// [locator]'s; an unresolved row has none, and nothing applies to it.
  factory WebworkActionFocus.treeNode(
    WebworkAppState app,
    String locator,
    WebworkTreeNode node,
  ) {
    final holder = node.unresolved
        ? null
        : app.holderOf(locator, node.sectionId);
    final section = holder == null
        ? null
        : app.workspace.documents[holder]?.sections[node.sectionId];
    return WebworkActionFocus._(
      kind: WebworkFocusKind.treeNode,
      locator: holder ?? locator,
      section: section,
      unit: node.sectionId,
      node: node,
      treeLocator: locator,
    );
  }

  final WebworkFocusKind kind;

  /// The document [section] is in.
  final String? locator;
  final WebworkSection? section;

  /// The finer unit: a cell address, a card anchor, a tree row's section id.
  final String? unit;

  /// The tree row, for [WebworkFocusKind.treeNode].
  final WebworkTreeNode? node;

  /// The document whose tree [node] is a row of — which, for a row standing
  /// for another document's section, is not [locator].
  final String? treeLocator;

  /// What the focused body performs itself; see [WebworkBodyFocus.perform].
  final Map<String, Future<void> Function()> perform;

  /// The cell [unit] names, for a cell focus.
  CellAddress? get cell {
    final unit = this.unit;
    if (kind != WebworkFocusKind.cell || unit == null) return null;
    try {
      return CellAddress.parse(unit);
    } on FormatException {
      return null;
    }
  }

  @override
  String toString() =>
      'WebworkActionFocus(${kind.name}, '
      '${section?.type.name ?? '-'}, ${unit ?? '-'})';
}
