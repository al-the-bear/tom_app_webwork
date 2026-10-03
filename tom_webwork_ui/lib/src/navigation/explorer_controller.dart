import 'package:flutter/foundation.dart';

import 'tree.dart';

/// The Explorer's own view state (D4 §6.1, W2): which nodes are folded, which
/// sections are selected, whether the two sub-panels are open, and which tab
/// was last revealed.
///
/// Held by [WebworkAppState] rather than by the panel, because the panel is
/// rebuilt from nothing every time the side panel switches area or the phone
/// drawer closes — and a tree that unfolds everything again whenever the user
/// glances at Search is a tree nobody folds twice.
///
/// **A selection lives in one document.** Every bulk operation the selection
/// feeds — categories, delete — is one D2 §7 undo group, and a group belongs
/// to one document's history. A selection spanning two documents would need
/// two entries for one gesture, so extending into another document starts a
/// new selection there instead.
class WebworkExplorerController extends ChangeNotifier {
  final Set<String> _folded = {};
  final Set<String> _selected = {};
  String? _selectionLocator;
  String? _anchor;
  (String, String)? _revealed;
  bool _tocExpanded = true;
  bool _locationsExpanded = true;

  /// The fold key of [node] in the tree of [locator]: its path of section ids.
  ///
  /// A path rather than a section id, because one section can sit in several
  /// places and folding it in one of them should not fold the others.
  static String nodeKey(String locator, WebworkTreeNode node) =>
      '$locator|${node.path.join('/')}';

  bool isFolded(String locator, WebworkTreeNode node) =>
      _folded.contains(nodeKey(locator, node));

  void toggleFold(String locator, WebworkTreeNode node) {
    final key = nodeKey(locator, node);
    if (!_folded.remove(key)) _folded.add(key);
    notifyListeners();
  }

  /// The document the selection is in, or null when nothing is selected.
  String? get selectionLocator => _selectionLocator;

  /// The selected section ids, all in [selectionLocator].
  Set<String> get selection => Set.unmodifiable(_selected);

  bool isSelected(String locator, String sectionId) =>
      _selectionLocator == locator && _selected.contains(sectionId);

  /// Selects [sectionId] alone — a plain click.
  void select(String locator, String sectionId) {
    _replace(locator, {sectionId});
    _anchor = sectionId;
    notifyListeners();
  }

  /// Adds or removes [sectionId] — ⌘/Ctrl-click.
  void toggleSelected(String locator, String sectionId) {
    if (_selectionLocator != locator) {
      _replace(locator, {sectionId});
    } else if (!_selected.remove(sectionId)) {
      _selected.add(sectionId);
    }
    _anchor = sectionId;
    if (_selected.isEmpty) _selectionLocator = null;
    notifyListeners();
  }

  /// Selects every section between the anchor and [sectionId] in [visible], the
  /// document's rows in the order they are drawn — ⇧-click.
  ///
  /// Without an anchor in this document it is a plain select.
  void selectRange(String locator, String sectionId, List<String> visible) {
    final anchor = _selectionLocator == locator ? _anchor : null;
    final from = anchor == null ? -1 : visible.indexOf(anchor);
    final to = visible.indexOf(sectionId);
    if (from == -1 || to == -1) {
      select(locator, sectionId);
      return;
    }
    final (lo, hi) = from <= to ? (from, to) : (to, from);
    _replace(locator, visible.sublist(lo, hi + 1).toSet());
    notifyListeners();
  }

  void clearSelection() {
    if (_selected.isEmpty) return;
    _replace(null, const {});
    _anchor = null;
    notifyListeners();
  }

  void _replace(String? locator, Set<String> ids) {
    _selectionLocator = ids.isEmpty ? null : locator;
    _selected
      ..clear()
      ..addAll(ids);
  }

  /// D4 §6.1 reveal-on-activate: when the active tab is not the one last
  /// revealed, unfold the ancestors of its section in [trail] and select it.
  ///
  /// Answers whether anything was revealed, so the panel knows to scroll.
  /// Called from a build, so it does **not** notify — the build that called it
  /// is the one that draws the result.
  bool revealIfChanged(
    String locator,
    String sectionId,
    List<WebworkTreeNode> trail,
  ) {
    final key = (locator, sectionId);
    if (_revealed == key) return false;
    _revealed = key;
    for (final ancestor in trail.take(trail.length - 1)) {
      _folded.remove(nodeKey(locator, ancestor));
    }
    _replace(locator, {sectionId});
    _anchor = sectionId;
    return true;
  }

  /// Drops what belongs to documents no longer open. Called from a build, so
  /// it does not notify.
  void retain(Iterable<String> openLocators) {
    final open = openLocators.toSet();
    _folded.removeWhere((key) => !open.contains(key.split('|').first));
    if (_selectionLocator != null && !open.contains(_selectionLocator)) {
      _replace(null, const {});
      _anchor = null;
    }
    if (_revealed != null && !open.contains(_revealed!.$1)) _revealed = null;
  }

  /// Forgets selected ids the document no longer holds — after a delete.
  void prune(String locator, bool Function(String sectionId) holds) {
    if (_selectionLocator != locator) return;
    _selected.removeWhere((id) => !holds(id));
    if (_selected.isEmpty) _selectionLocator = null;
  }

  /// Whether the TOC sub-panel is open (W2).
  bool get tocExpanded => _tocExpanded;

  void toggleToc() {
    _tocExpanded = !_tocExpanded;
    notifyListeners();
  }

  /// Whether the LOCATIONS section lists its rows (W2).
  bool get locationsExpanded => _locationsExpanded;

  void toggleLocations() {
    _locationsExpanded = !_locationsExpanded;
    notifyListeners();
  }
}
