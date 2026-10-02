import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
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
/// Reads this device's settings file — before the first frame, so no sheet is
/// ever evaluated by a backend the process then abandons — makes the backend it
/// names the process's, and answers the choice the Settings area edits.
Future<WebworkDesktopFormulaBackendChoice> selectWebworkFormulaBackend(
  String dataDirectory, {
  WebworkStorage storage = const WebworkLocalFileSystemStorage(),
}) async {
  final device = WebworkDeviceSettings(
    locator: '$dataDirectory/${WebworkDeviceSettings.fileName}',
    storage: storage,
  );
  await device.load();
  final backend = webworkFormulaBackendFor(device.formulaBackend);
  webworkUseFormulaBackend(backend);
  return WebworkDesktopFormulaBackendChoice(device, active: backend.id);
}

/// The choice over this device's settings file.
class WebworkDesktopFormulaBackendChoice
    implements WebworkFormulaBackendChoice {
  WebworkDesktopFormulaBackendChoice(this._device, {required this.active});

  final WebworkDeviceSettings _device;

  @override
  final String active;

  @override
  String get selected => _device.formulaBackend ?? NativeFormulaBackend.backendId;

  /// Re-reads the file first: the settings layer writes the same file after
  /// the first frame (the log's location), and a save over a stale head is
  /// refused. Native is recorded as nothing, so a device set back to the
  /// default has the file it would have had if nobody had touched it.
  @override
  Future<bool> select(String id) async {
    try {
      await _device.load();
      _device.formulaBackend =
          id == NativeFormulaBackend.backendId ? null : id;
      await _device.save(message: 'Set the Webwork formula backend');
      return true;
    } on WebworkStorageException {
      return false;
    }
  }
}
