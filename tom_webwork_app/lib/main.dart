import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:tom_basics/diagnostics_io.dart';
import 'package:tom_basics/tom_basics.dart'
    show TomDiagnosticsLogOutput, TomLogOutput, tomLog;
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_core_agentic/agent_sdk.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'src/audit_log.dart';
import 'generated/summary_scopes.g.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';
import 'package:tom_llm/io.dart';
import 'src/diagnostics_log.dart';
import 'src/formula_backend.dart';
import 'src/launch_arguments.dart';
import 'src/local_file_actions.dart';

Future<void> main(List<String> arguments) async {
  // path_provider needs the binding.
  WidgetsFlutterBinding.ensureInitialized();
  // Resolved here rather than inside the app, because something built in
  // `initState` needs it *synchronously*: the D3 §4 commit journal has to exist
  // before the first sync tick can fail a push, and a journal that arrived a
  // few frames later would be a journal that silently missed the one save it
  // was there for. One `await` before the first frame is the price; the
  // alternative is a nullable journal and a window in which offline work is not
  // durable.
  final data = await getApplicationSupportDirectory();
  // The D35 §6 trail is opened here for the journal's reason: an agent tool
  // call made in the first frames must land in the persisted stream, not in a
  // log that arrived later.
  final audit = await openWebworkAuditLog(data.path);
  // D33 §3.3: the summary scope is registered once, at start-up, and proved to
  // analyse before any section is offered the editor.
  final scriptEditor = await openWebworkDartScriptEditor(
    initializeScopes: SummaryScopes.initialize,
  );
  // D3 §1.1: the device file, read once here and handed to everything that
  // writes it — one object per file, because its writes are queued on the
  // object and two objects would refuse each other's.
  final device = TomDeviceSettings(
    locator: '${data.path}/${WebworkDeviceKeys.fileName}',
    storage: const TomLocalFileSystemStorage(),
  );
  await device.load();
  // D34 §4.1: one formula backend per process, chosen here — before any sheet
  // can be evaluated — from what this device's settings state.
  final formulaBackend = selectWebworkFormulaBackend(device);
  runApp(
    WebworkApp(
      dataDirectory: data.path,
      device: device,
      auditLog: audit,
      scriptEditor: scriptEditor,
      formulaBackend: formulaBackend,
      // woneqrb8: `--open <locator>` on the command line, and a session GitHub
      // token in the environment. Read here, in the one place that has a
      // command line, and handed down as values.
      openOnLaunch: webworkLaunchLocators(arguments),
      sessionTokens: webworkSessionTokens(Platform.environment),
      // D13 §12.6: the trail directory may come from the command line, or be
      // the directory the app was opened from.
      trailDirectory: webworkLaunchTrailDirectory(arguments),
      workingDirectory: Directory.current.path,
    ),
  );
}

/// The Webwork standalone application: builds the composition root
/// ([WebworkAppState]) with a local-filesystem action set, the in-session key
/// store, the D28 background-sync loop and the D3 §1.2 settings container, then
/// hosts the [WebworkShell].
///
/// The two-stage start-up is deliberate. Everything the first frame needs is
/// built synchronously in [State.initState]; everything that needs IO — the
/// persisted keys, the settings container, the settings the loop should run
/// with — is hydrated afterwards and *applied* to the already-running objects.
/// The alternative, a `FutureBuilder` gate over the whole shell, would trade a
/// brief period of default settings for a splash screen on every launch,
/// including the many launches where there is nothing to read.
/// The D13 §2.3 transports for one D3 §1.2 `ai` group, in preference order.
///
/// A function of the settings rather than a list, because two of its inputs
/// are settings: the hosted transport is pinned to the workspace
/// `ai.hostedWorkspace` names (§9), the standalone one runs on the Node
/// `ai.nodePath` names or the search finds, and a list built before the
/// settings container is read could only ever be unpinned and undirected.
typedef WebworkAiTransportsFor =
    List<AgentSdkServerTransport> Function(WebworkAiSettings settings);

/// The Node search this desktop root hands its standalone transport and its
/// settings section (D13 §2.3, §9; woneqrb4): the machine as this process
/// sees it, honouring `ai.nodePath`, with what it found written to the D3 §7
/// log — the one place a Finder-launched app can be asked what `PATH` it
/// got and which Node it chose.
///
/// A top-level function rather than a method, so the wiring can be tested
/// without booting the root over the production transports.
LlmNodeResolver webworkDesktopNodeResolver(
  WebworkAiSettings settings, {
  required TomDiagnostics diagnostics,
}) {
  final search = llmNodeResolverFor(nodePath: settings.nodePath);
  return () async {
    final resolution = await search();
    diagnostics.log(
      TomDiagnosticEvent(
        operation: 'ai.node.resolved',
        level: resolution.found
            ? TomDiagnosticLevel.info
            : TomDiagnosticLevel.warn,
        fields: {
          'executable': resolution.executable,
          'version': resolution.version,
          'setting': resolution.setting,
          'path': resolution.pathEntries,
          'looked': [
            for (final c in resolution.looked)
              '${c.source.name}: ${c.path} → ${c.outcome.name}'
                  '${c.version == null ? '' : ' ${c.version}'}',
          ],
          'report': resolution.report,
        },
      ),
    );
    return resolution;
  };
}

class WebworkApp extends StatefulWidget {
  /// The D13 §2.3 transports, or null for the production pair.
  ///
  /// The only edge of this root that reaches outside the process *at start-up*:
  /// probing a transport scans ports, and a widget test cannot control a socket
  /// — a boot test would either hang on a machine with no VS Code or connect to
  /// one on a machine that has it. So the transports are a parameter rather
  /// than a literal, on the same principle that puts the storage backends in a
  /// composition root: which transports exist is a decision, and a decision has
  /// to be expressible. Passing `(_) => const []` boots with AI absent and
  /// silent.
  ///
  /// Called again whenever the `ai.hostedWorkspace` pin changes — when the
  /// settings container is read and when the user picks another workspace —
  /// and the selector is rebuilt over what it returns.
  final WebworkAiTransportsFor? aiTransports;

  /// The D3 §1.4 secret store, or null for the platform keychain.
  ///
  /// A parameter for the same reason [aiTransports] is: reaching the real
  /// keychain is IO a widget test cannot control, and a boot test that wrote to
  /// the developer's Keychain would be asserting a property of the machine.
  final TomSecretStore? secrets;

  /// The HTTP client git servers are reached through. Null in production; a
  /// test passes its in-memory git server's, for the same reason [secrets] is
  /// a parameter.
  final http.Client? gitClient;

  /// The device-local directory this installation owns: the D3 §1.1 settings
  /// pair and the D3 §4 commit journal both live under it.
  ///
  /// Required, and resolved by [main] rather than defaulted here. It holds
  /// *device* state — the settings container plus its key handle, the queue of
  /// undelivered commits — none of which belongs to a document and none of
  /// which may travel to a remote. Defaulting it inside the widget would also
  /// put a `getApplicationSupportDirectory` call, a platform channel with no
  /// implementation under `flutter_test`, on a path a widget test cannot avoid,
  /// where the failure would arrive as an unhandled async error out of the
  /// unawaited hydration rather than as a failing expectation.
  final String dataDirectory;

