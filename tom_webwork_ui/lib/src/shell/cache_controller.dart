/// The D3 §3 cache's two device settings, where the shell and the composition
/// root meet.
///
/// The cache is the root's: which medium holds it, whether the platform has a
/// secret store to keep a key in, and where device settings are written are
/// all decisions the shell may not make (S26). So this holds the values and
/// three callbacks, as [WebworkPreferencesController] does for the theme.
library;

import 'package:flutter/foundation.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// Holds the cache settings and reports changes to them.
class WebworkCacheController extends ChangeNotifier {
  WebworkCacheController({
    WebworkCacheSettings settings = const WebworkCacheSettings(),
    this.persist,
    this.clear,
    this.heldBytes,
    this.location,
  }) : _settings = settings;

  /// Where the cache is kept on this device, for the section to show (D4 §5
  /// "cache location"), or null when the root does not say.
  final String? location;

  /// Puts the settings into effect and writes them to device settings,
  /// answering whether the write landed.
  Future<bool> Function(WebworkCacheSettings)? persist;

  /// Empties the cache.
  Future<void> Function()? clear;

  /// How much the cache holds now.
  Future<int> Function()? heldBytes;

  WebworkCacheSettings get settings => _settings;
  WebworkCacheSettings _settings;

  /// Takes settings that were **read**, without writing them back.
  void adopt(WebworkCacheSettings next) {
    if (_settings == next) return;
    _settings = next;
    notifyListeners();
  }

  /// Takes settings the **user chose**. Kept even when the write is refused:
  /// the cache is already running under them.
  Future<bool> apply(WebworkCacheSettings next) async {
    _settings = next;
    notifyListeners();
    final write = persist;
    return write == null ? false : await write(next);
  }

  /// Empties the cache and reports, so a surface showing its size re-reads.
  Future<void> clearCache() async {
    await clear?.call();
    notifyListeners();
  }
}
