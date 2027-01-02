/// The compiled form of the `## Example` section in `../README.md`.
///
/// Every `dart` fence in that section appears here verbatim, and
/// `tom_webwork_core`'s `wonecodeprpb4_package_readme_test.dart` fails if it
/// stops doing so — a snippet that is only displayed has not been shown to
/// compile.
///
/// The two things the README elides are the two a real `main` supplies before
/// the first frame: the settings container, which the D3 §1.4 bootstrap opens
/// and which is therefore null until it has, and the data directory that backs
/// the D3 §4 journal. Both are declared below.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
// The KDBX binding: this root opens encrypted documents, so it links the
// document codec and stores from behind this entry point and the key provider
// from `tom_kdbx_store` (S26). The shell itself names none of them.
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
// The settings container, the token source over it, the D3 §5 storage tiers
// and the D11 store factory: desktop host capabilities this root shares with
// the Forge module.
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

// In-package, because an application exports nothing. A file under `lib/`
// writes this as a relative import; a file outside it, like this one, says
// `package:tom_webwork_app/src/…` — the same library, addressed from where
// the reader is standing.
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_app/src/file_actions.dart';

WebworkAppState buildDesktopRoot() {
  // 0. Where D3 §7.1 findings go. Bounded and in-memory, which is what core
  //    ships without a platform; §7.1's device-local rolling file is a
  //    `dart:io` backend that swaps in at this one binding. Every producer
  //    takes the port rather than reaching for a logger, which is what makes
  //    that a one-line change.
  final diagnostics = TomInMemoryDiagnostics();
  // 1. Which key store (P8). It starts in-session and is replaced with the D3
  //    §1.2 `keys` group once the settings container is open — that group lives
  //    *inside* `settings.webwork.kdbx`, so there is nothing to bind until the
  //    D3 §1.4 bootstrap has minted the key that opens it. Two providers, because
  //    documents and collaboration sidecars have independent defaults — and
  //    held by name, because the controller is typed on the KDBX-free port
  //    while the codec and the stores below need the binding itself.
  final documentKeys = TomKdbxKeyProvider();
  final collaborationKeys = TomKdbxKeyProvider();
  final keys = WebworkKeyController(
    provider: documentKeys,
    collaborationProvider: collaborationKeys,
    store: TomInMemoryKeyStore(),
  );

  // 2. Which storage backends exist. This is a desktop root, so every tier —
  //    the local filesystem, GitHub over the D3 §3 device cache, and git on a
  //    server or in a folder (D3 §2.5) — built by the desktop builder the
  //    Forge module calls too, so the two desktop hosts cannot drift into two
  //    tier sets. A web root registers GitHub and git on a server, and never
  //    imports `tom_webwork_io.dart` (D3 §5).
  final tokens = WebworkAppTokenSource(() => settings);
  // Named once and shared: the annotation sidecar has to be built over the
  // backend that can actually reach the folder, so the same set the documents
  // resolve through is what the store factory is given (woneprpc76).
  final storageBackends = webworkDesktopStorageTiers(
    tokens: tokens,
    secrets: webworkPlatformSecretStore,
    dataDirectory: dataDirectory,
  ).backends;
  final lifecycle = WebworkLifecycleController(
    keys: keys,
    backends: storageBackends,
    // Which codecs exist is a root decision like the backends. The shell
    // registers none; without this entry an encrypted locator is refused.
    codecs: [
      const WebworkBundleDocumentCodec(),
      WebworkKdbxDocumentCodec(keys: documentKeys),
    ],
  );

  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: lifecycle,
    keys: keys,
    sync: WebworkSyncController(
      scheduler: TomSyncScheduler()..start(),
      // 2b. Where a refused commit is kept. Durable, because that is the only
      //     version of the D3 §4 journal that does anything; which medium backs
      //     it is a root decision like the backends above — a folder here,
      //     browser storage on a web root.
      journal: TomMediumCommitJournal(
        medium: TomDirectoryBundleMedium(Directory(dataDirectory)),
      ),
      // The same store save uses — two stores would reconcile different files.
      documentStore: lifecycle.store,
    ),
    // 3. Which D11 collaboration backends exist. The controller does the folder
    //    scoping and the refcounting; only the factory knows the transports —
    //    and only the factory runs D11 §4.1 discovery, so it also returns whatever
    //    that discovery found worth reporting.
    //    It never *chooses* a backend (the controller already resolved that
    //    from the D11 §5 pin) and it never substitutes one: a missing GitHub token
    //    raises, which the shell shows, rather than quietly writing review
    //    comments into a file beside the document.
    annotations: TomAnnotationController(
      scopeFor: webworkAnnotationScopeFor,
      settings: TomCollaborationSettings(),
      diagnostics: diagnostics,
      createStore: webworkAnnotationStores(
        // The collaboration scope, not the document one: a shared folder's
        // sidecar is routinely opened by people who cannot open every
        // document in it.
        keys: collaborationKeys,
        tokens: tokens,
        // Device-local, and durable: D11 §7.3 promises that an annotation
        // written while GitHub is unreachable survives a restart, and §7.1.1
        // that one written while the sync loop owns a folder's container
        // does too; only a real medium delivers either.
        journalMedium: TomDirectoryBundleMedium(Directory(dataDirectory)),
        // Passed rather than defaulted: a single backend resolves nothing for
        // a remote folder, so the factory takes the whole set.
        storageBackends: storageBackends,
      ),
      // The D11 §4.2 container-form conversion, bound on the same terms: it
      // runs over the KDBX layer (`tom_kdbx_store`), behind an entry point the shell may not name.
      // A build without KDBX binds none, and the action is absent there rather
      // than present and failing.
      convertContainer: webworkCollaborationConverter(
        keys: collaborationKeys,
      ),
    ),
  );

  // 4. Which lifecycle commands the chrome runs (open/save locators).
  app.actions = webworkDesktopFileActions(app);
  // 5. Which content-type editors exist. Registering them *here* is what keeps
  //    `tom_webwork_ui`'s imports off `appflowy_editor` / `pluto_grid` /
  //    `table_calendar`.
  registerWebworkContentViews(app);
  return app;
}

Widget host(WebworkAppState app) => WebworkAppScope(
      state: app,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    );

/// The settings container, once the D3 §1.4 bootstrap has opened it. Null
/// before that — which is why `WebworkAppTokenSource` takes a getter and not a
/// value.
WebworkAppSettings? settings;

/// Device-local and workspace-wide, never inside a document bundle: a queue of
/// undelivered commits kept *in* the document would be pushed as part of the
/// document it is still waiting to deliver.
String dataDirectory = Directory.systemTemp.path;
