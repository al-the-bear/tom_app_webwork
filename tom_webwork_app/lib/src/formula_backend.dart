import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// The backend [id] names: the interpreter for `d4rt`, native for anything
/// else — absent, unknown or misspelt alike, since native is the D34 §4.2
/// default and the only backend that has passed the §4.5 gate.
FormulaEvaluationBackend webworkFormulaBackendFor(String? id) =>
    id == D4rtFormulaBackend.backendId
        ? D4rtFormulaBackend()
        : const NativeFormulaBackend();

/// D34 §4.1: the desktop root's one backend, chosen at composition time.
///
/// Takes this device's settings file as read — before the first frame, so no
/// sheet is ever evaluated by a backend the process then abandons — makes the
/// backend it names the process's, and answers the choice the Settings area
/// edits. The file is the root's one object for it: the choice is recorded
/// through the same writer queue as every other device key.
WebworkDesktopFormulaBackendChoice selectWebworkFormulaBackend(
  TomDeviceSettings device,
) {
  final backend = webworkFormulaBackendFor(device.formulaBackend);
  useFormulaBackend(backend);
  return WebworkDesktopFormulaBackendChoice(device, active: backend.id);
}

/// The choice over this device's settings file.
class WebworkDesktopFormulaBackendChoice
    implements WebworkFormulaBackendChoice {
  WebworkDesktopFormulaBackendChoice(this._device, {required this.active});

  final TomDeviceSettings _device;

  @override
  final String active;

  @override
  String get selected => _device.formulaBackend ?? NativeFormulaBackend.backendId;

  /// Native is recorded as nothing, so a device set back to the default has
  /// the file it would have had if nobody had touched it. Written through the
  /// file's queue, so it is never refused for a head another writer of the
  /// same file moved.
  @override
  Future<bool> select(String id) async {
    try {
      _device.formulaBackend =
          id == NativeFormulaBackend.backendId ? null : id;
      await _device.save(message: 'Set the Webwork formula backend');
      return true;
    } on TomStorageException {
      return false;
    }
  }
}