  /// The D13 §12.4 AI sessions, or null for the production ones — every
  /// session in an isolate of its own.
  ///
  /// A parameter for the reason [scriptHost] is: a session owns an isolate,
  /// and a suite that drives the AI through a stand-in transport whose state it
  /// reads hands in sessions hosted in the main isolate
  /// ([AgentSdkSessionHosting.inProcess]). The root disposes whichever it
  /// runs.
  final AgentSdkSessionManager? aiSessions;

  /// The D32 host, or null for the production one.
  ///
  /// A parameter for the reason [aiTransports] is — a host owns a worker
  /// **isolate**, which is the same class of process-level resource — and for
  /// one more: an isolate leak is invisible to a test framework, so the only
  /// way to check that this root releases what it builds is to hand it one and
  /// ask afterwards. Typed concretely rather than as the port because
  /// `dispose()` is this implementation's and not the port's.
  final WebworkD4rtScriptHost? scriptHost;

  /// D33 §3's analyzer-backed script editor, as [main] opened it, or null for
  /// a build that runs without one — every `script` section then keeps the
  /// §3.7 plain editor, which is a complete editor rather than an outage.
  /// A parameter because opening it loads asset bundles, which is start-up IO
  /// a widget test decides for itself.
  final WebworkScriptEditorOpening? scriptEditor;

  /// The D35 §6 audit trail, opened by [main] over the device's own stream
  /// ([openWebworkAuditLog]).
  ///
  /// Required rather than defaulted, for the reason the D3 §4 journal is: the
  /// only default a widget could write is the in-memory log, and a root that
  /// quietly kept its accountability record in memory would fail the one
  /// property the record exists for, in the configuration nobody wrote down.
  final AgentAuditLog auditLog;

  /// D34 §4.5's backend choice, as [main] selected it, or null for a build
  /// that offers none — the Settings area then has no section for it. A
  /// parameter because selecting it reads the device settings file, which is
  /// start-up IO a widget test decides for itself.
  final WebworkFormulaBackendChoice? formulaBackend;

  /// The D3 §1.1 device file, as [main] read it, or null to open the one under
  /// [dataDirectory] at hydration. Passed when something before the first
  /// frame already holds it — the formula backend choice writes the same file
  /// — because the file's writes are queued on one object (D4 §5).
  final TomDeviceSettings? device;

  /// Documents to open once the start has restored the remembered workspace
  /// — `--open <locator>` on the command line (woneqrb8,
  /// `webworkLaunchLocators`). Opened through the lifecycle on the terms a
  /// restore uses: with the keys and tokens this device holds, never through
  /// a dialog. One that would need a key or a token typed is reported and
  /// skipped; one the restore already reopened is left as it is.
  final List<String> openOnLaunch;

  /// Credentials for this session from the environment
  /// (`webworkSessionTokens`), held by the token source and never written to
  /// the settings container.
  final List<TomToken> sessionTokens;

  const WebworkApp({
    super.key,
    required this.dataDirectory,
    required this.auditLog,
    this.device,
    this.aiTransports,
    this.secrets,
    this.gitClient,
    this.scriptHost,
    this.aiSessions,
    this.scriptEditor,
    this.formulaBackend,
    this.openOnLaunch = const [],
    this.sessionTokens = const [],
    this.trailDirectory,
    this.workingDirectory,
  });

  /// D13 §12.6: the trail directory `--trail-dir` named, or null.
  final String? trailDirectory;

  /// The directory the app was opened from, for §12.6's third rule — [main]
  /// passes the process's. Null skips that rule, so a widget test that does
  /// not pass one writes its trails under [dataDirectory], never into the
  /// package it runs in.
  final String? workingDirectory;

  @override
  State<WebworkApp> createState() => _WebworkAppState();
}

class _WebworkAppState extends State<WebworkApp> {
  late final WebworkKeyController _keys;

  /// The KDBX binding of the two P8 registries. Held here, not read back off
  /// the controller: the shell's key surface is typed on the `kdbx`-free port,
  /// and the codecs and stores below need the binding itself.
  late final TomKdbxKeyProvider _documentKeys;
  late final TomKdbxKeyProvider _collaborationKeys;
  late final WebworkAppTokenSource _tokens;

  /// The storage backends this build offers, resolved by locator — both
  /// wave-1 tiers, built by the desktop builder both desktop hosts call.
  late final WebworkDesktopStorageTiers _storage;
  List<TomStorage> get _storageBackends => _storage.backends;
  late final WebworkLifecycleController _lifecycle;
  late final TomSyncScheduler _scheduler;
  late final TomCommitJournal _journal;

  /// This device's own storage — the D3 §4 commit journal and the D11 §7.3
  /// annotation queues both live under it.
  late final TomBundleMedium _deviceMedium;

  /// The D3 §3 on-disk cache: what has been read from GitHub, kept so the next
  /// launch does not fetch it again and so a launch with no network can still
  /// open it.
  WebworkDeviceCache get _cache => _storage.cache;

  /// The D13 §2.3 selector, rebuilt whenever the `ai.hostedWorkspace` pin
  /// or the `ai.nodePath` changes ([_onAiSettings]).
  late AgentSdkTransportSelector _aiTransports;

  /// The pin and the Node path [_aiTransports] was built with.
  (String?, String?) _aiPin = (null, null);

  /// The notices of whichever selector is current, as the shell's one stream.
  /// The controller subscribes once; a rebuilt selector is forwarded here.
  final StreamController<String> _aiNotices =
      StreamController<String>.broadcast();
  StreamSubscription<AgentSdkNotice>? _aiNoticeForward;

  /// Selector work — probing, disposing — in the order it was asked for, so a
  /// selector being replaced is never initialized after it was disposed and
  /// two selectors never probe at once.
  Future<void> _aiQueue = Future<void>.value();
  bool _aiClosed = false;

  /// The D32 §4.1 script host this build links.
  ///
  /// Built by name here because `tom_webwork_ui` may not name
  /// `tom_webwork_scripts` (S26) — the same rule that makes this root build the
  /// AI provider and the storage backends. It holds a **resident worker
  /// isolate** (D32 §6.1), so the root that built it releases it in [dispose];
  /// nothing else can, because nothing else knows whether anybody still holds
  /// it.
  late final WebworkD4rtScriptHost _scriptHost;

  /// The AI sessions every provider this root builds runs on — one set for
  /// the root's lifetime, so a selector rebuilt by a settings change does not
  /// strand the isolates of the sessions it replaced.
  late final AgentSdkSessionManager _aiSessions;

  /// D13 §12.6: where the trail files go, and their writer.
  late WebworkAiTrailDirectory _trailDirectory;
  late final LlmTrailFileWriter _trailWriter;
  late final WebworkAppState _app;

  /// D36: the Workspace browser — roots, filters and the tree.
  final WebworkWorkspaceBrowser _workspaceBrowser = WebworkWorkspaceBrowser();

