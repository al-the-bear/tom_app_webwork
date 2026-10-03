/// The D3 §1.1 **device** scope as the Settings area's "This device" tab sees
/// it (D4 §5), where the shell and the composition root meet.
///
/// The file is the root's: where it is, and whether the build keeps one at
/// all, are decisions the shell may not make (S26) — the desktop root keeps
/// `device.webwork.yaml` in the app-support directory, the browser root keeps
/// none. So this holds what the tab shows and the callbacks the root binds,
/// as [WebworkPreferencesController] does for the roaming group.
///
/// It carries the one key no other controller owns: the device **theme**
/// (`appearanceThemeMode`), the per-device override of the roaming
/// `preferences.themeMode`. The cache, the log and the layout keep their own
/// controllers; this is not a second home for them.
library;

import 'package:flutter/foundation.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// The device scope's location and the device theme.
class WebworkDeviceSettingsController extends ChangeNotifier {
  WebworkDeviceSettingsController({this.location, this.persistThemeOverride});

  /// Where this device's settings file is, or null when the build keeps none
  /// — in which case the "This device" tab says that nothing on it survives
  /// the session.
  final String? location;

  /// Whether the build keeps a device settings file.
  bool get keepsFile => location != null;

  /// Writes the device theme (null removes it), answering whether it landed.
  /// Null for a build that keeps no device file — the theme override is then
  /// not offered at all, since a device value nothing can keep overrides
  /// nothing past the session.
  Future<bool> Function(WebworkThemeMode? mode)? persistThemeOverride;

  /// This device's theme, or null when the roaming theme applies.
  WebworkThemeMode? get themeOverride => _themeOverride;
  WebworkThemeMode? _themeOverride;

  /// The theme in force: the device's when it states one, the roaming
  /// [roaming] otherwise.
  WebworkThemeMode effectiveTheme(WebworkThemeMode roaming) =>
      _themeOverride ?? roaming;

  /// Takes a device theme that was **read**, without writing it back.
  void adoptThemeOverride(WebworkThemeMode? mode) {
    if (_themeOverride == mode) return;
    _themeOverride = mode;
    notifyListeners();
  }

  /// Takes a device theme the **user chose**; null hands the theme back to
  /// the roaming setting. Applied before it is written and kept when the
  /// write is refused, like every setting here.
  Future<bool> applyThemeOverride(WebworkThemeMode? mode) async {
    _themeOverride = mode;
    notifyListeners();
    final write = persistThemeOverride;
    return write == null ? false : await write(mode);
  }
}
