/// The compiled form of the `## Example` section in `../README.md`.
///
/// Every `dart` fence in that section appears here verbatim, and
/// `tom_webwork_core`'s `wonecodeprpb4_package_readme_test.dart` fails if it
/// stops doing so — a snippet that is only displayed has not been shown to
/// compile.
library;

import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// Builds the editor a Forge shell hosts for one open Webwork document.
///
/// The `app` is the ordinary [WebworkAppState] a standalone build assembles —
/// the adapter picks no implementations of its own, so which storage backends
/// and which content views exist stays a composition-root decision.
ForgeWebworkEditor hostWebworkInForge(String locator) {
  final keys = WebworkKeyController(
    provider: WebworkMemoryKeyRegistry(),
    store: InMemoryWebworkKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
    keys: keys,
  );

  // The editor is bound to a document, not to the workspace: D2 §7 scopes the
  // undo history to a document, so one editor per open locator is what keeps
  // Ctrl-Z in one Forge tab from reversing an edit made in another.
  final editor = ForgeWebworkEditor(app: app, documentLocator: locator);

  // `forge.edit.undo` and `forge.edit.redo` are the whole advertised set
  // (D12 §3.1). The shell reads `isActionEnabled` for the button and calls
  // `executeAction` when it is pressed; both answer from the Webwork stack.
  assert(editor.supportedActionIds.length == 2);
  return editor;
}