  WebworkAppSettings? _settings;

  /// The D3 §7.1 sink this build logs to, bound once and shared.
  ///
  /// The device-local **rolling file**, which is what §7.1 asks for and what a
  /// desktop can have: a record that outlives the snack bar, the dialog and the
  /// run that produced it, so a report filed tomorrow is still reconstructable.
  /// The in-memory ring core ships without a platform is what the browser root
  /// keeps, and is the final answer there rather than a placeholder.
  ///
  /// Bound at **one field**, which is the whole reason every producer takes the
  /// port rather than reaching for a logger — swapping the backend is this line
  /// and nothing else.
  ///
  /// `late` rather than an initialiser because the path is under
  /// [WebworkApp.dataDirectory], which only exists once the widget does.
  late final TomFileDiagnostics _diagnostics;

  /// What `tomLog` wrote to before this root bound it, restored on dispose.
  late final TomLogOutput _previousTomLogOutput;
  late final WebworkDesktopDiagnosticsLog _diagnosticsLog;

  /// D3 §1.3/§1.4 — whether the settings container can be written this
  /// session, for the Settings area's banner. "No key yet" until hydration has
  /// tried; the container decides after that.
  late final WebworkSettingsStorageStatus _settingsStorage =
      WebworkSettingsStorageStatus(
        state: WebworkSettingsStorageState.keyPending,
        location: '${widget.dataDirectory}/$webworkSettingsFileName',
        onStartFresh: _startFreshSettings,
        onRetry: _retrySettings,
      );

  /// The banner's "Try again" over a secret store that could not be asked
  /// (woneqrb9): the §1.4 bootstrap again and, if the store now answers, the
  /// container read and every group adopted as a launch adopts them. The
  /// `keys` group is adopted too, so a key remembered while the store was
  /// down is carried into it rather than left in the session store.
  Future<WebworkSettingsStorageState> _retrySettings() async {
    final settings = _settings;
    if (settings == null) {
      throw StateError('The settings container has not been opened yet.');
    }
    await settings.retryBootstrap();
    for (final notice in settings.takeNotices()) {
      _app.reportNotice(notice);
    }
    final keyStore = settings.keyStore;
    if (keyStore != null) await _keys.adoptStore(keyStore);
    if (mounted) _adoptSettings(settings);
    return settings.storageState;
  }

  /// The banner's confirmed start-fresh: a new container in place of a locked
  /// one, and the `keys` group re-read from it so a document key typed from
  /// now on is kept.
  Future<String?> _startFreshSettings({required bool keepBackup}) async {
    final settings = _settings;
    if (settings == null) {
      throw StateError('The settings container has not been opened yet.');
    }
    final backup = await settings.startFresh(keepBackup: keepBackup);
    final keyStore = settings.keyStore;
    if (keyStore != null) await _keys.adoptStore(keyStore);
    return backup;
  }

  /// The roaming `preferences` group, applied to the `MaterialApp`. Starts at
  /// the defaults so the first frame renders before the container is read.

