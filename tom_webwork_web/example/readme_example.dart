/// The compiled form of the `## Example` section in `../README.md`.
///
/// Every `dart` fence in that section appears here verbatim, and
/// `tom_webwork_core`'s `wonecodeprpb4_package_readme_test.dart` fails if it
/// stops doing so — a snippet that is only displayed has not been shown to
/// compile.
///
/// Analysed on the VM like every other example, which is the reason
/// `tomOpenBrowserMedium` is reached through `tom_core_storage`'s `web.dart`,
/// whose conditional import keeps `package:web` out of a VM build: a library
/// that names `package:web` does not resolve off the browser at all.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:flutter/material.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_core_storage/web.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_web/src/github_actions.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final tokens = TomInMemoryTokenSource(); // session only — no container
  final keys = WebworkKeyController(
    provider: TomMemoryKeyRegistry(), // holds keys, opens nothing
    store: TomInMemoryKeyStore(), // in-session, permanently
  );

  final app = WebworkAppState(
    // D35 §6: the agent audit trail, in its own IndexedDB namespace.
    audit: await WebworkMediumAuditLog.open(tomOpenBrowserMedium('webwork.audit')),
    workspace: WebworkWorkspaceController(),
    keys: keys,
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [],
      store: WebworkDocumentStore(
        backends: [TomGitHubStorage(tokens: tokens)], // the only backend
        codecs: const [WebworkBundleDocumentCodec()], // no KDBX codec
      ),
    ),
    sync: WebworkSyncController(
      scheduler: TomSyncScheduler(),
      journal: TomMediumCommitJournal(
        medium: tomOpenBrowserMedium('webwork.journal'), // IndexedDB
      ),
      persistSettings: (_) async => false, // nothing to persist
    ),
    // `ai` omitted: both D13 transports are local processes a tab cannot start.
  );
  app.actions = WebworkGitHubActions(app);
  registerWebworkContentViews(app);

  runApp(MaterialApp(
    home: WebworkAppScope(
      state: app,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    ),
  ));
}
