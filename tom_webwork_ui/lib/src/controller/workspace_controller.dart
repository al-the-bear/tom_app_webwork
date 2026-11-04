import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'workspace_layout.dart';
import '../content/section_editor_hosting.dart';

export 'workspace_layout.dart';

/// Per-tab view mode (spec_app_shell §1.3).
///
/// [split] is the desktop/tablet side-by-side form — the source editor beside
/// the rendered body. The phone has no room for two editors, so there a split
/// tab is shown rendered and the toggle offers [rendered] and [source] only
/// ([webworkEffectiveViewMode]).
enum WebworkViewMode {
  rendered,
  source,
  split;

  /// The status-line and toggle label.
  String get label => switch (this) {
    WebworkViewMode.rendered => 'rendered',
    WebworkViewMode.source => 'source',
    WebworkViewMode.split => 'side by side',
  };

  /// Whether the canonical source editor is on screen in this mode.
  bool get showsSource => this != WebworkViewMode.rendered;
}

/// The view mode [tab] is actually drawn in, for a section of [type] in
/// [layout] (§1.3).
///
/// Two rules override the tab's own choice. **A password section has no
/// source view** — its secrets live in native KDBX fields and are never text —
/// so it is always [WebworkViewMode.rendered], whatever the tab holds. **The
/// phone has no split**, so a split tab shows rendered there; the mode is kept
/// on the tab, so widening the window back past 600 lp restores the split.
WebworkViewMode webworkEffectiveViewMode(
  WebworkViewMode mode,
  WebworkSectionType type,
  WebworkLayoutMode layout,
) {
  if (type == WebworkSectionType.password) return WebworkViewMode.rendered;
  if (layout == WebworkLayoutMode.phone && mode == WebworkViewMode.split) {
    return WebworkViewMode.rendered;
  }
  return mode;
}

/// The fixed activity-panel areas (spec_app_shell §2.1). The set is closed in
/// 1.0 — no plug-in areas — but a composition root may omit [workspace]
/// (D36 §3.1): it is shown only where a root registered the Workspace browser.
enum WebworkActivityArea {
  explorer,
  workspace,
  search,
  categories,
  boards,
  collaboration,
  settings,
}

/// Layout mode, selected by the shortest window side (spec_app_shell §1.1).
enum WebworkLayoutMode { desktop, phone }

/// The 600-lp breakpoint between the two layout modes (§1.1).
const double kWebworkPhoneBreakpoint = 600;

/// The layout mode for a window of [size] (§1.1).
WebworkLayoutMode webworkLayoutModeFor(Size size) =>
    size.shortestSide < kWebworkPhoneBreakpoint
    ? WebworkLayoutMode.phone
    : WebworkLayoutMode.desktop;

/// What a pane's tab row holds: one of the four D4 §2.2 tab kinds (D36 §5.4).
///
/// Sealed, so every place that draws or persists a tab says what it does for
/// each kind. A **section** tab ([WebworkTab]) views a section of an open
/// document — the document root included, which is its root section; a
/// [WebworkFileTab] views a plain file in a Workspace root; a [WebworkViewTab]
/// is a view a registered host draws over a folder, the D36 §11 quest view
/// first. Every tab carries its own view mode.
sealed class WebworkPaneTab {
  WebworkViewMode viewMode;

  WebworkPaneTab({this.viewMode = WebworkViewMode.rendered});
}

/// A plain file in a D36 Workspace root, open in a pane.
///
/// Identified by the root's path and the file's path relative to it — the
/// root because a file is shown "in" the root it was opened from, which is
/// what restores it (D36 §5.4).
class WebworkFileTab extends WebworkPaneTab {
  /// The root's absolute path.
  final String root;

  /// The file's path relative to [root], with `/` separators.
  final String path;

  WebworkFileTab({required this.root, required this.path, super.viewMode});

  /// The file's own name — the tab's title (D36 §5.4).
  String get name => path.split('/').last;

  /// Whether [other] names the same file.
  bool sameFile(WebworkFileTab other) =>
      other.root == root && other.path == path;
}

/// A view a registered host draws over a folder of a Workspace root — the
/// D36 §11 quest view — keyed by the view's id.
class WebworkViewTab extends WebworkPaneTab {
  /// The registered view's id (`WebworkPaneViewRegistry`).
  final String viewId;

  /// The root's absolute path.
  final String root;

  /// The folder's path relative to [root].
  final String path;

  WebworkViewTab({
    required this.viewId,
    required this.root,
    required this.path,
  });

  bool sameView(WebworkViewTab other) =>
      other.viewId == viewId && other.root == root && other.path == path;
}

