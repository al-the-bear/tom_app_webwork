/// The Forge-hosted Webwork application (D12 §1.2): a Tom Forge shell with
/// Webwork registered in it.
///
/// ```bash
/// flutter run -d macos                                   # pick a folder
/// flutter run -d macos --dart-entrypoint-args ~/notes.webwork.zip
/// ```
///
/// Arguments are documents (or folder bundles) to open once the shell is up.
library;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';

import 'webwork_forge_example.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  // D12 §5: this application's own device settings container, in its own
  // app-support directory — never the standalone app's, which a sandboxed
  // macOS app cannot reach, and never Forge's configuration.
  final support = await getApplicationSupportDirectory();
  final preferences = ForgePreferencesService.instance;
  if (!preferences.isLoaded) await preferences.load();
  runApp(WebworkForgeExampleApp(
    settingsDirectory: support.path,
    open: arguments,
  ));
}
