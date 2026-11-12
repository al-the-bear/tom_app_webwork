/// The D3 §1.2 roaming `preferences` group, where the shell and the
/// composition root meet.
///
/// Every other §1.2 group lives on the controller that *uses* it — `sync` on
/// `WebworkSyncController`, `identity` and `collaboration` on the annotation
/// controller, `ai` on the AI controller — and the settings panel's section
/// writes through that. `preferences` has no such controller, because its
/// consumer is the **root**: the theme is applied to the `MaterialApp`, which
/// is above the shell and outside it.
///
/// So this is the meeting point rather than a home for behaviour. The root
/// adopts what it read and listens for changes; the panel applies what the user
/// chose. Without it the root would have to hand the panel a setter and the
/// panel would have to find the root, which is two couplings where one value
/// does.
library;

import 'package:flutter/foundation.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// Holds the roaming preferences and reports changes to them.
class WebworkPreferencesController extends ChangeNotifier {
  WebworkPreferencesController({
    WebworkRoamingPreferences preferences = WebworkRoamingPreferences.defaults,
    this.persist,
  }) : _preferences = preferences;

  /// Writes the group to wherever this build keeps settings, answering whether
  /// it landed.
  ///
  /// Null when the build persists nothing, or before its container is open —
  /// the browser root until its settings passphrase is typed (D3 §1.4). Null
  /// and "the write was refused" are
  /// deliberately the same answer to the panel (`false`), because they are the
  /// same answer to the user: the preference is live and will not survive a
  /// restart.
  Future<bool> Function(WebworkRoamingPreferences)? persist;

  WebworkRoamingPreferences get preferences => _preferences;
  WebworkRoamingPreferences _preferences;

  /// Takes a group that was **read**, without writing it back.
  ///
  /// The split `WebworkSyncController` makes, for the reason it makes it:
  /// hydrating through the persisting path would author a settings revision on
  /// every launch, so a user who never opened the panel would still commit one
  /// — and on a shared location, a conflict — purely by starting the app.
  void adopt(WebworkRoamingPreferences next) {
    if (_preferences == next) return;
    _preferences = next;
    notifyListeners();
  }

  /// Takes a group the **user chose**, and writes it back.
  ///
  /// Applied before it is written, and kept even when the write fails: a theme
  /// the user just picked should change the screen whether or not there is
  /// anywhere to remember it. The returned bool is what the section renders as
  /// "applied, but not saved".
  Future<bool> apply(WebworkRoamingPreferences next) async {
    _preferences = next;
    notifyListeners();
    final write = persist;
    return write == null ? false : await write(next);
  }
}