  @override
  void initState() {
    super.initState();
    // Two providers: P8 gives documents and collaboration sidecars separate
    // default keys, and the controller copies the document default across when
    // no collaboration key is configured — which is the ordinary case.
    //
    // The store starts in-session and is replaced with the D3 §1.2 `keys` group
    // once the settings container is open. It cannot start there: the group
    // lives *inside* `settings.webwork.kdbx`, whose own key comes from the
    // platform secret store, so the container is read first and the keys it
    // holds arrive after the first frame.
    _documentKeys = TomKdbxKeyProvider();
    _collaborationKeys = TomKdbxKeyProvider();
    _keys = WebworkKeyController(
      provider: _documentKeys,
      collaborationProvider: _collaborationKeys,
      store: TomInMemoryKeyStore(),
    );
    // Credentials come from the settings container, which is hydrated after the
    // first frame — so the source is indirect. Every consumer resolves a token
    // lazily, on first use of the backend that needs it, which is long after
    // start-up in practice and never at all in a local-only session.
    _tokens = WebworkAppTokenSource(() => _settings);
    // The default location, resolved before the first frame because the first
    // thing worth logging happens during start-up. D3 §7.1 puts the location in
    // *device* settings, which are read after the first frame — so `_hydrate`
    // publishes this path there (making it discoverable, which is the point of
    // §7.1 naming that file) and repoints the sink if the device already states
    // another.
    _diagnostics = TomFileDiagnostics(
      path: '${widget.dataDirectory}/logs/webwork.log',
    );
    _diagnosticsLog = WebworkDesktopDiagnosticsLog(_diagnostics);
    // One log, whichever surface a producer uses: a `tomLog` line from any
    // dependency lands in the same file as the structured events.
    _previousTomLogOutput = tomLog.logOutput;
    tomLog.logOutput = TomDiagnosticsLogOutput(_diagnostics);
    // A token the launch carried is held for the session, ahead of the
    // container — the host is logged, never the secret (D3 §1.3).
    for (final token in widget.sessionTokens) {
      _tokens.holdForSession(token);
      _diagnostics.log(
        TomDiagnosticEvent(
          operation: 'token.session',
          fields: {'host': token.host, 'source': 'environment'},
        ),
      );
    }
    // The composition root — not the shell — decides which storage backends
    // exist (D3 §5). This is a desktop build, so it registers every tier: the
    // local filesystem, GitHub (D3 §2.3) and git (§2.5), built by the desktop
    // builder the Forge module calls too, so the two desktop hosts cannot
    // drift into two tier sets (woneqrc1). A web build registers GitHub and
    // git on a server, and does not import `tom_webwork_io.dart` at all.
    //
    // GitHub is registered even though no token may be configured yet: the
    // backend authenticates lazily and raises `TomTokenRequiredException`
    // when it cannot, which is the accurate answer. Leaving it unregistered
    // would instead make a `github:` locator look like an unrecognised address.
    // One set, resolved by locator, shared by the documents and by the D11
    // collaboration sidecar. Held in a field rather than built inline twice:
    // the annotation factory needs the same set, and two lists is how the
    // sidecar came to be built over a backend that could not reach its folder
    // (woneprpc76).
    //
    // Only the GitHub tier is given the D3 §3 cache, under this app's data
    // directory. A local file is already where a cached copy of it would be.
    _storage = webworkDesktopStorageTiers(
      tokens: _tokens,
      secrets: widget.secrets ?? webworkPlatformSecretStore,
      dataDirectory: widget.dataDirectory,
      diagnostics: _diagnostics,
      // D3 §2.5: a git commit is by the identity the user set, read when the
      // commit is made — the identity is hydrated after this is built and
      // may be edited in Settings while documents are open.
      committer: () => _app.annotations?.identity,
      gitClient: widget.gitClient,
    );
    // Which codecs exist is this root's decision, like the backends above:
    // the desktop build opens encrypted documents, so it registers the KDBX
    // codec over the document registry. The shell registers none.
    _lifecycle = WebworkLifecycleController(
      keys: _keys,
      backends: _storageBackends,
      codecs: [
        const WebworkBundleDocumentCodec(),
        WebworkKdbxDocumentCodec(keys: _documentKeys),
      ],
      diagnostics: _diagnostics,
    );
    // The scheduler owns the clock and nothing else (D28 §9): it drives whatever
    // units it is given — documents and collaboration sidecars alike — and asks
    // each for its own backend.
    _scheduler = TomSyncScheduler(diagnostics: _diagnostics);
    // The D3 §4 offline journal, durable because that is the only version of it
    // that does anything: its whole purpose is that a save made while the
    // transport is down survives a process restart, and an in-memory queue
    // cannot fail that property because it cannot be asked about it. Which
    // medium backs it is a composition-root decision like the storage backends
    // — a folder on this desktop build, browser storage on a web root — which
    // is why the engine takes one rather than inventing one.
    //
    // Device-local and workspace-wide: rooted at this app's own data directory
    // and never inside a document bundle, where a queue of undelivered commits
    // would be pushed to the remote *as part of* the document it is still
    // waiting to deliver.
    _deviceMedium = TomDirectoryBundleMedium(Directory(widget.dataDirectory));
    _journal = TomMediumCommitJournal(medium: _deviceMedium);
    // The D13 §2.3 transports, in preference order: a running VS Code first
    // (it costs nothing and holds the credential itself), our own Node child
    // second. Neither is given a key here — the hosted path never sees one,
    // and the standalone child inherits `ANTHROPIC_API_KEY` from the
    // environment, so this composition root stores no credential at all.
    //
    // Constructed unconnected: `initialize()` probes, and probing is IO that
    // must not gate the first frame. Until it resolves the controller reports
    // unavailable, which is the truthful answer rather than a placeholder —
    // every §5 affordance is simply disabled for the moment it takes.
    //
    // Built unpinned here: the pin is a setting, and the settings container is
    // read after the first frame. [_onAiSettings] rebuilds the selector when
    // the pin it holds arrives, and again whenever the user changes it.
    _aiTransports = _selectorFor(WebworkAiSettings.defaults);
    // D13 §12.4: a session's isolate is spawned by its first run, so building
    // the manager costs nothing until then.
    _aiSessions =
        widget.aiSessions ?? AgentSdkSessionManager(diagnostics: _diagnostics);
    // D13 §12.6: the main isolate writes each session's trail file. Resolved
    // now from what is known before the first frame, and again once the
    // device file is hydrated, should it name a directory.
    _trailDirectory = _resolveTrailDirectory(widget.device?.aiTrailDirectory);
    _trailWriter = LlmTrailFileWriter(
      trails: _aiSessions.trails,
      medium: WebworkBundleTrailMedium(
        TomDirectoryBundleMedium(Directory(_trailDirectory.path)),
      ),
      directory: _trailDirectory.path,
      reason: _trailDirectory.rule.reason,
      log: webworkTrailLog(_diagnostics),
    );
    // The D32 host. Built eagerly and cheaply: the worker isolate is spawned on
    // the first run, not here, so a session that never runs a script pays
    // nothing — while `isAvailable` is true from the first frame, which is what
    // §1.2 needs to decide whether the affordance exists at all.
    _scriptHost =
        widget.scriptHost ?? WebworkD4rtScriptHost(diagnostics: _diagnostics);
    // Hoisted out of the `WebworkAppState` literal because the annotation
    // controller takes it: D28 §9 drives a document and a folder's
    // collaboration sidecar through **one** loop as independent units, so the
    // thing that opens the folder is the thing that has to put it on the loop.
    final sync = WebworkSyncController(
      scheduler: _scheduler,
      journal: _journal,
      // The lifecycle's own store, so sync and save see the same container
      // through the same backend; two stores would reconcile different files.
      documentStore: _lifecycle.store,
      // The shell does not decide where user settings live (D3 §1.1); this
      // app puts them in the platform app-support directory, and says so
      // here rather than making the shell assume it.
      persistSettings: (settings) async =>
          await _settings?.persistSync(settings) ?? false,
    );
    _app = WebworkAppState(
      audit: widget.auditLog,
      workspace: WebworkWorkspaceController(),
      lifecycle: _lifecycle,
      keys: _keys,
      sync: sync,
      // D3 §6: a copied protected value is marked concealed where the
      // platform has a flag for it, and cleared after the configured delay.
      clipboardPort: webworkDesktopClipboardPort,
      // D3 §7.1: the Settings area reports where the log is and offers to
      // reveal it. A fact plus one command, which is why it is its own small
      // port rather than three more members on `WebworkShellActions`.
      diagnosticsLog: _diagnosticsLog,
      formulaBackend: widget.formulaBackend,
      settingsStorage: _settingsStorage,
      // D3 §1.2 `tokens`, for the shell's token prompt and the Settings
      // area's Tokens section: kept for the session and written into the
      // settings container.
      tokens: _tokens,
      // D4 §5 "This device": the file it edits, and the device theme — bound
      // to the file at hydration, once it has been read.
      device: WebworkDeviceSettingsController(
        location: '${widget.dataDirectory}/${WebworkDeviceKeys.fileName}',
      ),
      diagnostics: _diagnostics,
      cache: _cache.controller,
      // D11 §1.1: one collaboration store per **folder**, shared by every
      // document in it. The controller does the scoping and the refcounting;
      // the factory below is the only part that has to know the three
      // backends, and it lives here because two of them sit behind non-default
      // `tom_webwork_core` entry points (seam S26).
      annotations: WebworkAnnotationController(
        settings: WebworkCollaborationSettings(),
        diagnostics: _diagnostics,
        createStore: webworkAnnotationStores(
          keys: _collaborationKeys,
          tokens: _tokens,
          journalMedium: _deviceMedium,
          // The same set the documents resolve through. Passed rather than
          // defaulted, because the sidecar has to be built over the transport
          // that can reach the folder and a single backend resolves nothing —
          // see the factory's own doc for what that cost (woneprpc76).
          storageBackends: _storageBackends,
          diagnostics: _diagnostics,
        ),
        // The D11 §4.2 conversion, bound for the same reason the factory is:
        // it runs over `package:kdbx`, behind an entry point the shell may not
        // name. A build without KDBX binds none and the action is absent there
        // rather than present and failing.
        convertContainer: webworkCollaborationConverter(
          keys: _collaborationKeys,
        ),
        // D28 §9: the folder's collaboration container joins the same loop the
        // documents are on, in **either** §4.2 form. Bound here and not in the
        // shell for the reason the converter is — the encrypted codec is behind
        // an entry point the shell may not name — and handed the lifecycle's
        // store so the unit addresses the container through the same backend a
        // save does.
        sync: sync,
        syncUnits: webworkCollaborationSyncUnits(
          documents: _lifecycle.store,
          keys: _collaborationKeys,
        ),
        // The D11 §5 pin, on the same terms as the sync group above: the shell
        // does not decide where settings live, so it asks. Without this a
        // migration would copy the annotations and then forget where it put
        // them — the next launch would resolve the folder back to the backend
        // whose store the operator had just retired.
        persistSettings: (settings) async =>
            await _settings?.persistCollaboration(settings) ?? false,
        // The D3 §1.2 `identity` group, on the same terms and for the same
        // reason: §1.1 makes the settings location a deployment decision, so
        // the shell asks rather than assuming an app-support container.
        persistIdentity: (identity) async =>
            await _settings?.persistIdentity(identity) ?? false,
      ),
      // D13: the shell gets the provider and a plain message stream. The
      // notice type and its per-transport diagnostics stay in
      // `tom_core_agentic`'s `agent_sdk.dart`, which the shell may not name (S26) — mapping it down
      // to the sentence the user is shown is this root's job, and it is the
      // only place that can do it.
      // D13 §12.5: the trail panel shows the sessions' trails. A root that
      // configured no AI transport has no panel (D4 §2.2), so no trails.
      aiTrail: TomAiTrailController(
        trails: _aiTransports.candidates.isEmpty ? null : _aiSessions.trails,
      ),
      ai: WebworkAiController(
        provider: _aiProvider(_aiTransports),
        notices: _aiNotices.stream,
        diagnostics: _diagnostics,
        // The D13 §9 workspace pin is chosen from what is answering, never
        // typed — a window's identity is the basename of its
        // `.code-workspace` without the extension, which is regularly not the
        // folder name a user would guess. The scan lives in
        // `tom_vscode_scripting_api`; the shell may name neither it nor
        // `tom_core_agentic`'s `agent_sdk.dart` (S26), so this root performs it and hands back the
        // plain result.
        discoverWorkspaces: webworkDiscoverHostedAiWorkspaces,
        // D13 §9 `ai.nodePath` (woneqrb4): the same search the standalone
        // transport runs, so what the panel's Discover shows is what the
        // transport will do.
        discoverNode: (settings) =>
            webworkDesktopNodeResolver(settings, diagnostics: _diagnostics)(),
        persistSettings: (settings) async =>
            await _settings?.persistAi(settings) ?? false,
        persistAgentToolSettings: (settings) async =>
            await _settings?.persistAgentTools(settings) ?? false,
        // D13 §8's explicit retry, behind the status-line indicator
        // (woneprpd106). The selector re-reports its outcome, so a retry that
        // fails says why again.
        retryAvailability: () => _aiTransports.retry(),
        // D13 §8 / §2.3 (woneqr26): when the gate is shut because the AI
        // server is not installed, the notice offers Install. The selector
        // installs and then retries, so success opens the gate; the shell is
        // told either way because the gate is read live.
        serverInstall: WebworkAiServerInstall(
          isNeeded: () => _aiTransports.needsInstall,
          explanationUrl: agentSdkInstallExplanationUrl,
          run: (onProgress) async {
            final outcome = await _aiTransports.install(onProgress: onProgress);
            if (mounted) _app.ai.refresh();
            return outcome.failure;
          },
        ),
      ),
      // D32/D33 §5. The shell gets the **port**; the interpreter stays behind
      // it, which is what keeps `tom_webwork_ui` free of `tom_d4rt` (arc §5
      // rule 4). A build that wanted no scripting would pass nothing here and
      // every run affordance would be absent rather than disabled (§1.2).
      scripts: WebworkScriptController(
        host: _scriptHost,
        diagnostics: _diagnostics,
        // D3 §1.1: where the ceiling is kept is this root's decision, as for
        // every other group.
        persistSettings: (settings) async =>
            await _settings?.persistScripting(settings) ?? false,
      ),
    );
    // D13 §2.3 / §9: the hosted workspace pin reaches the transport. The
    // controller notifies when its settings are adopted at hydration and when
    // the panel applies a new pin; either way a changed pin rebuilds the
    // selector.
    _app.ai.addListener(_onAiSettings);
    // Wire the local-filesystem lifecycle commands into the shell chrome.
    // D3 §6's forget scrubs every trace this root keeps for a location, so it
    // is built over all of them, read when the user asks — the key store is
    // replaced once the settings container opens.
    _app.actions = WebworkLocalFileActions(
      _app,
      forgetting: (locations) => TomLocationForgetting(
        locations: locations,
        keyStore: _keys.store,
        keyRegistries: [_keys.provider, _keys.collaborationProvider],
        cache: _cache.cache,
        journal: _journal,
        backends: _storageBackends,
      ),
    );
    // D33 §3: the analyzer-backed editor where start-up proved it analyses;
    // otherwise the §3.7 editor, and the reason in the D3 §7 log.
    final opening = widget.scriptEditor;
    _app.scriptSourceEditor = opening?.editor;
    final reason = opening?.unavailableReason;
    if (reason != null) {
      _diagnostics.log(
        TomDiagnosticEvent(
          operation: 'script.editor.unavailable',
          level: TomDiagnosticLevel.warn,
          fields: {'reason': reason},
        ),
      );
    }
    // Register the production content-type editors (documents / spreadsheets /
    // calendars) into the shell's content-view registry (swd21).
    registerWebworkContentViews(_app);
    // D36: the Workspace area over local folders. This root has a file system,
    // so it registers the browser; its roots, filters and presets arrive with
    // the device file at hydration.
    registerWebworkWorkspace(
      _app,
      browser: _workspaceBrowser,
      pickFolder: () => const WebworkNativeFilePickers().directory(),
    );
    _scheduler.start();
    unawaited(_hydrate());
    // Probed independently of `_hydrate`, because it depends on nothing the
    // settings container holds and waiting on a KDBX read would keep every AI
    // affordance disabled for no reason. `initialize` never throws — an
    // unreachable transport is the ordinary offline case and reports itself
    // through the notice stream.
    unawaited(_probeAi());
  }