/// The Settings page (D4 §5, W15) — the D3 §1.1 settings laid out as a page
/// in the editing area rather than squeezed into the side panel. One per
/// window: opening it again reveals the one already open.
class WebworkSettingsTab extends WebworkPaneTab {
  WebworkSettingsTab();
}

/// An open section tab: a section of an open document, with its own view
/// mode. The same section MAY be open in two panes — each is a distinct tab
/// instance (identity by reference) that views the one shared model (§2.2).
class WebworkTab extends WebworkPaneTab {
  /// The document this tab views.
  ///
  /// Read-only outside this library. It changes in exactly one case, D4 §4.4's
  /// Save as, where the open document moves to a new locator and keeps its
  /// model, its history and its tabs ([WebworkWorkspaceController.relocateDocument])
  /// — so the tab is the same tab, with the same identity and view mode, and
  /// not a new one that looks like it.
  String get documentLocator => _documentLocator;
  String _documentLocator;

  final String sectionId;

  /// The section this tab views, as a frame and its host name it.
  WebworkSectionTarget get target =>
      WebworkSectionTarget(_documentLocator, sectionId);

  WebworkTab({
    required String documentLocator,
    required this.sectionId,
    super.viewMode,
  }) : _documentLocator = documentLocator;
}

/// One editor pane: an ordered tab row with an active tab (§2.2).
class WebworkPane {
  final List<WebworkPaneTab> tabs;
  int activeIndex;

  /// The pane's share of the editing area's width, relative to the other
  /// panes' — what a separator drag moves (§2.2). Equal shares by default.
  double weight;

  WebworkPane({
    List<WebworkPaneTab>? tabs,
    this.activeIndex = 0,
    this.weight = 1,
  }) : tabs = tabs ?? [];

  /// The tab in front, whatever its kind.
  WebworkPaneTab? get activeItem =>
      (activeIndex >= 0 && activeIndex < tabs.length)
      ? tabs[activeIndex]
      : null;

  /// The tab in front when it is a **section** tab, else null — what every
  /// section command (format, structure, AI, print) acts on, so a file tab in
  /// front leaves them with nothing to act on rather than a wrong target.
  WebworkTab? get activeTab => switch (activeItem) {
    final WebworkTab tab => tab,
    _ => null,
  };

  /// The section tabs, in order.
  Iterable<WebworkTab> get sectionTabs => tabs.whereType<WebworkTab>();

  bool get isEmpty => tabs.isEmpty;
}

/// The multi-document workspace state model that drives the shell
/// (spec_app_shell §2). Holds the open documents, the 1–4 editor panes with
/// their tabs, the active pane, the activity area, and dirty tracking.
///
/// This is deliberately UI-framework-light: it extends [ChangeNotifier] but
/// contains no widgets, so the pane/tab/drag-and-drop logic is unit-testable
/// without a widget tree.
class WebworkWorkspaceController extends ChangeNotifier {
  /// Maximum number of side-by-side panes (§2.2: a 5th split is refused).
  static const int maxPanes = 4;

  /// The side panel's width before anybody drags it (§2.1).
  @visibleForTesting
  static const double defaultSidePanelWidth = 260;

  /// The narrowest side panel a drag leaves: the Explorer's rows need a
  /// headline's worth of room beside their indentation.
  @visibleForTesting
  static const double minSidePanelWidth = 180;

  /// The widest side panel a drag makes. The shell further caps it at half the
  /// window, so the editing area is never the smaller of the two.
  static const double maxSidePanelWidth = 640;

  /// The narrowest a pane separator drag leaves a pane.
  @visibleForTesting
  static const double minPaneWidth = 96;

  /// Open documents by locator, as **handles** rather than bare models.
  ///
  /// The handle is what carries the container revision the next save compares
  /// against; its `document` is the one model for that container while it is
  /// open — a merge after a lost race edits it in place (D2 §7).
  final Map<String, WebworkOpenDocument> _documents = {};
  final List<WebworkPane> _panes = [WebworkPane()];

  int _activePaneIndex = 0;
  WebworkActivityArea _activityArea = WebworkActivityArea.explorer;
  bool _sidePanelCollapsed = false;
  double _sidePanelWidth = defaultSidePanelWidth;
  WebworkOverlayCorner _overlayCorner = WebworkOverlayCorner.bottomRight;
  WebworkOverlayArrangement _overlayArrangement =
      WebworkOverlayArrangement.column;

  /// The open handles by locator.
  Map<String, WebworkOpenDocument> get openDocuments =>
      Map.unmodifiable(_documents);

  /// The open document models by locator — what navigation, search and the
  /// content views read.
  Map<String, WebworkDocument> get documents => {
    for (final e in _documents.entries) e.key: e.value.document,
  };

