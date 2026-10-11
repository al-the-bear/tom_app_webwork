/// The compiled form of the `## Example` section in `../README.md`.
///
/// The `dart` fence in that section appears here verbatim, and
/// `tom_webwork_core`'s `wonecodeprpb4_package_readme_test.dart` fails if it
/// stops doing so — a snippet that is only displayed has not been shown to
/// compile.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';

Future<void> main() async {
  final keys = WebworkKeyController(
    provider: WebworkMemoryKeyRegistry(),
    store: WebworkInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
    keys: keys,
  );

  // The browser keeps its roots, filters and presets through a writer the
  // root binds to its device settings; with none, they last for the session.
  final browser = WebworkWorkspaceBrowser();
  await browser.addRoot('/Users/me/notes');

  // After this call the activity rail carries Workspace, and a file opened
  // from its tree is a tab in the editing area.
  registerWebworkWorkspace(app, browser: browser);

  runApp(MaterialApp(
    home: WebworkAppScope(state: app, child: const WebworkShell()),
  ));
}