  /// Opens the settings container, then loads the P8 keys it holds, then hands
  /// each D3 §1.2 group to the object that runs on it.
  ///
  /// **The container comes first.** Its own key is not a P8 key: D3 §1.4 mints
  /// it and keeps it in the platform secret store, precisely so the `keys`
  /// group can live *inside* the container. Hydrating the key controller first
  /// would therefore find nothing and then unlock nothing — the ordering here
  /// is the one the spec's key hierarchy dictates, not a preference.
  Future<void> _hydrate() async {
    final WebworkAppSettings settings;
    TomDeviceSettings? device;
    try {
      settings = await WebworkAppSettings.local(
        keys: _documentKeys,
        secrets: widget.secrets ?? webworkPlatformSecretStore,
        directory: widget.dataDirectory,
        device: widget.device,
        diagnostics: _diagnostics,
      );
      device = settings.device;
      await settings.hydrate();
    } finally {
      // The cache waits on this, and a read waits on the cache — so it is
      // told on every exit, including the one where the settings did not
      // load, where it runs on the platform defaults.
      await _cache.adopt(device);
    }
    // Whatever hydration could not do is the user's to know, and this is the
    // hand-off: the settings layer logged its own events, and the shell — the
    // one permanent widget — shows the sentences. Drained before the `mounted`
    // check below, because the notices live on the app state and survive this
    // widget going away mid-hydration.
    for (final notice in settings.takeNotices()) {
      _app.reportNotice(notice);
    }
    // The once-said notice above; this is the state that lasts (D3 §1.4).
    _settingsStorage.state = settings.storageState;
    // The `keys` group exists only once the container has been read; before
    // then the controller keeps its in-session store, which is the truthful
    // state rather than a stub that answers null for a key that is on disk.
    // Adopted, not assigned: a key the prompt was told to remember while the
    // container was still opening is carried into the group, so "remember"
    // ticked in the first seconds after launch is not lost at the next one.
    final keyStore = settings.keyStore;
    if (keyStore != null) await _keys.adoptStore(keyStore);
    if (!mounted) return;
    _settings = settings;
    _adoptSettings(settings);
    _bindDeviceTheme(settings.device);
    _bindAiTrail(settings.device);
    await _bindWorkspace(settings.device);
    await _restoreLayout(settings.device);
    await _openOnLaunch();
    await _reconcileLogLocation(settings);
  }