  /// The open documents as a **resolver**, for anything that follows a
  /// cross-document `$ref`.
  ///
  /// Live rather than a snapshot: [documents] builds a fresh map on every read,
  /// which is fine for a one-off but wrong in a render path called per frame,
  /// and wrong again for a resolver held across an `await` while another
  /// document opens.
  WebworkDocumentResolver get resolver => _OpenDocumentResolver(_documents);
  List<WebworkPane> get panes => List.unmodifiable(_panes);
  int get activePaneIndex => _activePaneIndex;
  WebworkPane get activePane => _panes[_activePaneIndex];
  WebworkActivityArea get activityArea => _activityArea;
  bool get sidePanelCollapsed => _sidePanelCollapsed;

  /// The side panel's width, a device setting (§2.1).
  double get sidePanelWidth => _sidePanelWidth;

  /// Sets the side panel's width, clamped to
  /// [minSidePanelWidth]..[maxSidePanelWidth].
  void setSidePanelWidth(double width) {
    final next = width.clamp(minSidePanelWidth, maxSidePanelWidth).toDouble();
    if (next == _sidePanelWidth) return;
    _sidePanelWidth = next;
    notifyListeners();
  }

  /// The corner the phone overlay cluster sits in, a device setting (§3.2).
  /// Lower right until somebody drags it.
  WebworkOverlayCorner get overlayCorner => _overlayCorner;

  void setOverlayCorner(WebworkOverlayCorner corner) {
    if (corner == _overlayCorner) return;
    _overlayCorner = corner;
    notifyListeners();
  }

  /// Whether the phone overlay cluster is a column or a row, a device setting
  /// (§3.2). A column until somebody holds it.
  WebworkOverlayArrangement get overlayArrangement => _overlayArrangement;

  void setOverlayArrangement(WebworkOverlayArrangement arrangement) {
    if (arrangement == _overlayArrangement) return;
    _overlayArrangement = arrangement;
    notifyListeners();
  }

  WebworkTab? get activeTab => activePane.activeTab;

  /// The tab in front of the active pane, whatever its kind.
  WebworkPaneTab? get activeItem => activePane.activeItem;

  /// The section tab of each document that was last in front, by locator —
  /// what a host that shows one document at a time renders for it (D12 §2.2:
  /// a Forge editor per document over the one session workspace).
  final Map<String, WebworkTab> _latestTabs = {};

  /// Records the tab in front as its document's latest on every change, so
  /// no mutating method has to remember to.
  @override
  void notifyListeners() {
    final tab = activeTab;
    if (tab != null) _latestTabs[tab.documentLocator] = tab;
    super.notifyListeners();
  }

  /// The section tab of [locator] that was last in front and is still open,
  /// else its first open section tab, else null.
  ///
  /// By the tab's current locator, so a Save as — which moves the tabs to the
  /// new locator — keeps the answer.
  WebworkTab? latestTabFor(String locator) {
    bool open(WebworkTab tab) =>
        tab.documentLocator == locator &&
        _panes.any((pane) => pane.tabs.any((t) => identical(t, tab)));
    for (final tab in _latestTabs.values) {
      if (open(tab)) return tab;
    }
    for (final pane in _panes) {
      for (final tab in pane.sectionTabs) {
        if (tab.documentLocator == locator) return tab;
      }
    }
    return null;
  }

  /// Puts [tab] in front of its pane and makes that pane the active one.
  /// False when [tab] is not open.
  bool activateTab(WebworkTab tab) {
    for (var p = 0; p < _panes.length; p++) {
      final at = _panes[p].tabs.indexWhere((t) => identical(t, tab));
      if (at == -1) continue;
      if (_activePaneIndex == p && _panes[p].activeIndex == at) return true;
      _panes[p].activeIndex = at;
      _activePaneIndex = p;
      notifyListeners();
      return true;
    }
    return false;
  }

  /// Whether [locator]'s document has unsaved work.
  ///
  /// A **projection of the document's own flag**, never a set the shell keeps.
  ///
  /// A stored set would be a second change-propagation channel — which D2 §8.2
  /// says does not exist — maintained by every mutating surface remembering to
  /// announce itself. That failure is silent and asymmetric: a surface that
  /// forgets loses the user's work at close time with no warning, and nothing
  /// can catch it, because "did not call a method" has no compile-time shape.
  ///
  /// Derived, there is nothing to remember. The document sets its own flag on
  /// every §2.3 mutation and the stores clear it on save.
  /// The locator [document] is open under, or null when it is not open here.
  ///
  /// By identity rather than by equality: two documents may legitimately hold
  /// the same sections — a merge view's base pane is exactly that — and the
  /// question here is *which open handle this is*, not which one it resembles.
  String? locatorOf(WebworkDocument document) {
    for (final entry in _documents.entries) {
      if (identical(entry.value.document, document)) return entry.key;
    }
    return null;
  }

