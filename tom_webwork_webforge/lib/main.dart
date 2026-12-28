/// Webforge (D37 §1.2): Tom Forge with the Webwork full-screen application.
///
/// ```bash
/// flutter run -d macos                                   # pick a folder
/// flutter run -d macos --dart-entrypoint-args --workspace=$HOME/notes
/// flutter run -d macos --dart-entrypoint-args $HOME/notes/handbook.webwork.zip
/// ```
library;

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart'
    show tomSetReaderTimeZone;
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart'
    show webworkInstallAuthorization, webworkInstallTextResources;
import 'package:tom_webwork_script_editor/tom_webwork_script_editor.dart';

import 'generated/summary_scopes.g.dart';
import 'webforge.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  // The texts the components read when they are constructed, and the
  // authorization file their elements are declared in: the assembled files
  // of the packages this application mounts (buildkit :tom-resources) —
  // Forge's shell and suite as Tom Forge mounts them, and Webwork's.
  await webworkInstallTextResources(
    'assets/resources/tom_webwork_webforge_en.json',
  );
  // The reader's time zone, the device's: a time a text formats reads in it,
  // as the calendar's days do (D9 §3.2). The time-zone database is set up
  // with it (fetched in a browser).
  await tomSetReaderTimeZone();
  await webworkInstallAuthorization(
    'assets/resources/tom_webwork_webforge_auth.json',
  );
  // This application's own directory: Webwork's device state for Webforge
  // lives here, beside nothing of the standalone app's and nothing of
  // Forge's configuration.
  final data = await getApplicationSupportDirectory();
  // D35 §6: opened before the first frame, so an agent tool call in the first
  // frames lands in the persisted stream.
  final audit = await openWebworkAuditLog(data.path);
  // D33 §3.3: the summary scope is registered once, at start-up, and proved to
  // analyse before any section is offered the editor.
  final scriptEditor = await openWebworkDartScriptEditor(
    initializeScopes: SummaryScopes.initialize,
  );
  // D3 §1.1: the device file, read once and handed to the settings container
  // too — one object per file.
  final device = TomDeviceSettings(
    locator: '${data.path}/${WebworkDeviceKeys.fileName}',
    storage: const TomLocalFileSystemStorage(),
  );
  await device.load();
  // D34 §4.1: the process's one formula backend, chosen before any sheet is
  // evaluated. Webforge owns the process, so Webforge chooses.
  final formulaBackend = selectWebworkFormulaBackend(device);
  runApp(
    WebforgeApp(
      launch: WebforgeLaunch.parse(arguments),
      extensions: webforgeExtensions(
        dataDirectory: data.path,
        device: device,
        scriptEditor: scriptEditor,
        auditLog: audit,
        formulaBackend: formulaBackend,
      ),
    ),
  );
}
