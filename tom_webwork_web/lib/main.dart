import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:tom_core_storage/git.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_core_storage/web.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
// No `tom_webwork_kdbx.dart`. `package:kdbx` links under dart2js and then
// throws on the first container it touches, so this root registers no KDBX
// codec — and since the shell's P8 surface is typed on the `kdbx`-free
// `TomKeyRegistry` port, it does not link the library either. The import
// closure of this file is asserted not to reach it
// (`test/wonecodeprpd7_kdbx_free_root_test.dart`).
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'generated/summary_scopes.g.dart';
import 'src/annotation_stores.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'src/repository_actions.dart';
import 'src/unload_guard.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The D35 §6 trail, opened before the first frame for the journal's reason:
  // a call made in the first frames must land in the persisted stream. A
  // namespace of its own, because opening the stream lists its medium.
  final audit = await webworkOpenAuditLog(
    tomOpenBrowserMedium('webwork.audit'),
  );
  // D33 §3.3: this root's summary scope, registered once and proved to
  // analyse — in memory, which is the only way a browser can — before any
  // script section is offered the editor.
  final scriptEditor = await openWebworkDartScriptEditor(
    initializeScopes: SummaryScopes.initialize,
  );
  runApp(WebworkWebApp(auditLog: audit, scriptEditor: scriptEditor));
}

/// The Webwork **browser** application: the `tom_webwork_ui` shell over the
/// GitHub storage backend alone (D3 §5).
///
/// A separate composition root from `tom_webwork_app`, not a build flag on it,
/// because everything a root decides differs here:
///
/// * **Backends.** GitHub only. D3 §5 gives web no local-filesystem backend,
///   and the backend set is a composition-root decision.
/// * **Formats.** Plaintext bundles only. `package:kdbx` *links* under dart2js
///   and then throws `Uint64 accessor not supported by dart2js` on the first
///   container it touches, reading or writing — so the KDBX codec is not
///   registered, and P7 password sections are unreachable here by consequence
///   rather than by policy. See the README and the D3 §5 amendment.
/// * **Settings.** There are none that persist. D3 §1.3 keeps the settings in
///   `settings.webwork.kdbx`, which is exactly the thing that cannot run — so
///   this root holds the session's GitHub token in memory, keeps P8 keys in the
///   in-session store, and persists nothing. §1.4's rule that a web build MUST
///   NOT write a key to localStorage in plaintext is honoured by there being no
///   key to write.
/// * **Sign-in.** A pasted personal access token, held for the tab: the status
///   line's "Sign in" raises the shell's token dialog outside any open, the
///   same dialog a `github:` open raises when no token is held, and then shows
///   the host the session is signed into and that a reload signs it out. The
///   smallest thing that works and the only thing §1.4 allows; an OAuth device
///   flow needs a client id and a server, and is D15's (wave 3).
/// * **AI.** Absent. Both D13 §2.3 transports are local processes — a VS Code
///   server on a port, a Node child — and a browser tab can start neither. The
///   controller's default provider reports unavailable, which is the truthful
///   state and disables every §5 affordance rather than offering one that fails.
///
/// What is *not* different is the shell, the content views, the sync loop and
/// the merge view: they are the same objects the desktop root builds, which is
/// the point of a root being thin.
class WebworkWebApp extends StatefulWidget {
  /// The session's GitHub credential, held in memory and nowhere else.
  ///
  /// A parameter so a test can supply one; `main` passes none, and the user
  /// signs in from the status line, or is asked by the first `github:` open,
  /// or adds one in the Settings area — three ways into one dialog and one
  /// source. This is the whole of D3 §1.3's credential story on web: a token
  /// that lives as long as the tab does.
  final TomInMemoryTokenSource? tokens;

  /// Builds the GitHub backend's client from the session's secret. A test
  /// points it at the testkit's fake server; `main` passes none and the
  /// backend reaches `api.github.com`.
  final GitHubApiClient Function(String secret)? gitHubClient;

  /// The HTTP client git servers are reached through. Null in production; a
  /// test passes its in-memory git server's.
  final http.Client? gitClient;