  /// Hands each D3 §1.2 group to the object that runs on it — on launch, and
  /// again after a retried bootstrap has read the container (woneqrb9).
  void _adoptSettings(WebworkAppSettings settings) {
    // D3 §1.2 `identity`: who annotations are attributed to. Adopted rather
    // than applied, so reading the container does not immediately commit it
    // back — the same distinction the sync group makes two lines down. Absent
    // an identity the controller keeps its `unknown` default, which is a real
    // value ("this build never asked") rather than a blank the panel would
    // render as a nameless author.
    if (!settings.identity.isUnknown) {
      _app.annotations?.identity = settings.identity;
    }
    // D3 §1.2 roaming `preferences`: the theme follows the user between
    // devices. Adopted rather than applied, for the reason the sync group is —
    // writing back what we just read would author a settings revision on every
    // launch — and the write path is bound here because *where* settings live
    // is this root's decision (D3 §1.1), not the shell's.
    _app.preferences
      ..adopt(settings.preferences)
      ..persist = settings.persistPreferences;
    // D3 §1.2 `locations`: bound here rather than at construction because the
    // actions are built in `initState` and the container is read after the
    // first frame. Until then the open flow offers nothing and registers
    // nothing, which is the truthful state.
    final actions = _app.actions;
    if (actions is WebworkLocalFileActions) actions.locations = settings;
    // Through the controller rather than the scheduler, so the settings panel
    // rebuilds on the values it is showing — and by the *adopting* path, so
    // reading the container does not immediately commit it back.
    _app.sync.adoptSettings(settings.sync);
    // Adopted, never applied: a backend change is a D11 §5 migration that
    // copies annotations, so the controller deliberately leaves folders that
    // are already open on the store they were opened with.
    _app.annotations?.adoptSettings(settings.collaboration);
    // Adopted rather than applied, so reading the container does not write it
    // back. Adopting notifies, and a stored pin rebuilds the selector over the
    // pinned transport ([_onAiSettings]).
    _app.ai.adoptSettings(settings.ai);
    _app.ai.adoptAgentToolSettings(settings.agentTools);
    // D3 §1.2 `scripting` — the D32 §4.3.2 ceiling. Assigned rather than
    // adopted because there is nothing to adopt: the group is read-only to the
    // app (no settings surface writes it yet), so there is no round trip to
    // avoid.
    _app.scripts.adoptSettings(settings.scripting);
  }

  /// Opens the documents named on the command line (woneqrb8), after the
  /// restore: the `keys` group is hydrated by then, so a KDBX document opens
  /// with its remembered key, and a stored or session token opens a GitHub
  /// one. Each lands as a picked open does — the lifecycle, the location
  /// registered, the workspace told — and is written into the remembered
  /// layout by the persistence the restore armed, so the next start restores
  /// it without the argument.
  ///
  /// Never a dialog: a launch has no prompt to show, so one that would need
  /// a key or a token typed is reported and skipped, as a restore does.
  Future<void> _openOnLaunch() async {
    for (final locator in widget.openOnLaunch) {
      if (!mounted) return;
      if (_app.workspace.handleFor(locator) != null) continue;
      WebworkOpenDocument? open;
      String? why;
      try {
        open = await _app.lifecycle.open(locator);
      } on TomKeyRequiredException {
        why =
            'It needs its key, and a launch does not ask for one; open it '
            'to enter the key.';
      } on TomTokenRequiredException {
        why =
            'It needs an access token, and a launch does not ask for one; '
            'open it to enter the token.';
      } on Exception catch (error) {
        why = _openFailure(locator, error);
      } on StateError catch (error) {
        why = _openFailure(locator, error);
      }
      if (open == null) {
        final notice = TomDiagnosticNotice(
          operation: 'launch.open.failed',
          fields: {'locator': locator},
          message: '"$locator" was not opened at launch. $why',
        );
        _diagnostics.log(notice.event);
        _app.reportNotice(notice);
        continue;
      }
      if (!mounted) return;
      final actions = _app.actions;
      if (actions is WebworkLocalFileActions) await actions.remember(locator);
      _app.workspace.openDocument(open);
      _diagnostics.log(
        TomDiagnosticEvent(
          operation: 'launch.open',
          fields: {'locator': locator},
        ),
      );
    }
  }

  String _openFailure(String locator, Object error) =>
      webworkStorageFailureNotice(
        step: WebworkStorageStep.open,
        locator: locator,
        error: error,
      ).message;

  /// D4 §5 "Appearance": this device's theme, the one device key that
  /// shadows a user setting (`preferences.themeMode`). Adopted from the file,
  /// and written back through the file's one writer queue.
  void _bindDeviceTheme(TomDeviceSettings? device) {
    if (device == null) return;
    _app.device
      ..adoptThemeOverride(device.appearanceThemeMode)
      ..persistThemeOverride = (mode) async {
        device.appearanceThemeMode = mode;
        try {
          await device.save(message: 'Set the Webwork theme for this device');
          return true;
        } on TomStorageException {
          return false;
        }
      };
  }

  /// D13 §12.5: the trail panel's open state and height (`aiTrailPanel`) and
  /// whether a run opens it (`aiTrailAutoOpen`) are **device** settings —
  /// adopted from the file, written through its one writer queue.
  void _bindAiTrail(TomDeviceSettings? device) {
    _bindTrailFiles(device);
    _bindAiSessions(device);
    if (device == null) return;
    Future<bool> save(String message) async {
      try {
        await device.save(message: message);
        return true;
      } on TomStorageException {
        return false;
      }
    }

    _app.aiTrail
      ..adopt(
        open: device.aiTrailPanelOpen,
        height: device.aiTrailPanelHeight,
        autoOpen: device.aiTrailAutoOpen,
      )
      ..persistPanel = (open, height) {
        device.setAiTrailPanel(open: open, height: height);
        return save('Record the Webwork AI trail panel');
      }
      ..persistAutoOpen = (autoOpen) {
        // The default states nothing, so "on" removes the key.
        device.aiTrailAutoOpen = autoOpen ? null : false;
        return save('Set whether an AI run opens the Webwork trail');
      };
  }