  bool isDirty(String locator) => _documents[locator]?.document.dirty ?? false;

  Set<String> get dirtyDocuments => {
    for (final entry in _documents.entries)
      if (entry.value.document.dirty) entry.key,
  };

  bool get hasDirtyDocuments =>
      _documents.values.any((open) => open.document.dirty);

  /// The document a tab views, or `null` if it was closed.
  WebworkDocument? documentFor(WebworkTab tab) =>
      _documents[tab.documentLocator]?.document;

  /// The save handle for [locator], or `null` if it is not open.
  WebworkOpenDocument? handleFor(String locator) => _documents[locator];

  /// The section a tab views, or `null` if it no longer resolves.
  WebworkSection? sectionFor(WebworkTab tab) =>
      documentFor(tab)?.sections[tab.sectionId];

  /// The open document at [locator], or `null`.
  WebworkDocument? documentAt(String locator) => _documents[locator]?.document;

  /// The section [target] names, or `null` if it no longer resolves.
  WebworkSection? sectionAt(WebworkSectionTarget target) =>
      documentAt(target.documentLocator)?.sections[target.sectionId];

  // --- Documents -----------------------------------------------------------

  /// Registers [open] and reveals its root section as a tab in the active pane.
  /// Re-opening an already-open locator replaces the handle.
  void openDocument(WebworkOpenDocument open) {
    _documents[open.locator] = open;
    openSection(locator: open.locator, sectionId: open.document.rootId);
  }

  /// Moves the open document at [from] to [to]'s locator — D4 §4.4's Save as,
  /// whose converted copy "becomes the open document".
  ///
  /// [to] carries the **same model** as the handle it replaces (asserted), so
  /// nothing about what the user sees changes but the name: every tab on
  /// [from] stays where it is, in its pane, at its index, with its view mode,
  /// and now names [to]. The Explorer keeps the document where it was in the
  /// list. Nothing happens when [from] is not open.
  void relocateDocument(String from, WebworkOpenDocument to) {
    final previous = _documents[from];
    if (previous == null) return;
    assert(
      identical(previous.document, to.document),
      'a relocation keeps the model; a new model is an openDocument',
    );
    final entries = _documents.entries.toList();
    _documents.clear();
    for (final entry in entries) {
      if (entry.key == from) {
        _documents[to.locator] = to;
      } else if (entry.key != to.locator) {
        _documents[entry.key] = entry.value;
      }
    }
    for (final pane in _panes) {
      for (final tab in pane.tabs) {
        if (tab is WebworkTab && tab._documentLocator == from) {
          tab._documentLocator = to.locator;
        }
      }
    }
    notifyListeners();
  }

  /// Closes a document: drops the model and every tab referencing it. Empty
  /// panes collapse (except the last remaining pane).
  void closeDocument(String locator) {
    // No dirty bookkeeping: a closed document is not in [_documents], so the
    // projection stops reporting it by virtue of the close itself.
    _documents.remove(locator);
    _latestTabs.remove(locator);
    for (final pane in _panes) {
      pane.tabs.removeWhere(
        (t) => t is WebworkTab && t.documentLocator == locator,
      );
      pane.activeIndex = pane.tabs.isEmpty
          ? 0
          : pane.activeIndex.clamp(0, pane.tabs.length - 1);
    }
    _pruneEmptyPanes();
    notifyListeners();
  }

  // --- Tabs ----------------------------------------------------------------

  /// Opens [sectionId] of [locator] as a tab. If a tab for that section already
  /// exists in the target pane it is revealed instead of duplicated. When
  /// [split] is true a new pane is created first (subject to [maxPanes]).
  ///
  /// [newPaneAt] opens it in a new pane inserted at that index instead — a
  /// drop on a pane's edge (§2.2) — beside [paneIndex]. At [maxPanes] no pane
  /// is created and the section opens in [paneIndex].
  WebworkTab openSection({
    required String locator,
    required String sectionId,
    int? paneIndex,
    bool split = false,
    int? newPaneAt,
  }) {
    var targetIndex = paneIndex ?? _activePaneIndex;
    if (newPaneAt != null) {
      final created = _insertPane(newPaneAt, beside: targetIndex);
      if (created != -1) targetIndex = created;
    } else if (split) {
      final created = splitRight(sourcePaneIndex: targetIndex);
      if (created != -1) targetIndex = created;
    }
    final pane = _panes[targetIndex];
    final existing = pane.tabs.indexWhere(
      (t) =>
          t is WebworkTab &&
          t.documentLocator == locator &&
          t.sectionId == sectionId,
    );
    final WebworkTab tab;
    if (existing != -1) {
      tab = pane.tabs[existing] as WebworkTab;
      pane.activeIndex = existing;
    } else {
      tab = WebworkTab(documentLocator: locator, sectionId: sectionId);
      pane.tabs.add(tab);
      pane.activeIndex = pane.tabs.length - 1;
    }
    _activePaneIndex = targetIndex;
    notifyListeners();
    return tab;
  }