  /// The durable medium behind the D3 §4 commit journal.
  ///
  /// A parameter for the reason the desktop root takes its data directory as
  /// one: the journal has to exist before the first sync tick can fail a push,
  /// so it cannot be hydrated late, and a test cannot reach browser storage.
  /// `main` leaves it null and gets IndexedDB.
  final TomBundleMedium? journalMedium;

  /// The D35 §6 audit trail — IndexedDB in [main], and required for the
  /// reason the desktop root's is: the only default a widget could write is
  /// the in-memory log, which is not a record.
  final AgentAuditLog auditLog;

  /// D33 §3's analyzer-backed script editor, as [main] opened it, or null for
  /// a session without one: `script` sections then keep the §3.7 editor. No
  /// script runs in a browser — this root links no host — but a script is
  /// still written here, and authoring assistance is what §3 is for.
  final WebworkScriptEditorOpening? scriptEditor;

  const WebworkWebApp({
    super.key,
    required this.auditLog,
    this.scriptEditor,
    this.tokens,
    this.gitHubClient,
    this.gitClient,
    this.journalMedium,
  });

  @override
  State<WebworkWebApp> createState() => _WebworkWebAppState();
}

/// How much the session's D3 §3 cache may hold. It is memory, in a tab, so
/// it is sized like memory rather than like a disk.
const _sessionCacheBytes = 64 << 20;

class _WebworkWebAppState extends State<WebworkWebApp> {
  late final WebworkKeyController _keys;
  late final TomInMemoryTokenSource _tokens;

  /// The status line's sign-in over [_tokens], and the shell's token keeper:
  /// one object, so the item and the backend's credential cannot disagree.
  late final TomSignIn _signIn;
  late final WebworkLifecycleController _lifecycle;
  late final TomSyncScheduler _scheduler;

  /// The D3 §7.1 sink for the browser build.
  ///
  /// In-memory and bounded, and unlike the desktop root that is where it
  /// *stays*: §7.1's device-local rolling file needs a filesystem, which a tab
  /// does not have. So this is not a placeholder — it is the browser's answer,
  /// and records here live for the session.
  ///
  /// `WebworkAppState.diagnosticsLog` is correspondingly **not** bound below,
  /// so the Settings area's Diagnostics section is absent rather than offering
  /// to reveal a file that cannot exist.
  final TomDiagnostics _diagnostics = TomInMemoryDiagnostics();

  /// D3 §1.3 — never writable in a browser build: the Settings area's banner.
  final WebworkSettingsStorageStatus _settingsStorage =
      WebworkSettingsStorageStatus(
        state: WebworkSettingsStorageState.notPersisted,
      );
  late final TomCommitJournal _journal;

  /// The session's D3 §3 cache and the one backend that fills it.
  late final TomStorageCache _cache;
  late final TomGitHubStorage _github;

  /// Git repositories on servers (D3 §2.5), through clones held in memory for
  /// the session — a browser has no file system to keep one in, and no
  /// repository on this computer to open.
  late final TomGitStorage _git;

  /// Browser-local storage — the D3 §4 commit journal and the D11 §7.3
  /// annotation queues both live in it.
  late final TomBundleMedium _deviceMedium;
  late final WebworkAppState _app;

  /// Removes the page's D4 §4.5 `beforeunload` guard (see `unload_guard.dart`).
  late final void Function() _removeUnloadGuard;