  /// D13 §12.8: the sessions the user created are **device** settings
  /// (`aiSessions`), because a quest session names a folder on this machine.
  /// A quest session's trail and history go into its quest folder, and the
  /// quest folders offered are those under the registered Workspace roots.
  void _bindAiSessions(TomDeviceSettings? device) {
    final trail = _app.aiTrail;
    if (!trail.isAvailable) return;
    final registry = trail.registry;
    final media = <String, LlmTrailMedium>{};
    _trailWriter.questTargetFor = (session) {
      final folder = registry.byId(session)?.questFolder;
      if (folder == null) return null;
      return LlmQuestTarget(
        folder: folder,
        medium: media.putIfAbsent(
          folder,
          () => WebworkBundleTrailMedium(
            TomDirectoryBundleMedium(Directory(folder)),
          ),
        ),
      );
    };
    trail.questFolders = () => webworkQuestFoldersUnder([
      for (final root in _workspaceBrowser.settings.roots) root.path,
    ]);
    if (device == null) return;
    registry
      ..adopt(device.aiSessions)
      ..persist = (sessions) async {
        device.aiSessions = sessions;
        try {
          await device.save(message: 'Record the Webwork AI sessions');
          return true;
        } on TomStorageException {
          return false;
        }
      };
  }

  /// D13 §12.6: the trail directory for the device setting [setting].
  WebworkAiTrailDirectory _resolveTrailDirectory(String? setting) =>
      webworkResolveAiTrailDirectory(
        setting: setting,
        commandLine: widget.trailDirectory,
        workingDirectory: widget.workingDirectory,
        dataDirectory: widget.dataDirectory,
      );

  /// Points the writer at [directory] and tells the panel and Settings.
  Future<void> _useTrailDirectory(
    WebworkAiTrailDirectory directory,
    String? setting,
  ) async {
    if (directory.path != _trailDirectory.path ||
        directory.rule != _trailDirectory.rule) {
      _trailDirectory = directory;
      await _trailWriter.retarget(
        medium: WebworkBundleTrailMedium(
          TomDirectoryBundleMedium(Directory(directory.path)),
        ),
        directory: directory.path,
        reason: directory.rule.reason,
      );
    }
    _app.aiTrail.showDirectory(
      TomAiTrailDirectoryInfo(
        path: directory.path,
        reason: directory.rule.reason,
        setting: setting,
      ),
    );
  }

  /// D13 §12.6 / §12.7: the header's trail file per session, the memory-only
  /// switch, and the Settings row that moves the directory.
  void _bindTrailFiles(TomDeviceSettings? device) {
    final trail = _app.aiTrail;
    if (!trail.isAvailable) return;
    trail
      ..trailFileFor = (session) {
        final memoryOnly = _trailWriter.isMemoryOnly(session);
        return TomAiTrailFileStatus(
          path: _trailWriter.fileFor(session),
          memoryOnly: memoryOnly,
          reason: memoryOnly
              ? "this session's latest run drew on an encrypted document."
              : trail.registry.byId(session)?.questFolder != null
              ? "the session's quest folder"
              : _trailWriter.reason,
          keepOnDisk: memoryOnly
              ? () => _trailWriter.keepOnDisk(session)
              : null,
        );
      }
      ..applyDirectory = (path) async {
        var saved = false;
        if (device != null) {
          device.aiTrailDirectory = path;
          try {
            await device.save(message: 'Set the Webwork AI trail directory');
            saved = true;
          } on TomStorageException {
            saved = false;
          }
        }
        await _useTrailDirectory(_resolveTrailDirectory(path), path);
        return saved;
      };
    final setting = device?.aiTrailDirectory;
    unawaited(_useTrailDirectory(_resolveTrailDirectory(setting), setting));
  }

  /// D36 §13: the Workspace browser's roots, filters, presets and todo-file
  /// boards live in **device** settings — adopted from the file without
  /// writing it, then written through the file's one writer queue as they
  /// change.
  Future<void> _bindWorkspace(TomDeviceSettings? device) async {
    if (device == null) {
      await _workspaceBrowser.start();
      return;
    }
    _workspaceBrowser.write = (settings) async {
      device
        ..workspaceRoots = settings.encodeRoots()
        ..workspaceLastRoot = settings.lastRoot
        ..workspaceFilters = settings.encodeFilters()
        ..workspacePresets = settings.encodePresets()
        ..workspaceBoards = settings.encodeBoards();
      try {
        await device.save(message: 'Record the Webwork workspace roots');
        return true;
      } on TomStorageException {
        return false;
      }
    };
    await _workspaceBrowser.adopt(
      WebworkWorkspaceSettings.decode(
        roots: device.workspaceRoots,
        lastRoot: device.workspaceLastRoot,
        filters: device.workspaceFilters,
        presets: device.workspacePresets,
        boards: device.workspaceBoards,
      ),
    );
  }

  /// D4 §2.1/§2.2/§3.2: the side panel's width, the pane and tab arrangement
  /// and the phone overlay cluster's corner and arrangement live in **device**
  /// settings, written as they change and restored here.
  ///
  /// After the `keys` group is hydrated, on purpose: the restore opens each
  /// remembered document through the lifecycle without prompting, so a KDBX
  /// document comes back exactly when a key this device remembers opens it.
  Future<void> _restoreLayout(TomDeviceSettings? device) async {
    if (device == null) {
      await restoreWebworkWorkspace(_app, null);
      return;
    }
    _app.layoutPersistence.write = (layout) async {
      device
        ..sidePanelWidth = layout.sidePanelWidth
        ..overlayClusterCorner = layout.overlayCorner?.name
        ..overlayClusterArrangement = layout.overlayArrangement?.name
        ..workspaceLayout = layout.encode();
      try {
        await device.save(message: 'Record the Webwork workspace layout');
        return true;
      } on TomStorageException {
        // The layout is a convenience: a device file that cannot be written
        // leaves the next start on the arrangement it had before.
        return false;
      }
    };
    // D4 §5's "Reset pane layout": the five layout keys go, so the next start
    // lays the shell out from its defaults as this one now is.
    _app.layoutPersistence.clear = () async {
      device.clearLayout();
      try {
        await device.save(message: 'Reset the Webwork workspace layout');
        return true;
      } on TomStorageException {
        return false;
      }
    };
    await restoreWebworkWorkspace(
      _app,
      WebworkWorkspaceLayout.decode(
        device.workspaceLayout,
        sidePanelWidth: device.sidePanelWidth,
        overlayCorner: WebworkOverlayCorner.named(device.overlayClusterCorner),
        overlayArrangement: WebworkOverlayArrangement.named(
          device.overlayClusterArrangement,
        ),
      ),
    );
  }

