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
import 'package:tom_webwork_views/tom_webwork_views.dart';

void main() {
  final keys = WebworkKeyController(
    provider: WebworkMemoryKeyRegistry(),
    store: WebworkInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    // No storage backends here: which exist is a root's decision (D3 §5).
    lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
    keys: keys,
  );

  // The one call every composition root makes. After it, `text`, `todo`,
  // `kanban`, `spreadsheet`, `calendar`, `script` and `password` sections
  // render through their real bodies, and the annotation panel can add a todo
  // or an appointment.
  registerWebworkContentViews(app);

  runApp(MaterialApp(
    home: WebworkAppScope(state: app, child: const WebworkShell()),
  ));
}
