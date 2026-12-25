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
import 'package:material_ui/material_ui.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_core_storage/web.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_web/src/repository_actions.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final tokens = TomInMemoryTokenSource(); // the tab, until settings unlock
  final documentKeys = TomKdbxKeyProvider(); // opens .webwork.kdbx
  final keys = WebworkKeyController(
    provider: documentKeys,
    collaborationProvider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(), // the `keys` group replaces it at unlock
  );

  final app = WebworkAppState(
    // D35 §6: the agent audit trail, in its own IndexedDB namespace.
    audit: await webworkOpenAuditLog(tomOpenBrowserMedium('webwork.audit')),
    workspace: WebworkWorkspaceController(),
    keys: keys,
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [],
      store: WebworkDocumentStore(
        backends: [TomGitHubStorage(tokens: tokens)], // remote tiers only
        codecs: [
          const WebworkBundleDocumentCodec(),
          WebworkKdbxDocumentCodec(keys: documentKeys), // runs in a browser
        ],
      ),
    ),
    sync: WebworkSyncController(
      scheduler: TomSyncScheduler(),
      journal: TomMediumCommitJournal(
        medium: tomOpenBrowserMedium('webwork.journal'), // IndexedDB
      ),
      persistSettings: (_) async => false, // until the passphrase is typed
    ),
    // `ai` omitted: both D13 transports are local processes a tab cannot start.
  );
  app.actions = WebworkRepositoryActions(app);
  registerWebworkContentViews(app);

  runApp(MaterialApp(
    home: WebworkAppScope(
      state: app,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    ),
  ));
}