  /// Opens the file [path] of [root] (D36 §3.3): in [paneIndex] (default the
  /// active pane) — revealing the tab already showing it there — or, with
  /// [newTab], as a fresh tab beside the others even when one shows it.
  WebworkFileTab openFile({
    required String root,
    required String path,
    int? paneIndex,
    bool newTab = false,
  }) {
    final target = paneIndex ?? _activePaneIndex;
    final pane = _panes[target];
    final wanted = WebworkFileTab(root: root, path: path);
    final existing = newTab
        ? -1
        : pane.tabs.indexWhere(
            (t) => t is WebworkFileTab && t.sameFile(wanted),
          );
    final WebworkFileTab tab;
    if (existing != -1) {
      tab = pane.tabs[existing] as WebworkFileTab;
      pane.activeIndex = existing;
    } else {
      tab = wanted;
      pane.tabs.add(tab);
      pane.activeIndex = pane.tabs.length - 1;
    }
    _activePaneIndex = target;
    notifyListeners();
    return tab;
  }

  /// Opens the registered view [viewId] over the folder [path] of [root]
  /// (D36 §11), revealing the tab already showing it in the target pane.
  WebworkViewTab openView({
    required String viewId,
    required String root,
    required String path,
    int? paneIndex,
  }) {
    final target = paneIndex ?? _activePaneIndex;
    final pane = _panes[target];
    final wanted = WebworkViewTab(viewId: viewId, root: root, path: path);
    final existing = pane.tabs.indexWhere(
      (t) => t is WebworkViewTab && t.sameView(wanted),
    );
    final WebworkViewTab tab;
    if (existing != -1) {
      tab = pane.tabs[existing] as WebworkViewTab;
      pane.activeIndex = existing;
    } else {
      tab = wanted;
      pane.tabs.add(tab);
      pane.activeIndex = pane.tabs.length - 1;
    }
    _activePaneIndex = target;
    notifyListeners();
    return tab;
  }

  /// Opens the Settings page (D4 §5) in [paneIndex] (the active pane by
  /// default), or reveals it where it is already open — there is one per
  /// window, wherever it was put.
  WebworkSettingsTab openSettings({int? paneIndex}) {
    for (var p = 0; p < _panes.length; p++) {
      final at = _panes[p].tabs.indexWhere((t) => t is WebworkSettingsTab);
      if (at == -1) continue;
      _panes[p].activeIndex = at;
      _activePaneIndex = p;
      notifyListeners();
      return _panes[p].tabs[at] as WebworkSettingsTab;
    }
    final target = paneIndex ?? _activePaneIndex;
    final pane = _panes[target];
    final tab = WebworkSettingsTab();
    pane.tabs.add(tab);
    pane.activeIndex = pane.tabs.length - 1;
    _activePaneIndex = target;
    notifyListeners();
    return tab;
  }

  /// Closes the tab at [tabIndex] of [paneIndex]; closing a pane's last tab
  /// removes the pane (unless it is the only pane).
  void closeTab(int paneIndex, int tabIndex) {
    final pane = _panes[paneIndex];
    if (tabIndex < 0 || tabIndex >= pane.tabs.length) return;
    pane.tabs.removeAt(tabIndex);
    if (pane.activeIndex >= pane.tabs.length) {
      pane.activeIndex = pane.tabs.length - 1;
    }
    _pruneEmptyPanes();
    notifyListeners();
  }

  /// Reorders a tab within one pane (drag within a tab row, §2.2).
  void _reorderTab(int paneIndex, int from, int to) {
    final pane = _panes[paneIndex];
    if (from < 0 || from >= pane.tabs.length) return;
    final tab = pane.tabs.removeAt(from);
    final target = to.clamp(0, pane.tabs.length);
    pane.tabs.insert(target, tab);
    pane.activeIndex = target;
    notifyListeners();
  }

