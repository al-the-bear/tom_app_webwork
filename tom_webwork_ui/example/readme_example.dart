/// The compiled form of the `## Example` section in `../README.md`.
///
/// Every `dart` fence in that section appears here verbatim, and
/// `tom_webwork_core`'s `wonecodeprpb4_package_readme_test.dart` fails if it
/// stops doing so — a snippet that is only displayed has not been shown to
/// compile.
library;

import 'package:flutter/material.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

void main() {
  final keys = WebworkKeyController(
    // Which key registry a build has is a composition-root decision. This
    // one holds what the key prompt collects and opens nothing, so the
    // example links no `kdbx`.
    provider: TomMemoryKeyRegistry(),
    store: TomInMemoryKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    // No storage backends: this shell opens no document, and which backends
    // exist is a composition-root decision (D3 §5).
    lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
    keys: keys,
  );

  // A content package registers its body editor here; without one, the
  // section renders through the built-in read-only fallback.
  state.registry.register(
    WebworkSectionType.text,
    (context, data) => Text(data.section.headline),
  );

  runApp(MaterialApp(
    home: WebworkAppScope(
      state: state,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    ),
  ));
}
