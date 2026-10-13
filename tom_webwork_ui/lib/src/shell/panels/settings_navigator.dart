/// Which part of the Settings page (D4 §5) to show — the link between the
/// table of contents in the side panel (or the phone's drawer) and the page
/// in the editing area.
library;

import 'package:flutter/widgets.dart';

import 'settings_scope.dart';

/// The page's current tab and a pending request to bring one section into
/// view. The table of contents writes it; the page reads it.
class WebworkSettingsNavigator extends ChangeNotifier {
  WebworkSettingsScope _scope = WebworkSettingsScope.synced;
  String? _pending;
  final Map<String, GlobalKey> _keys = {};

  /// The tab the page shows: "My settings" first (D4 §5).
  WebworkSettingsScope get scope => _scope;

  /// The section to bring into view, until the page has done so.
  String? get pendingSection => _pending;

  /// The key the page puts on section [id], so it can be scrolled to.
  GlobalKey keyFor(String id) =>
      _keys.putIfAbsent(id, () => GlobalKey(debugLabel: 'settings $id'));

  /// Shows [scope]'s tab.
  void showScope(WebworkSettingsScope scope) {
    if (_scope == scope) return;
    _scope = scope;
    notifyListeners();
  }

  /// Shows section [id] of [scope]'s tab.
  void reveal(WebworkSettingsScope scope, String id) {
    _scope = scope;
    _pending = id;
    notifyListeners();
  }

  /// The page has shown [id].
  void revealed(String id) {
    if (_pending == id) _pending = null;
  }
}