  /// Moves a tab from one pane to another (drag onto another pane, §2.2). When
  /// [toPaneIndex] equals [fromPaneIndex] this degrades to [_reorderTab]. Moving
  /// the last tab out of a pane removes that pane.
  void moveTab({
    required int fromPaneIndex,
    required int fromTabIndex,
    required int toPaneIndex,
    int? toTabIndex,
  }) {
    if (fromPaneIndex == toPaneIndex) {
      _reorderTab(
        fromPaneIndex,
        fromTabIndex,
        toTabIndex ?? _panes[toPaneIndex].tabs.length,
      );
      return;
    }
    final from = _panes[fromPaneIndex];
    if (fromTabIndex < 0 || fromTabIndex >= from.tabs.length) return;
    final tab = from.tabs.removeAt(fromTabIndex);
    if (from.activeIndex >= from.tabs.length) {
      from.activeIndex = from.tabs.length - 1;
    }
    // Removing a pane before the target shifts the target index left by one.
    // The source pane specifically: a pane just created for this move is
    // empty too, and is the one place the tab must not lose.
    var target = toPaneIndex;
    final removed = _removeIfEmpty(fromPaneIndex);
    if (removed != -1 && removed < target) target -= 1;
    final to = _panes[target];
    final insertAt = (toTabIndex ?? to.tabs.length).clamp(0, to.tabs.length);
    to.tabs.insert(insertAt, tab);
    to.activeIndex = insertAt;
    _activePaneIndex = target;
    notifyListeners();
  }

  // --- Panes ---------------------------------------------------------------

  /// Splits right of [sourcePaneIndex] (default active), creating an empty pane.
  /// Returns the new pane index, or -1 when already at [maxPanes].
  int splitRight({int? sourcePaneIndex}) {
    final source = sourcePaneIndex ?? _activePaneIndex;
    return _insertPane(source + 1, beside: source);
  }

  /// Inserts an empty pane at [at] and makes it active; answers its index, or
  /// -1 when already at [maxPanes] (§2.2: a 5th split is refused).
  ///
  /// The new pane takes half of [beside]'s width — the pane that was split —
  /// so every other pane keeps the width it had.
  int _insertPane(int at, {int? beside}) {
    if (_panes.length >= maxPanes) return -1;
    final index = at.clamp(0, _panes.length);
    final neighbour =
        _panes[(beside ?? (index == 0 ? 0 : index - 1)).clamp(
          0,
          _panes.length - 1,
        )];
    final half = neighbour.weight / 2;
    neighbour.weight = half;
    _panes.insert(index, WebworkPane(weight: half));
    _activePaneIndex = index;
    notifyListeners();
    return index;
  }

  /// Moves a tab into a new pane inserted at [at] — a tab dropped on a pane's
  /// edge (§2.2), [beside] being the pane whose edge it was. Answers false at
  /// [maxPanes], when nothing moves.
  ///
  /// A pane's only tab dropped on that pane's own edge is left alone: moving
  /// it would empty the pane it came from, which closes, and leave the same
  /// arrangement under a different width.
  bool moveTabToNewPane({
    required int fromPaneIndex,
    required int fromTabIndex,
    required int at,
    int? beside,
  }) {
    if (_panes.length >= maxPanes) return false;
    final from = _panes[fromPaneIndex];
    if (fromTabIndex < 0 || fromTabIndex >= from.tabs.length) return false;
    if (from.tabs.length == 1 &&
        (at == fromPaneIndex || at == fromPaneIndex + 1)) {
      return true;
    }
    final created = _insertPane(at, beside: beside);
    if (created == -1) return false;
    moveTab(
      fromPaneIndex: fromPaneIndex >= created
          ? fromPaneIndex + 1
          : fromPaneIndex,
      fromTabIndex: fromTabIndex,
      toPaneIndex: created,
      toTabIndex: 0,
    );
    return true;
  }

  /// Moves the separator in front of pane [paneIndex] by [delta] logical
  /// pixels in an editing area [width] wide (§2.2): the panes either side of
  /// it trade width, and neither drops below [minPaneWidth] — or half their
  /// combined width, where the two together are narrower than that allows.
  void resizePanes(int paneIndex, double delta, double width) {
    if (paneIndex <= 0 || paneIndex >= _panes.length || width <= 0) return;
    final left = _panes[paneIndex - 1];
    final right = _panes[paneIndex];
    final total = _panes.fold<double>(0, (sum, p) => sum + p.weight);
    final pair = left.weight + right.weight;
    final floor = (minPaneWidth / width * total).clamp(0, pair / 2).toDouble();
    final next = (left.weight + delta / width * total)
        .clamp(floor, pair - floor)
        .toDouble();
    if (next == left.weight) return;
    left.weight = next;
    right.weight = pair - next;
    notifyListeners();
  }

  void setActivePane(int paneIndex) {
    if (paneIndex < 0 || paneIndex >= _panes.length) return;
    _activePaneIndex = paneIndex;
    notifyListeners();
  }

  void setActiveTab(int paneIndex, int tabIndex) {
    final pane = _panes[paneIndex];
    if (tabIndex < 0 || tabIndex >= pane.tabs.length) return;
    _activePaneIndex = paneIndex;
    pane.activeIndex = tabIndex;
    notifyListeners();
  }

  // --- Activity panel ------------------------------------------------------