  /// D3 §7.1: the log's location lives in **device** settings.
  ///
  /// Two directions, and both are needed for the sentence to be true. A device
  /// that states a path wins, because stating one is the only way a user has to
  /// move the log. A device that states none is *told* where the log is, so the
  /// file names the location rather than the location being folklore about
  /// where this build happens to put things.
  ///
  /// The write is guarded on the value differing, because it is a commit and a
  /// launch that rewrote an unchanged file would be a launch that touched the
  /// disk for nothing.
  ///
  /// The level is read here too, from the same file and for the same reason,
  /// but only in one direction: a device that states none gets `info`, and
  /// nothing is written for it — unlike the path, the default level says
  /// nothing a reader of the file needs to find.
  Future<void> _reconcileLogLocation(WebworkAppSettings settings) async {
    final device = settings.device;
    if (device == null) return;
    _diagnosticsLog.device = device;
    _diagnostics.minimumLevel =
        device.diagnosticsLogLevel ?? TomDiagnosticLevel.info;
    final stated = device.diagnosticsLogPath;
    if (stated != null) {
      _diagnostics.path = stated;
      return;
    }
    device.diagnosticsLogPath = _diagnostics.path;
    try {
      await device.save(message: 'Record the Webwork diagnostics log location');
    } on TomStorageException {
      // The location is a convenience, the log is not. A device file that
      // cannot be written leaves the sink exactly where it was.
    }
  }

  /// Selects a transport, then tells the controller the verdict changed.
  ///
  /// The second half is not optional: the §8 gate reads the provider live, so
  /// the affordances that are disabled right now only re-enable when something
  /// notifies. This is that something.
  Future<void> _probeAi() {
    final selector = _aiTransports;
    return _enqueueAi(selector.initialize);
  }

  /// The transports for [settings]: the injected ones, or the production pair
  /// with the hosted transport pinned to `ai.hostedWorkspace`.
  List<AgentSdkServerTransport> _transportsFor(WebworkAiSettings settings) =>
      widget.aiTransports?.call(settings) ??
      [
        HostedCliServerAiTransport(workspaceName: settings.hostedWorkspace),
        // woneqr26: the server runs from `<data>/ai`, where the user's Install
        // put it — the build ships its source, never the Agent SDK. woneqrb4:
        // on the Node the search finds or `ai.nodePath` names, never a bare
        // `node` — a Finder-launched app has no Node on its PATH.
        webworkStandaloneAiTransport(
          appDataDirectory: widget.dataDirectory,
          node: webworkDesktopNodeResolver(settings, diagnostics: _diagnostics),
        ),
      ];

  /// A selector over [settings]' transports, its notices forwarded to the
  /// shell's one stream.
  AgentSdkTransportSelector _selectorFor(WebworkAiSettings settings) {
    final selector = AgentSdkTransportSelector(_transportsFor(settings));
    _aiPin = (settings.hostedWorkspace, settings.nodePath);
    unawaited(_aiNoticeForward?.cancel());
    _aiNoticeForward = selector.notices.listen((notice) {
      if (!_aiNotices.isClosed) _aiNotices.add(notice.message);
    });
    return selector;
  }

  /// D13 §2.3 / §9: a changed `ai.hostedWorkspace` pin or `ai.nodePath`
  /// rebuilds the selector over the pinned transport and the newly resolved
  /// Node, then probes it.
  ///
  /// Rebuilt rather than re-pinned: the hosted transport resolves its port
  /// when it connects, so a pin is a property of the transport from its
  /// construction, and a selector already holding a connected one would keep
  /// answering from the old window; the standalone transport keeps the Node
  /// it resolved for its lifetime, so a new path is a new transport. The
  /// replaced selector is disposed before the new one probes, in the order
  /// the work was asked for.
  /// The D13 provider over [selector], holding the D35 §10 `agentTools`
  /// switch: off, it reports no tool use and neither transport is handed a
  /// tool declaration. Read live, so a switch flipped in the settings panel
  /// takes effect on the next request.
  AgentSdkSessionProvider _aiProvider(AgentSdkTransportSelector selector) =>
      webworkAiProvider(
        selector: selector,
        sessions: _aiSessions,
        agentToolsEnabled: () => _app.ai.agentToolSettings.enabled,
      );

  void _onAiSettings() {
    if (_aiClosed) return;
    final settings = _app.ai.settings;
    if ((settings.hostedWorkspace, settings.nodePath) == _aiPin) return;
    final previous = _aiTransports;
    final next = _selectorFor(settings);
    _aiTransports = next;
    // Notifies, and lands back here with the pin already current.
    _app.ai.provider = _aiProvider(next);
    unawaited(
      _enqueueAi(() async {
        await previous.dispose();
        await next.initialize();
      }),
    );
  }

  /// Runs [step] after the selector work already asked for, then tells the
  /// controller the verdict may have changed — the §8 gate reads the provider
  /// live, so the affordances that are disabled right now only re-enable when
  /// something notifies.
  Future<void> _enqueueAi(Future<void> Function() step) =>
      _aiQueue = _aiQueue.then((_) async {
        if (_aiClosed) return;
        await step();
        if (mounted && !_aiClosed) _app.ai.refresh();
      });

  @override
  void dispose() {
    unawaited(_scheduler.dispose());
    _aiClosed = true;
    _app.ai.removeListener(_onAiSettings);
    final selector = _aiTransports;
    final forward = _aiNoticeForward;
    if (forward != null) unawaited(forward.cancel());
    unawaited(
      _aiQueue.then((_) async {
        // The sessions first: each holds a connection to what the selector
        // started, and a standalone session holds a Node child of its own.
        // The trail writer before them: it flushes what the runs left.
        await _trailWriter.dispose();
        await _aiSessions.dispose();
        await selector.dispose();
        await _aiNotices.close();
      }),
    );
    // Before the app state, which holds the controller that points at it: the
    // host owns a resident isolate and nothing else in the process will free
    // it.
    unawaited(_scriptHost.dispose());
    _workspaceBrowser.dispose();
    _app.dispose();
    // The remote backends hold HTTP clients; the store closes each one.
    _lifecycle.close();
    _settingsStorage.dispose();
    tomLog.logOutput = _previousTomLogOutput;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Rebuilt from the controller rather than from a field of this state: the
    // settings panel writes the theme, and the panel is below the `MaterialApp`
    // that has to change. A `setState` here would need the panel to reach back
    // up through the root, which is the coupling the controller replaces.
    return ListenableBuilder(
      listenable: Listenable.merge([_app.preferences, _app.device]),
      builder: (context, _) => _buildApp(
        context,
        // D4 §5: the device theme, when this device states one, shadows the
        // roaming one.
        _app.device.effectiveTheme(_app.preferences.preferences.themeMode),
      ),
    );
  }

  Widget _buildApp(BuildContext context, WebworkThemeMode themeMode) {
    return MaterialApp(
      title: 'Webwork',
      // The debug ribbon sits on the icon bar's last buttons.
      debugShowCheckedModeBanner: false,
      theme: webworkLightTheme(),
      darkTheme: webworkDarkTheme(),
      // D3 §1.2 roaming `preferences`. `system` is a real choice, not the
      // absence of one, and maps to Flutter's own `ThemeMode.system` — so
      // "follow the platform" behaves identically whether the user picked it or
      // never opened the setting.
      themeMode: switch (themeMode) {
        WebworkThemeMode.system => ThemeMode.system,
        WebworkThemeMode.light => ThemeMode.light,
        WebworkThemeMode.dark => ThemeMode.dark,
      },
      home: WebworkAppScope(
        state: _app,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );
  }
}