  @override
  void initState() {
    super.initState();
    // In-session only, and permanently so. The desktop root starts here too and
    // swaps in the D3 §1.2 `keys` group once the settings container is open;
    // there is no container to open here, so this *is* the store. A P8 key
    // supplied through the W11 prompt lasts the session, which is the honest
    // behaviour for a build that must not persist key material (§1.4).
    _keys = WebworkKeyController(
      // Holds what the W11 prompt collects and opens nothing: there is no
      // KDBX codec in this build for a key to be used by.
      provider: TomMemoryKeyRegistry(),
      store: TomInMemoryKeyStore(),
    );
    _tokens = widget.tokens ?? TomInMemoryTokenSource();
    // D3 §5: the session's sign-in. The keeper beneath it holds the token in
    // [_tokens] and nowhere else — every write answers "not recorded", which
    // is true — and the note is what the status line says beside the host.
    _signIn = TomSignIn(
      host: TomGitHubStorage.host,
      keeper: TomSessionTokenKeeper(_tokens),
      sessionNote: 'Kept for this tab only; a reload signs you out.',
    );
    // Two backends, GitHub and git on a server. Not "the desktop list minus
    // the local ones" — D3 §5's web row is its own list, and a root says what
    // its build contains.
    // The store is built here rather than left to the controller's default,
    // which registers the KDBX codec alongside the bundle one. Plaintext
    // bundles only: a `.webwork.kdbx` locator then fails at the store instead
    // of part-way through a read that cannot finish — and the actions refuse it
    // in front of the dialog, with the reason, so it never gets that far.
    // The D3 §3 cache, held in memory for the session. D3 §3.2 wants a web
    // cache sealed under a key in the platform secret store, and a browser
    // has none: a key kept in the storage the cache is in seals nothing. So
    // nothing read is written to the browser's storage, and what the cache
    // buys here is that a section read once in a session is not fetched again
    // in it. Held in a field because D3 §6's forget scrubs it.
    _cache = TomStorageCache(
      medium: TomMemoryBundleMedium(),
      policy: () async => const TomCachePolicy(quotaBytes: _sessionCacheBytes),
      diagnostics: _diagnostics,
    );
    _github = TomGitHubStorage(
      tokens: _tokens,
      clientFactory: widget.gitHubClient,
      diagnostics: _diagnostics,
      cache: _cache,
      commitMessagePrefix: webworkCommitMessagePrefix,
    );
    _git = TomGitStorage(
      openClone: tomGitMemoryClones(),
      tokens: _tokens,
      client: widget.gitClient,
      // D3 §2.5: a commit is by the identity set for this session, read when
      // the commit is made.
      committer: () => webworkGitCommitter(_app.annotations?.identity),
      commitMessagePrefix: webworkCommitMessagePrefix,
    );
    _lifecycle = WebworkLifecycleController(
      keys: _keys,
      backends: const [],
      store: WebworkDocumentStore(
        backends: [_github, _git],
        codecs: const [WebworkBundleDocumentCodec()],
        diagnostics: _diagnostics,
      ),
    );
    _scheduler = TomSyncScheduler(diagnostics: _diagnostics);
    // Durable across reloads, which is the only version of this that does
    // anything: a tab closed with an undelivered commit must still have it on
    // the next visit. IndexedDB, whose quota is a share of the disk; a write
    // it still refuses is reported by the sync engine rather than dropped
    // (woneprpd157) — see `tom_core_storage`'s browser medium.
    _deviceMedium =
        widget.journalMedium ?? tomOpenBrowserMedium('webwork.journal');
    _journal = TomMediumCommitJournal(medium: _deviceMedium);
    _app = WebworkAppState(
      audit: widget.auditLog,
      workspace: WebworkWorkspaceController(),
      lifecycle: _lifecycle,
      keys: _keys,
      diagnostics: _diagnostics,
      // D3 §1.3: settings are kept only in a KDBX container, which `kdbx`
      // cannot run under dart2js — so this build keeps none, permanently, and
      // the Settings area says so rather than looking like one that saves.
      settingsStorage: _settingsStorage,
      // A token typed into the status line's sign-in, the shell's prompt or
      // the Settings area lives for this tab, like every other credential here
      // (D3 §5): there is no container to keep it in. The sign-in is the
      // keeper, so all three write to the one source and the item follows.
      signIn: _signIn,
      // No `device`: a browser tab has no device settings file, and the
      // Settings area's "This device" tab says that nothing on it is kept.
      sync: WebworkSyncController(
        scheduler: _scheduler,
        journal: _journal,
        documentStore: _lifecycle.store,
        // Nothing to persist to. Reported as `false` rather than silently
        // swallowed: the settings panel shows the write failed, which is true,
        // instead of showing a saved value that will not survive the tab.
        persistSettings: (_) async => false,
      ),
      // D11 on web is GitHub Issues or nothing — see `annotation_stores.dart`.
      // No `sync`/`syncUnits`, and the absence is measured rather than an
      // omission (D28 §9, woneprpc65). A collaboration *container* is a file in
      // a folder, and this root can build neither sidecar form: the plaintext
      // one needs a `TomBundleMedium` over a folder, which off a filesystem there
      // is nothing to make, and `package:kdbx` does not run under dart2js. So
      // every folder here is issue-backed, every `WebworkAnnotationStoreResult`
      // carries a null container, and a unit factory bound here would never be
      // called — which is a worse way to say the same thing.
      annotations: WebworkAnnotationController(
        settings: WebworkCollaborationSettings(),
        createStore: webworkWebAnnotationStores(
          tokens: _tokens,
          journalMedium: _deviceMedium,
          diagnostics: _diagnostics,
        ),
        // No `convertContainer`, and that is the measured limit rather than an
        // omission: the D11 §4.2 conversion writes a KDBX container, and
        // `package:kdbx` throws on `ByteData`'s 64-bit accessors under dart2js.
        // A converter bound here would compile and then fail on the first
        // folder. Unbound, the shell does not offer the action at all — which
        // is also honest, because a browser folder is a repository path with no
        // collaboration *file* to convert in the first place.
        diagnostics: _diagnostics,
        persistSettings: (_) async => false,
        // Nothing to persist to, for the reason the line above says false:
        // this root registers no KDBX codec, so there is no settings container
        // and the identity lives for the session. Reported rather than
        // swallowed, so the settings panel says "applied, but not saved"
        // instead of showing a value that will not survive the tab.
        persistIdentity: (_) async => false,
      ),
      // `ai` is deliberately omitted: the controller's default provider reports
      // unavailable, and both §2.3 transports are local processes a browser tab
      // cannot start.
    );
    _app.actions = WebworkRepositoryActions(
      _app,
      forgetting: (locations) => TomLocationForgetting(
        locations: locations,
        keyStore: _keys.store,
        keyRegistries: [_keys.provider, _keys.collaborationProvider],
        cache: _cache,
        journal: _journal,
        backends: [_github, _git],
      ),
    );
    registerWebworkContentViews(_app);
    _app.scriptSourceEditor = widget.scriptEditor?.editor;
    final editorReason = widget.scriptEditor?.unavailableReason;
    if (editorReason != null) {
      _diagnostics.log(
        TomDiagnosticEvent(
          operation: 'script.editor.unavailable',
          level: TomDiagnosticLevel.warn,
          fields: {'reason': editorReason},
        ),
      );
    }
    _scheduler.start();
    _removeUnloadGuard = installUnloadGuard(() => webworkWorkAtRisk(_app));
  }

  @override
  void dispose() {
    _removeUnloadGuard();
    unawaited(_scheduler.dispose());
    _app.dispose();
    // The remote backends hold HTTP clients; the store closes each one.
    _lifecycle.close();
    _signIn.dispose();
    _settingsStorage.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _app.preferences,
    builder: (context, _) => MaterialApp(
      // The debug ribbon sits on the icon bar's last buttons.
      debugShowCheckedModeBanner: false,
      title: 'Webwork',
      theme: webworkLightTheme(),
      darkTheme: webworkDarkTheme(),
      // The D3 §1.2 roaming `preferences` group, for **this session only**.
      // There is no container to read it from or write it to here (D3 §5),
      // so the controller starts at its defaults and the settings panel
      // reports every write as "applied, but not saved" — which is exactly
      // true, and only stays true because the root honours the applied
      // value. A hardcoded `system` here would have made the panel's
      // "in effect now" a lie on this platform alone.
      themeMode: switch (_app.preferences.preferences.themeMode) {
        WebworkThemeMode.system => ThemeMode.system,
        WebworkThemeMode.light => ThemeMode.light,
        WebworkThemeMode.dark => ThemeMode.dark,
      },
      home: WebworkAppScope(
        state: _app,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    ),
  );
}