  /// Selects an activity area; clicking the active area again collapses the
  /// side panel (§2.1).
  void setActivityArea(WebworkActivityArea area) {
    if (_activityArea == area && !_sidePanelCollapsed) {
      _sidePanelCollapsed = true;
    } else {
      _activityArea = area;
      _sidePanelCollapsed = false;
    }
    notifyListeners();
  }

  // --- View mode & dirty ---------------------------------------------------

  void setViewMode(WebworkPaneTab tab, WebworkViewMode mode) {
    tab.viewMode = mode;
    notifyListeners();
  }

  /// Reports that [locator]'s document was written, so the derived dirty view
  /// repaints.
  ///
  /// **Not a state change** — the store cleared `WebworkDocument.dirty` inside
  /// the save, and [isDirty] reads that. What this supplies is the one thing
  /// the flag's clearing does not: a notification. Every other transition is
  /// carried by the §8.2 stream, because every other transition IS a mutation;
  /// "was persisted" is not a change to the document, so §8.2 has nothing to
  /// say about it and there is exactly one place — the save flow — that knows.
  void documentSaved(String locator) {
    if (_documents.containsKey(locator)) notifyListeners();
  }

  // --- Persistence (§2.2) ---------------------------------------------------

  /// The arrangement as it stands, for device settings.
  WebworkWorkspaceLayout get layout => WebworkWorkspaceLayout(
    sidePanelWidth: _sidePanelWidth,
    overlayCorner: _overlayCorner,
    overlayArrangement: _overlayArrangement,
    documents: _documents.keys.toList(),
    activePane: _activePaneIndex,
    panes: [
      for (final pane in _panes)
        WebworkPaneLayout(
          weight: pane.weight,
          activeIndex: pane.activeIndex,
          tabs: [
            for (final tab in pane.tabs)
              switch (tab) {
                WebworkTab() => WebworkSectionTabLayout(
                  document: tab.documentLocator,
                  section: tab.sectionId,
                  viewMode: tab.viewMode,
                ),
                WebworkFileTab() => WebworkFileTabLayout(
                  root: tab.root,
                  path: tab.path,
                  viewMode: tab.viewMode,
                ),
                WebworkViewTab() => WebworkViewTabLayout(
                  viewId: tab.viewId,
                  root: tab.root,
                  path: tab.path,
                ),
                WebworkSettingsTab() => const WebworkSettingsTabLayout(),
              },
          ],
        ),
    ],
  );

  /// D4 §5's "Reset pane layout": the arrangement back to the shell's
  /// defaults, with nothing closed.
  ///
  /// The panes become one, holding every tab in pane order — a section open in
  /// two panes keeps one tab, the first — with the active tab still active;
  /// the side panel goes back to [defaultSidePanelWidth] and the phone overlay
  /// cluster to the lower right, as a column. Documents stay open, because a
  /// reset that closed them would discard unsaved work to tidy a screen.
  void resetLayout() {
    final active = activeItem;
    final tabs = <WebworkPaneTab>[];
    for (final pane in _panes) {
      for (final tab in pane.tabs) {
        if (!tabs.any((kept) => _sameTarget(kept, tab))) tabs.add(tab);
      }
    }
    var activeIndex = 0;
    if (active != null) {
      final index = tabs.indexWhere((tab) => _sameTarget(tab, active));
      if (index >= 0) activeIndex = index;
    }
    _panes
      ..clear()
      ..add(WebworkPane(tabs: tabs, activeIndex: activeIndex));
    _activePaneIndex = 0;
    _sidePanelWidth = defaultSidePanelWidth;
    _overlayCorner = WebworkOverlayCorner.bottomRight;
    _overlayArrangement = WebworkOverlayArrangement.column;
    notifyListeners();
  }

  /// Takes the documents a restore re-opened and lays out [layout]'s panes
  /// over them (§2.2).
  ///
  /// A tab whose document did not re-open, or whose section the document no
  /// longer holds, is dropped; a pane left with no tab goes with it, and the
  /// active tab and pane follow what remains. [opened] is registered whatever
  /// the workspace holds — but the panes are replaced only while they are
  /// all empty: a user who opened something while the start was still
  /// reading its settings has arranged the area already, and that wins over
  /// the arrangement remembered from last time.
  ///
  /// A file or view tab is kept when [fileExists] says its target still
  /// exists, and dropped otherwise; with no [fileExists] — a root that
  /// registered no Workspace browser — every file and view tab is dropped,
  /// since nothing could draw it (D36 §5.4).
  void restoreLayout(
    Iterable<WebworkOpenDocument> opened,
    WebworkWorkspaceLayout layout, {
    bool Function(String root, String path)? fileExists,
  }) {
    for (final open in opened) {
      _documents[open.locator] = open;
    }
    if (layout.sidePanelWidth case final width?) {
      _sidePanelWidth = width
          .clamp(minSidePanelWidth, maxSidePanelWidth)
          .toDouble();
    }
    if (layout.overlayCorner case final corner?) _overlayCorner = corner;
    if (layout.overlayArrangement case final arrangement?) {
      _overlayArrangement = arrangement;
    }
    if (_panes.every((pane) => pane.isEmpty)) {
      final restored = <WebworkPane>[];
      var activePane = 0;
      for (var p = 0; p < layout.panes.length; p++) {
        if (restored.length == maxPanes) break;
        final remembered = layout.panes[p];
        final tabs = <WebworkPaneTab>[];
        var active = 0;
        for (var t = 0; t < remembered.tabs.length; t++) {
          final WebworkPaneTab? tab = switch (remembered.tabs[t]) {
            final WebworkSectionTabLayout tab
                when _documents[tab.document]?.document.sections.containsKey(
                      tab.section,
                    ) ??
                    false =>
              WebworkTab(
                documentLocator: tab.document,
                sectionId: tab.section,
                viewMode: tab.viewMode,
              ),
            final WebworkFileTabLayout tab
                when fileExists?.call(tab.root, tab.path) ?? false =>
              WebworkFileTab(
                root: tab.root,
                path: tab.path,
                viewMode: tab.viewMode,
              ),
            final WebworkViewTabLayout tab
                when fileExists?.call(tab.root, tab.path) ?? false =>
              WebworkViewTab(
                viewId: tab.viewId,
                root: tab.root,
                path: tab.path,
              ),
            WebworkSettingsTabLayout() => WebworkSettingsTab(),
            _ => null,
          };
          if (tab == null) continue;
          if (t <= remembered.activeIndex) active = tabs.length;
          tabs.add(tab);
        }
        if (tabs.isEmpty) continue;
        if (p <= layout.activePane) activePane = restored.length;
        restored.add(
          WebworkPane(
            tabs: tabs,
            activeIndex: active.clamp(0, tabs.length - 1),
            weight: remembered.weight,
          ),
        );
      }
      if (restored.isNotEmpty) {
        _panes
          ..clear()
          ..addAll(restored);
        _activePaneIndex = activePane.clamp(0, restored.length - 1);
      }
    }
    notifyListeners();
  }

  // --- Internal ------------------------------------------------------------

  /// Whether [a] and [b] show the same thing — the duplicate test of
  /// [resetLayout].
  static bool _sameTarget(WebworkPaneTab a, WebworkPaneTab b) =>
      switch ((a, b)) {
        (final WebworkTab a, final WebworkTab b) =>
          a.documentLocator == b.documentLocator && a.sectionId == b.sectionId,
        (final WebworkFileTab a, final WebworkFileTab b) => a.sameFile(b),
        (final WebworkViewTab a, final WebworkViewTab b) => a.sameView(b),
        (WebworkSettingsTab(), WebworkSettingsTab()) => true,
        _ => false,
      };

  /// Removes the pane at [index] when it is empty and not the last pane.
  /// Returns [index] when it was removed, -1 otherwise. Adjusts
  /// [_activePaneIndex].
  int _removeIfEmpty(int index) {
    if (_panes.length <= 1 || !_panes[index].isEmpty) return -1;
    _panes.removeAt(index);
    if (_activePaneIndex >= _panes.length) {
      _activePaneIndex = _panes.length - 1;
    } else if (_activePaneIndex > index) {
      _activePaneIndex -= 1;
    }
    return index;
  }

  /// Removes the first empty pane (never the last pane). Returns its former
  /// index, or -1 if none was removed. Adjusts [_activePaneIndex].
  int _pruneEmptyPanes() {
    if (_panes.length <= 1) return -1;
    final index = _panes.indexWhere((p) => p.isEmpty);
    if (index == -1) return -1;
    _panes.removeAt(index);
    if (_activePaneIndex >= _panes.length) {
      _activePaneIndex = _panes.length - 1;
    } else if (_activePaneIndex > index) {
      _activePaneIndex -= 1;
    }
    return index;
  }
}

/// The live view behind [WebworkWorkspaceController.resolver]: reads the
/// controller's own handle map, so a document opened after the resolver was
/// handed out resolves through it.
class _OpenDocumentResolver implements WebworkDocumentResolver {
  final Map<String, WebworkOpenDocument> _documents;

  const _OpenDocumentResolver(this._documents);

  @override
  WebworkDocument? documentAt(String locator) => _documents[locator]?.document;

  @override
  String? locatorOf(WebworkDocument document) {
    for (final entry in _documents.entries) {
      if (identical(entry.value.document, document)) return entry.key;
    }
    return null;
  }
}
