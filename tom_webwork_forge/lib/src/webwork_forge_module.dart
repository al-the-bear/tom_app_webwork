import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:file_selector/file_selector.dart' show getSaveLocation;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_forge_core/tom_forge_core.dart'
    show
        EditorListChangeEvent,
        ForgeContextMenuContribution,
        ForgeDiagnosticCollection;
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_ai_trail_ui/tom_ai_trail_ui.dart';
import 'package:tom_credentials_ui/tom_credentials_ui.dart';
import 'package:tom_host_ui/tom_host_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';
import 'package:tom_core_agentic/agent_sdk.dart'
    show agentSdkInstallExplanationUrl;
import 'package:tom_core_agentic/agent_tools.dart' show AgentAuditLog;
import 'package:tom_llm/tom_llm.dart' show LlmTrailFileWriter;
import 'package:uuid/uuid.dart';

import 'forge_context_target.dart';
import 'forge_diagnostics.dart';
import 'forge_shell_actions.dart';
import 'forge_status_items.dart';
import 'forge_webwork_editor.dart';
import 'webwork_application.dart';

/// Opens the D3 §1.1 device settings container a hosted Webwork keeps its
/// settings and remembered keys in (D12 §5).
///
/// Handed the module's document key provider — the container's own key comes
/// from the platform secret store, but the bootstrap binds the document
/// registry it opens — and the module's diagnostics sink, so a container that
/// cannot be opened is a problem in Forge's Problems panel.
typedef WebworkForgeSettingsOpener =
    Future<WebworkAppSettings> Function(
      TomKdbxKeyProvider keys,
      TomDiagnostics diagnostics,
    );

/// The production [WebworkForgeSettingsOpener]: the container in [directory],
/// its key minted into (and read back from) the platform keychain.
///
/// [directory] is the Forge host's decision — where this machine's
/// Webwork device state lives — exactly as it is the standalone root's. The
/// container is Webwork's own file in Webwork's own format; nothing reaches
/// Forge's configuration, module storage or secret store.
///
/// [device] is the host's object for the device file, when the host read it
/// before the first frame (the formula-backend choice does): one object per
/// file, because its writes are queued on the object and two would refuse
/// each other's. Null reads the file here.
WebworkForgeSettingsOpener webworkForgeDeviceSettings({
  required String directory,
  TomSecretStore secrets = webworkPlatformSecretStore,
  TomDeviceSettings? device,
}) =>
    (keys, diagnostics) => WebworkAppSettings.local(
      keys: keys,
      secrets: secrets,
      directory: directory,
      device: device,
      diagnostics: diagnostics,
    );

/// What the module's session state is built over: the keys, the §6
/// diagnostics sink, the §5 settings container — and the session's document
/// store, sync loop and annotation controller (D11 §1.1, D28 §9).
class WebworkForgeHosting {
  const WebworkForgeHosting({
    required this.keys,
    required this.keyProvider,
    required this.diagnostics,
    required this.backends,
    required this.documents,
    required this.sync,
    this.annotations,
    this.tokens,
    this.cache,
    this.settings = _noSettings,
    this.settingsStorage,
    this.ai,
    this.scriptHost,
    this.scriptEditor,
    this.auditLog,
    this.formulaBackend,
    this.deviceLocation,
  });

  /// Hosting with keys of its own, a local-filesystem store, no sync loop, no
  /// collaboration, no cache and no diagnostics — for a state that is not one
  /// of the module's documents, such as a tool writing a document. The
  /// module's own sessions register every desktop tier (D3 §5); a tool
  /// writing a local file needs the one.
  factory WebworkForgeHosting.fresh() {
    final provider = TomKdbxKeyProvider();
    const backends = <TomStorage>[TomLocalFileSystemStorage()];
    final documents = WebworkDocumentStore(
      backends: backends,
      codecs: [
        const WebworkBundleDocumentCodec(),
        WebworkKdbxDocumentCodec(keys: provider),
      ],
    );
    return WebworkForgeHosting(
      keys: WebworkKeyController(
        provider: provider,
        store: TomInMemoryKeyStore(),
      ),
      keyProvider: provider,
      diagnostics: const TomNullDiagnostics(),
      backends: backends,
      documents: documents,
      sync: WebworkSyncController.unsynced(documentStore: documents),
    );
  }

  static WebworkAppSettings? _noSettings() => null;

  final WebworkKeyController keys;

  /// The KDBX binding [keys] resolves through, which the KDBX codec needs.
  final TomKdbxKeyProvider keyProvider;
  final TomDiagnostics diagnostics;

  /// The storage backends this host resolves locators through — the set
  /// [documents] was built over: every desktop tier for a module session
  /// (`webworkDesktopStorageTiers`), the local filesystem alone for a
  /// [WebworkForgeHosting.fresh] one.
  final List<TomStorage> backends;

  /// The one document store of the session: the session state's lifecycle
  /// opens and saves through it, the sync loop converges through it, and a
  /// folder's collaboration sync unit addresses its container through it —
  /// so a save and a sync cannot reconcile different files.
  final WebworkDocumentStore documents;

  /// The session's D28 loop, shared by every hosted document: Forge's open
  /// tabs are one workspace, and the D28 §8 indicator aggregates over it.
  final WebworkSyncController sync;

  /// The session's D11 annotation controller — one store per folder, shared
  /// by every document Forge has open in it — or null for a hosting that
  /// carries no collaboration (a [WebworkForgeHosting.fresh] one).
  final WebworkAnnotationController? annotations;

  /// The D3 §1.2 `tokens` group over the module's container, for the token
  /// prompt and the Settings area's Tokens section; null without a container.
  final TomTokenKeeper? tokens;

  /// The D3 §3 cache's settings, for the Settings area's cache section — the
  /// session's device cache, which the GitHub tier reads through; null for a
  /// hosting that keeps none.
  final WebworkCacheController? cache;

  /// The module's settings container, or null while it has not been opened —
  /// or when the host gave the module none.
  ///
  /// A getter rather than a value, for the reason the standalone root reads
  /// its container through one: the container opens after the first document
  /// may already be showing, and every write path reads it at the moment of
  /// the write. A write before it exists answers `false`, which the settings
  /// panel shows as "applied, but not saved" — the truthful state.
  final WebworkAppSettings? Function() settings;

  /// The Settings area's banner state for the container (D3 §1.3/§1.4), or
  /// null when the module keeps no container.
  final WebworkSettingsStorageStatus? settingsStorage;

  /// D13 on this host — the transports, their selector and the sessions —
  /// the wiring the standalone desktop root holds too; null for a state with
  /// no AI.
  final WebworkDesktopAi? ai;

  /// The D32 script host; null for a state that runs no scripts, which then
  /// shows no Run affordance (D32 §1.2).
  final WebworkScriptHost? scriptHost;

  /// D33 §3's analyzer-backed script editor, as the host proved it at
  /// start-up — the summary bundles are a root's assets — or null, which
  /// leaves the §3.7 editor.
  final WebworkScriptEditorOpening? scriptEditor;

  /// The D35 §6 audit trail, persisted by the host; null keeps it in memory.
  final AgentAuditLog? auditLog;

  /// The D34 §4.1 formula backend the host chose before any sheet was
  /// evaluated; null for a host that offers no choice (S25).
  final WebworkFormulaBackendChoice? formulaBackend;

  /// Where this device's settings file is, for the Settings area's "This
  /// device" tab; null for a host that keeps none.
  final String? deviceLocation;

  /// The D3 §1.2 `collaboration` write, for a state that carries an
  /// annotation controller — pass it as `persistSettings`.
  Future<bool> persistCollaboration(WebworkCollaborationSettings value) async =>
      await settings()?.persistCollaboration(value) ?? false;

  /// The D3 §1.2 `identity` write, for a state that carries an annotation
  /// controller — pass it as `persistIdentity`.
  Future<bool> persistIdentity(TomIdentity value) async =>
      await settings()?.persistIdentity(value) ?? false;
}

/// The hosted workspace for one opened document — the standalone desktop
/// root's wiring over the module's shared [WebworkForgeHosting]: the
/// session's document store (both wave-1 storage tiers, the bundle and KDBX
/// codecs), its sync loop and its annotation controller, the one content-view
/// registration both roots call, and every D3 §1.2 settings callback the
/// state's own controllers take, bound over the module's one container.
///
/// The callbacks are bound here, at construction, because the controllers
/// take them as constructor arguments; the groups the container holds are
/// *adopted* by the module (`webworkForgeAdoptSettings`), which also binds the
/// mutable ones (preferences, actions) on any state, including one a custom
/// `createApp` built. The sync and collaboration callbacks are the session's,
/// bound once by the module on the shared controllers.
WebworkAppState webworkForgeDefaultApp(WebworkForgeHosting hosting) {
  final settings = hosting.settings;
  // The D35 §10 switch, read live once the state exists.
  bool Function() agentTools = () => false;
  // Discovery and install exist only where a transport is configured: a
  // window scan is a port scan, and a build without AI offers none.
  final ai = hosting.ai != null && hosting.ai!.configured ? hosting.ai : null;
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    // D3 §6: the desktop clipboard binding — concealed where this host's
    // runner answers the channel, the portable text comparison where not.
    clipboardPort: webworkDesktopClipboardPort,
    lifecycle: WebworkLifecycleController(
      keys: hosting.keys,
      backends: hosting.backends,
      store: hosting.documents,
      diagnostics: hosting.diagnostics,
    ),
    keys: hosting.keys,
    tokens: hosting.tokens,
    diagnostics: hosting.diagnostics,
    settingsStorage: hosting.settingsStorage,
    cache: hosting.cache,
    sync: hosting.sync,
    audit: hosting.auditLog,
    formulaBackend: hosting.formulaBackend,
    device: WebworkDeviceSettingsController(location: hosting.deviceLocation),
    // D11: the session's controller. The state retains its document's folder
    // on open and releases it on close, as the standalone state does; the
    // store is shared with every other hosted document in that folder.
    annotations: hosting.annotations,
    aiTrail: TomAiTrailController(trails: hosting.ai?.trails),
    ai: WebworkAiController(
      provider: hosting.ai?.provider(agentToolsEnabled: () => agentTools()),
      notices: hosting.ai?.notices,
      discoverWorkspaces: ai == null ? null : webworkDiscoverHostedAiWorkspaces,
      discoverNode: ai == null
          ? null
          : (settings) => webworkDesktopNodeResolver(
              settings,
              diagnostics: hosting.diagnostics,
            )(),
      retryAvailability: ai?.retry,
      serverInstall: switch (ai) {
        final ai? => WebworkAiServerInstall(
          isNeeded: () => ai.needsInstall,
          explanationUrl: agentSdkInstallExplanationUrl,
          run: (onProgress) => ai.install(onProgress: onProgress),
        ),
        null => null,
      },
      diagnostics: hosting.diagnostics,
      persistSettings: (value) async =>
          await settings()?.persistAi(value) ?? false,
      persistAgentToolSettings: (value) async =>
          await settings()?.persistAgentTools(value) ?? false,
    ),
    scripts: WebworkScriptController(
      host: hosting.scriptHost,
      diagnostics: hosting.diagnostics,
      persistSettings: (value) async =>
          await settings()?.persistScripting(value) ?? false,
    ),
  );
  app.preferences.persist = (value) async =>
      await settings()?.persistPreferences(value) ?? false;
  agentTools = () => app.ai.agentToolSettings.enabled;
  // D13 §2.3 / §9: a changed pin rebuilds the selector; the controller
  // notifies, and the provider over the new selector replaces the old.
  if (ai != null) {
    ai.onChanged = app.ai.refresh;
    app.ai.addListener(() {
      final provider = ai.repin(app.ai.settings, agentToolsEnabled: agentTools);
      if (provider != null) app.ai.provider = provider;
    });
  }
  app.scriptSourceEditor = hosting.scriptEditor?.editor;
  registerWebworkContentViews(app);
  return app;
}

/// Hands each D3 §1.2 group [settings] holds to the controller of [app] that
/// runs on it — by the **adopting** path, so reading the container does not
/// commit it back.
///
/// The same hand-off the standalone root makes after its container opens, to
/// the session state every document Forge has open lives in, so a theme
/// chosen in one tab is the theme of every other.
void webworkForgeAdoptSettings(
  WebworkAppState app,
  WebworkAppSettings settings,
) {
  if (!settings.identity.isUnknown) {
    app.annotations?.identity = settings.identity;
  }
  app.annotations?.adoptSettings(settings.collaboration);
  app.preferences
    ..adopt(settings.preferences)
    ..persist ??= settings.persistPreferences;
  app.sync.adoptSettings(settings.sync);
  app.ai.adoptSettings(settings.ai);
  app.ai.adoptAgentToolSettings(settings.agentTools);
  app.scripts.adoptSettings(settings.scripting);
}

/// The locator Forge's [uri] names, when it is a Webwork container by both
/// its name and its content — D12 §2.1's claim, as [WebworkForgeModule.openUri]
/// makes it. Null otherwise.
///
/// The extension selects the form ([WebworkDocumentFormat.fromLocator]), and
/// what is on disk must agree: a `.webwork` folder bundle must be a directory
/// (it has no bytes to probe), and a `.webwork.zip` or `.webwork.kdbx` must be
/// a file whose bytes [WebworkDocumentFormat.probe] confirms — the same probe
/// `ForgeWebworkEditor.canHandleContent` answers by, so the two claims cannot
/// disagree. Synchronous because Forge asks `openUri` synchronously, before
/// its own text read: a KDBX file is judged by its first eight bytes, a ZIP by
/// its whole archive, which is what finding the manifest needs.
///
/// A URI that is not a local path — any scheme but `file` — has no bytes this
/// can read and is declined.
String? webworkForgeClaim(Uri uri) {
  if (uri.scheme.isNotEmpty && uri.scheme != 'file') return null;
  var path = uri.scheme == 'file' ? uri.toFilePath() : uri.path;
  if (path.length > 1 && (path.endsWith('/') || path.endsWith(r'\'))) {
    path = path.substring(0, path.length - 1);
  }
  final WebworkDocumentFormat format;
  try {
    format = WebworkDocumentFormat.fromLocator(path);
  } on FormatException {
    return null;
  }
  if (format.isDirectory) {
    return FileSystemEntity.isDirectorySync(path) ? path : null;
  }
  final file = File(path);
  if (!FileSystemEntity.isFileSync(path)) return null;
  final List<int> bytes;
  try {
    bytes = format == WebworkDocumentFormat.kdbx
        ? _leadingBytes(file, 8)
        : file.readAsBytesSync();
  } on FileSystemException {
    return null;
  }
  return WebworkDocumentFormat.probe(path, bytes) == null ? null : path;
}

List<int> _leadingBytes(File file, int count) {
  final handle = file.openSync();
  try {
    return handle.readSync(count);
  } finally {
    handle.closeSync();
  }
}

/// What the user is told when a claimed `.webwork.kdbx` turns out, once its
/// key has opened it, to be somebody else's file (D12 §2.1): which file, that
/// it is not a Webwork document, and where it belongs instead.
String webworkForgeDeclinedMessage(String locator) {
  final trimmed = locator.endsWith('/')
      ? locator.substring(0, locator.length - 1)
      : locator;
  final name = trimmed.substring(trimmed.lastIndexOf('/') + 1);
  return '"$name" is not a Webwork document: it is a KeePass database '
      'without Webwork\'s markers, so Webwork has not opened it. Open it with '
      'TomPass or another KeePass application.';
}

/// D12 §4: registers Webwork with a Forge shell.
///
/// **One `WebworkAppState` per session, one editor per document.** The
/// session state ([app]) holds every document Forge has open — what the
/// standalone shell's state holds — so the Explorer, Search and Boards views
/// span all of them, as they do standalone. Forge owns the tabs (§4.2): each
/// `ForgeWebworkEditor` renders one document of that state
/// (`WebworkEditorPane.documentLocator`), its sections' tabs and the one last
/// in front. The two fronts follow each other: activating a Forge tab puts its
/// document's latest section in front of the session workspace, and opening a
/// section of another document — from the Explorer, a search hit, a board
/// card — brings that document's Forge tab forward. Closing a Forge tab closes
/// its document in the session; the state lives from [activate] to
/// [deactivate].
///
/// **`editors` is empty, by decision.** Forge routes a file to an editor
/// *instance* by `canHandle`, and returns that instance for any file it
/// claims, while a `ForgeWebworkEditor` is bound to one document. Webwork
/// documents are opened through [openUri] instead, which the shell asks before
/// it reads a file as text — something a directory bundle, a ZIP and an
/// encrypted container would not survive.
///
/// **Settings and remembered keys are Webwork's, in Webwork's container
/// (§5).** Given [openSettings], the module opens the D3 §1.1 device
/// container on [activate] — the same `WebworkAppSettings` the standalone
/// root binds, from `tom_webwork_desktop` — moves [keys] onto its `keys`
/// group, and binds the session state's settings callbacks over
/// that one object. Without it, nothing outlives the process, and the
/// Settings panel says each edit was applied but not saved. Forge's own
/// configuration, module storage and secret store are never written.
///
/// **A key remembered before the container has opened is kept.** The
/// container opens after [activate] returns — a keychain read and a key
/// derivation later — and a document opened in that window prompts on the
/// in-session store. The module *holds* what the prompt was told to remember
/// and carries it into the `keys` group the moment the container is open
/// ([WebworkKeyController.adoptStore]); it does not withhold the "remember"
/// option until then, because a prompt that cannot offer it looks like a bug
/// in exactly the seconds a user is most likely to meet it (woneqrb1).
///
/// **Both wave-1 storage tiers, hosted (D3 §5, D12 §1).** A session's
/// document store resolves locators through the set `tom_webwork_desktop`
/// builds for both desktop hosts (`webworkDesktopStorageTiers`): the local
/// filesystem and GitHub, the latter over the D3 §3 cache under
/// [dataDirectory] and the container's `tokens` group. So a `github:`
/// document opens, saves and joins the session's loop in Forge as it does in
/// the standalone app, the open command's picker offers a GitHub repository
/// beside a folder, and a token the hosted prompt is given is kept for the
/// session and written to the container when it is open — the standalone
/// root's decision, through the same `WebworkAppTokenSource` (woneqrc1).
///
/// **Collaboration is one controller per session (D11, D12 §5).** On
/// [activate] the module builds the session's document store, its D28 §9 sync
/// loop over the D3 §4 commit journal, and one `WebworkAnnotationController`
/// — folder-scoped stores built by the D11 factory `tom_webwork_desktop`
/// supplies to both desktop hosts, the §7.3 annotation queue and the §7.1.1
/// unpushed queue in the module's [dataDirectory], the §4.2 converter and the
/// collaboration sync units, each joining the loop through `trackUnit` as the
/// standalone shell's do. The session state carries that controller, so the
/// D11 §8.1 annotation panel (`webwork.annotate`), the Collaboration view
/// and the Collaboration and Identity settings sections are present in Forge
/// as they are standalone.
class WebworkForgeModule extends ForgeModule implements WebworkForgeLocations {
  WebworkForgeModule({
    this.navigatorKey,
    TomKeyStore? keyStore,
    WebworkAppState Function(WebworkForgeHosting hosting)? createApp,
    WebworkForgeSettingsOpener? openSettings,
    this.settingsLocation,
    this.dataDirectory,
    WebworkForgeStorageTiers? storageTiers,
    WebworkForgeAnnotationStores? annotationStores,
    TomPrintHtml? printHtml,
    TomPlaceOnClipboard? placeOnClipboard,
    WebworkAiTransportsFor Function(TomDiagnostics diagnostics)? aiTransports,
    WebworkScriptHost Function(TomDiagnostics diagnostics)? scriptHost,
    this.scriptEditor,
    this.auditLog,
    this.formulaBackend,
  }) : _createApp = createApp ?? webworkForgeDefaultApp,
       _aiTransports = aiTransports,
       _scriptHostFor = scriptHost,
       _keyStore = keyStore ?? TomInMemoryKeyStore(),
       _openSettings = openSettings,
       _storageTiers = storageTiers ?? webworkForgeStorageTiers,
       _annotationStores = annotationStores ?? webworkForgeAnnotationStores,
       _printHtml = printHtml,
       _placeOnClipboard = placeOnClipboard;

  /// The Forge shell's navigator — the host's dialog surface (D12 §5). The
  /// key prompt is shown on it; without it a document that needs a key is
  /// reported instead of prompted for.
  final GlobalKey<NavigatorState>? navigatorKey;

  final WebworkAppState Function(WebworkForgeHosting hosting) _createApp;

  final TomKeyStore _keyStore;
  final TomKdbxKeyProvider _keyProvider = TomKdbxKeyProvider();

  final WebworkForgeSettingsOpener? _openSettings;

  /// Where the container is, for the Settings area's banner — display only.
  final String? settingsLocation;

  /// The D13 §2.3 transports for an `ai` settings value — the host's
  /// decision, like the standalone root's: a desktop host passes
  /// `webworkDesktopAiTransports` over its data directory (the hosted VS Code
  /// CLI server and the standalone Node child), given the module's §6
  /// diagnostics, so the Node search is logged into Forge's Problems panel. Null configures none, and the
  /// hosted shell then shows no AI, as a build without transports does: which
  /// transports exist is a parameter rather than a literal because probing
  /// one is a port scan.
  final WebworkAiTransportsFor Function(TomDiagnostics diagnostics)?
  _aiTransports;

  /// Builds the D32 script host; null takes the D4rt host the standalone root
  /// runs. Built per activation and disposed on [deactivate]: it holds a
  /// resident worker isolate once a script has run.
  final WebworkScriptHost Function(TomDiagnostics diagnostics)? _scriptHostFor;

  /// D33 §3's analyzer-backed script editor as the host proved it at
  /// start-up (the summary bundles are the host's assets); null leaves the
  /// §3.7 editor.
  final WebworkScriptEditorOpening? scriptEditor;

  /// The D35 §6 audit trail the host persists; null keeps it in memory.
  final AgentAuditLog? auditLog;

  /// The D34 §4.1 formula backend the host chose before the first frame;
  /// null offers no choice (S25).
  final WebworkFormulaBackendChoice? formulaBackend;

  /// This activation's AI wiring, script host, Workspace browser, trail
  /// writer and device binding — what the standalone root builds in its
  /// `initState`, built here per activation.
  WebworkDesktopAi? _desktopAi;
  WebworkScriptHost? _scriptHost;
  WebworkWorkspaceBrowser? _workspaceBrowser;
  LlmTrailFileWriter? _trailWriter;
  WebworkDesktopDeviceBinding? _deviceBinding;

  /// This module's device-local directory: the D3 §4 commit journal, the D11
  /// §7.3 annotation queues and the §7.1.1 unpushed queues, and the D3 §3
  /// cache (`cache/`) live under it — device state that belongs to no
  /// document and must never travel to a remote. The host's decision, like
  /// the settings directory, and in the production host the same directory.
  ///
  /// Null keeps the queues and the cache in memory, which is honest rather
  /// than convenient: a module given no directory is one in which an
  /// annotation written offline does not survive the process, as a module
  /// given no [openSettings] is one in which no setting does.
  final String? dataDirectory;

  /// The D3 §5 storage-tier builder — the desktop one unless a test says
  /// otherwise.
  final WebworkForgeStorageTiers _storageTiers;

  /// The D11 store factory builder — the desktop one unless a test says
  /// otherwise.
  final WebworkForgeAnnotationStores _annotationStores;

  /// The journal medium over [dataDirectory] (or memory), shared by the D3 §4
  /// journal and every D11 queue of every session of this module.
  late final TomBundleMedium _deviceMedium = switch (dataDirectory) {
    final directory? => TomDirectoryBundleMedium(Directory(directory)),
    null => TomMemoryBundleMedium(),
  };

  /// The D3 §1.2 `tokens` group over the container, consulted lazily because
  /// the container opens after the first document may already be showing.
  late final WebworkAppTokenSource _tokens = WebworkAppTokenSource(
    () => _settings,
  );

  /// The session's shared objects, built on [activate] and released on
  /// [deactivate]; null in between.
  _WebworkForgeSession? _session;

  /// The session's annotation controller, or null while the module is not
  /// active.
  WebworkAnnotationController? get annotations => _session?.annotations;

  /// The session's sync loop, or null while the module is not active.
  WebworkSyncController? get sync => _session?.sync;

  /// The storage backends the session state resolves locators through —
  /// every desktop tier (D3 §5) — or null while the module is not active.
  List<TomStorage>? get storageBackends => _session?.tiers.backends;

  /// The session's D3 §3 cache, which its GitHub tier reads through, or null
  /// while the module is not active.
  WebworkDeviceCache? get cache => _session?.tiers.cache;

  /// The host capabilities the print and copy flows reach; the desktop print
  /// path and clipboard channel unless a test says otherwise.
  final TomPrintHtml? _printHtml;
  final TomPlaceOnClipboard? _placeOnClipboard;

  /// The §5 container, once opened and read; null before that, and for a
  /// module given no [openSettings].
  WebworkAppSettings? get settings => _settings;
  WebworkAppSettings? _settings;

  /// Completes when the container has been opened and read — or has failed
  /// to, which is logged — and every open document has adopted it.
  @visibleForTesting
  Future<void> get settingsLoaded => _settingsLoaded.future;
  Completer<void> _settingsLoaded = Completer<void>();

  /// The Settings area's banner over the container (D3 §1.3/§1.4), shared by
  /// the session state; null for a module that keeps no container.
  late final WebworkSettingsStorageStatus? _settingsStorage =
      _openSettings == null
      ? null
      : WebworkSettingsStorageStatus(
          state: WebworkSettingsStorageState.keyPending,
          location: settingsLocation,
          onStartFresh: _startFreshSettings,
          onRetry: _retrySettings,
        );

  /// The Forge host's shell actions, built on [activate] from the shell's
  /// dialogs and file system and handed to the session state.
  WebworkForgeShellActions? _shellActions;

  /// The registry collaboration containers open through (D11 §2.3): P8
  /// gives them a default key of their own, and [keys] copies the document
  /// default across when none is configured.
  final TomKdbxKeyProvider _collaborationKeys = TomKdbxKeyProvider();

  /// The P8 keys, shared by every document this module opens and held by
  /// Webwork's own key store: a key entered in the prompt goes here and
  /// nowhere else — never into Forge's config, storage or secrets (§5).
  late final WebworkKeyController keys = WebworkKeyController(
    provider: _keyProvider,
    collaborationProvider: _collaborationKeys,
    store: _keyStore,
  );

  /// The §6 binding, created on [activate] from the shell's diagnostics.
  TomDiagnostics _diagnostics = const TomNullDiagnostics();
  ForgeDiagnosticCollection? _collection;
  ForgeShellApi? _shell;
  final Map<String, ForgeWebworkEditor> _open = {};

  /// The sections open as Forge tabs of their own (D37 §2.3), by locator and
  /// section id.
  final Map<(String, String), ForgeWebworkSectionEditor> _sections = {};

  /// Each open document's model, by locator — what tells a Save as (the same
  /// model under a new locator) from a close and an open.
  final Map<String, WebworkDocument> _models = {};
  final List<StreamSubscription<Object?>> _subscriptions = [];

  /// The session state: every document this module has open, the session's
  /// search, explorer, categories, sync, annotations, keys, settings and AI.
  /// Built on [activate] and disposed on [deactivate]; null in between.
  WebworkAppState? get app => _appState.value;
  WebworkAppState? get _app => _appState.value;
  final ValueNotifier<WebworkAppState?> _appState = ValueNotifier(null);

  /// The Webwork full-screen application (D37 §2) — Webwork's shell over [app]
  /// as one view filling Forge's content area — added to Forge's registry on
  /// [activate] as a static application, once per shell; its view shows that
  /// Webwork is not active after [deactivate]. Null before the first
  /// activation.
  @visibleForTesting
  ForgeApplication? get webworkApplication => _webworkApplication;
  ForgeApplication? _webworkApplication;

  /// The Webwork editor Forge has active, or null. The views, the status item
  /// and the config panel all follow it.
  final ValueNotifier<ForgeWebworkEditor?> activeEditor = ValueNotifier(null);

  final ValueNotifier<String> _status = ValueNotifier('');

  /// The status line's background indicators as status-bar items.
  final WebworkForgeStatus _statusItems = WebworkForgeStatus();

  void _refreshStatusItems() => _statusItems.update(_app);

  /// The documents open through this module, by locator.
  Map<String, ForgeWebworkEditor> get openEditors => Map.unmodifiable(_open);

  /// The sections open as Forge tabs of their own, by locator and section id.
  @visibleForTesting
  Map<(String, String), ForgeWebworkSectionEditor> get openSectionEditors =>
      Map.unmodifiable(_sections);

  @override
  String get displayName => 'Webwork';

  @override
  List<ForgeEditor> get editors => const [];

  // ── Lifecycle (§4.3) ──

  @override
  void activate(ForgeShellApi shell) {
    _shell = shell;
    final collection = shell.diagnostics.createCollection('webwork');
    _collection = collection;
    _diagnostics = WebworkForgeDiagnostics(collection);
    _shellActions = WebworkForgeShellActions(
      dialogs: shell.dialogs,
      files: shell.fileSystem,
      openDocumentCommand: _openInSession,
      newDocumentCommand: _newInSession,
      saveAsCommand: _saveAsInSession,
      locations: this,
      printHtml: _printHtml,
      placeOnClipboard: _placeOnClipboard,
    );
    final session = _openSession();
    _session = session;
    final data = dataDirectory;
    final ai = WebworkDesktopAi(
      transportsFor: _aiTransports?.call(_diagnostics) ?? (_) => const [],
      diagnostics: _diagnostics,
    );
    _desktopAi = ai;
    // D13 §12.6: the session trails go to a directory on this device — the
    // device setting, else `<data>/trails`; with no directory, nowhere.
    WebworkAiTrailDirectory trailDirectory(String? setting) =>
        webworkResolveAiTrailDirectory(
          setting: setting,
          workingDirectory: null,
          dataDirectory: data ?? '',
        );
    final trails = data == null || !ai.configured ? null : trailDirectory(null);
    final trailWriter = trails == null
        ? null
        : LlmTrailFileWriter(
            trails: ai.sessions.trails,
            medium: WebworkBundleTrailMedium(
              TomDirectoryBundleMedium(Directory(trails.path)),
            ),
            directory: trails.path,
            reason: trails.rule.reason,
            log: webworkTrailLog(_diagnostics),
          );
    _trailWriter = trailWriter;
    final scriptHost =
        _scriptHostFor?.call(_diagnostics) ??
        WebworkD4rtScriptHost(diagnostics: _diagnostics);
    _scriptHost = scriptHost;
    final app = _createApp(
      WebworkForgeHosting(
        keys: keys,
        keyProvider: _keyProvider,
        diagnostics: _diagnostics,
        backends: session.tiers.backends,
        documents: session.documents,
        sync: session.sync,
        annotations: session.annotations,
        tokens: _tokens,
        cache: session.tiers.cache.controller,
        settings: () => _settings,
        settingsStorage: _settingsStorage,
        ai: ai,
        scriptHost: scriptHost,
        scriptEditor: scriptEditor,
        auditLog: auditLog,
        formulaBackend: formulaBackend,
        deviceLocation: settingsLocation == null
            ? null
            : '$settingsLocation/${WebworkDeviceKeys.fileName}',
      ),
    );
    _appState.value = app;
    _bindHosted(app);
    // D36: the Workspace area over local folders, its roots in device
    // settings once the container is read.
    final browser = WebworkWorkspaceBrowser();
    _workspaceBrowser = browser;
    registerWebworkWorkspace(
      app,
      browser: browser,
      pickFolder: () =>
          FilePicker.getDirectoryPath(dialogTitle: 'Choose a folder'),
    );
    _deviceBinding = WebworkDesktopDeviceBinding(
      app: app,
      trailWriter: trailWriter,
      resolveTrailDirectory: trailDirectory,
      workspace: WebworkDeviceWorkspace(
        questFolders: browser.questFolders,
        bind: browser.bindDeviceSettings,
      ),
    );
    unawaited(ai.initialize());
    app.workspace.addListener(_onWorkspaceChanged);
    app.addListener(_refreshStatusItems);
    _refreshStatusItems();
    shell.applications.listenable.addListener(_onApplicationsChanged);
    // Added once per shell: a re-activation on the same shell finds it there,
    // its view following this module's state.
    var application = shell.applications.byId(webworkApplicationId);
    if (application == null) {
      application = ForgeApplication(
        id: webworkApplicationId,
        title: 'Webwork',
        icon: Icons.account_tree_outlined,
        layout: FullScreenLayout(view: WebworkApplicationView(_appState)),
        lifecycle: WebworkApplicationLifecycle(_appState),
      );
      shell.applications.add(application);
    }
    _webworkApplication = application;
    if (_settingsLoaded.isCompleted) _settingsLoaded = Completer<void>();
    if (_openSettings == null) {
      // No container, so no device settings: the cache runs on the platform
      // defaults, told so at once because every read waits on it.
      unawaited(session.tiers.cache.adopt(null));
      unawaited(_deviceBinding!.bind(null));
      _settingsLoaded.complete();
    } else {
      unawaited(_loadSettings(shell, session));
    }
    _subscriptions
      ..add(shell.systemState.onEditorsChanged.listen(_onEditorsChanged))
      ..add(shell.systemState.onFocusChanged.listen((_) => _refreshActive()))
      ..add(
        shell.systemState.onDirtyStateChanged.listen((_) => _refreshActive()),
      );
    _refreshActive();
  }

  /// Releases every document this module opened and its state. Nothing is
  /// saved here: a save is the user's act (§2.3), and Forge's own close
  /// prompt is what asks about unsaved tabs.
  @override
  void deactivate() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    for (final editor in _open.values) {
      editor.dispose();
    }
    _open.clear();
    for (final editor in _sections.values) {
      editor.dispose();
    }
    _sections.clear();
    _models.clear();
    activeEditor.value = null;
    _status.value = '';
    // The application stays in the registry: deactivation is the shell going
    // away, and the last application of a registry cannot be closed. Its view
    // follows the state to null and says Webwork is not active.
    final app = _app;
    _appState.value = null;
    if (app != null) {
      app.workspace.removeListener(_onWorkspaceChanged);
      app.removeListener(_refreshStatusItems);
      _statusItems.update(null);
      _shell?.applications.listenable.removeListener(_onApplicationsChanged);
      _shownApplication = null;
    }
    // The script host before the state: it owns a resident isolate nothing
    // else will free. The trail writer flushes before the sessions go.
    final scriptHost = _scriptHost;
    if (scriptHost is WebworkD4rtScriptHost) unawaited(scriptHost.dispose());
    _scriptHost = null;
    final ai = _desktopAi;
    final trailWriter = _trailWriter;
    if (ai != null) unawaited(ai.dispose(before: trailWriter?.dispose));
    _desktopAi = null;
    _trailWriter = null;
    _workspaceBrowser?.dispose();
    _workspaceBrowser = null;
    _deviceBinding = null;
    app?.dispose();
    // After the states, which listen to these; before the diagnostics, which
    // the loop's last events go to.
    _session?.close();
    _session = null;
    _collection?.dispose();
    _collection = null;
    _diagnostics = const TomNullDiagnostics();
    _shellActions = null;
    _shell = null;
  }

  // ── Settings (§5) ──

  /// Opens the container, moves [keys] onto its `keys` group, and hands each
  /// group to every open document — the standalone root's hydration, with
  /// the documents Forge already has open in place of its one state.
  ///
  /// **The container comes first**, for the reason it does there: its own key
  /// is not a P8 key, so the `keys` group cannot be read until the container
  /// has been. Never throws; a container that cannot be opened leaves every
  /// group at its defaults, which is logged and shown on the banner.
  Future<void> _loadSettings(
    ForgeShellApi shell,
    _WebworkForgeSession session,
  ) async {
    final open = _openSettings!;
    final loaded = _settingsLoaded;
    try {
      final WebworkAppSettings settings;
      TomDeviceSettings? device;
      try {
        try {
          settings = await open(_keyProvider, _diagnostics);
          device = settings.device;
          await settings.hydrate();
        } finally {
          // The cache waits on this, and a read waits on the cache — so it
          // is told on every exit, including the one where the settings did
          // not load, where it runs on the platform defaults.
          await session.tiers.cache.adopt(device);
        }
      } catch (error) {
        // A keychain that refuses is no longer this case: the bootstrap
        // absorbs it as `keyUnavailable` (woneqrb9) and the banner offers a
        // retry. What still reaches here is the device file — a directory
        // that cannot be read or written — and it is reported rather than
        // absorbed, under the catalogued name for a container that would not
        // open (D3 §7); the bootstrap itself failed, so there may be no file.
        _diagnostics.log(
          TomDiagnosticEvent(
            operation: 'settings.container.unreadable',
            level: TomDiagnosticLevel.warn,
            fields: {
              'locator': ?settingsLocation,
              'reason': '${error.runtimeType}',
            },
          ),
        );
        _settingsStorage?.state = WebworkSettingsStorageState.unreadable;
        await _deviceBinding?.bind(null);
        return;
      }
      if (!identical(_shell, shell)) return;
      _settingsStorage?.state = settings.storageState;
      // Adopted, not assigned: a key the prompt was told to remember while
      // the container was still opening is carried into the `keys` group
      // here, and so survives the next launch.
      final keyStore = settings.keyStore;
      if (keyStore != null) await keys.adoptStore(keyStore);
      _settings = settings;
      _session?.adopt(settings);
      final app = _app;
      if (app != null) webworkForgeAdoptSettings(app, settings);
      // What this device keeps — the theme, the trail panel and files, the AI
      // sessions, the Workspace roots, the pane layout — by the binding the
      // standalone root uses.
      await _deviceBinding?.bind(settings.device);
      // The sentences the settings layer queued for the user; their events
      // are already in the §6 log, and so in the Problems panel.
      for (final notice in settings.takeNotices()) {
        unawaited(shell.notifications.showWarning(notice.message));
      }
    } finally {
      if (!loaded.isCompleted) loaded.complete();
    }
  }

  /// The banner's "Try again" over a secret store that could not be asked
  /// (woneqrb9): the §1.4 bootstrap again and, if the store now answers, the
  /// container read and the session state told, as [_loadSettings] tells
  /// them. The `keys` group is adopted too, so a key remembered while the
  /// store was down is carried into it. Hosted, the sentence goes to Forge's
  /// notifications as the load-time notices do.
  Future<WebworkSettingsStorageState> _retrySettings() async {
    final settings = _settings;
    if (settings == null) {
      throw StateError('The settings container has not been opened yet.');
    }
    await settings.retryBootstrap();
    final keyStore = settings.keyStore;
    if (keyStore != null) await keys.adoptStore(keyStore);
    _session?.adopt(settings);
    final app = _app;
    if (app != null) webworkForgeAdoptSettings(app, settings);
    final shell = _shell;
    for (final notice in settings.takeNotices()) {
      if (shell != null) {
        unawaited(shell.notifications.showWarning(notice.message));
      }
    }
    return settings.storageState;
  }

  /// The banner's confirmed start-fresh: a new container in place of a locked
  /// one, and the `keys` group re-read from it so a key remembered from now on
  /// is kept.
  Future<String?> _startFreshSettings({required bool keepBackup}) async {
    final settings = _settings;
    if (settings == null) {
      throw StateError('The settings container has not been opened yet.');
    }
    final backup = await settings.startFresh(keepBackup: keepBackup);
    final keyStore = settings.keyStore;
    if (keyStore != null) await keys.adoptStore(keyStore);
    return backup;
  }

  /// Builds the session's shared objects over the §6 diagnostics [activate]
  /// has just bound: the document store, the D28 loop and the D11 controller.
  ///
  /// The standalone root's `initState`, for the objects that are one per
  /// process there and one per Forge session here. The settings callbacks are
  /// bound over the container as every other group's are: through the getter,
  /// because the container opens after this runs.
  _WebworkForgeSession _openSession() {
    final diagnostics = _diagnostics;
    // D3 §5: every desktop tier, from the builder the standalone root calls
    // — the GitHub tier over the D3 §3 cache under the module's directory and
    // the container's `tokens` group. One set for the documents and the
    // collaboration sidecar alike (woneprpc76).
    final tiers = _storageTiers(
      WebworkForgeStorage(
        tokens: _tokens,
        dataDirectory: dataDirectory,
        diagnostics: diagnostics,
        identity: () => _settings?.identity,
      ),
    );
    final documents = WebworkDocumentStore(
      backends: tiers.backends,
      codecs: [
        const WebworkBundleDocumentCodec(),
        WebworkKdbxDocumentCodec(keys: _keyProvider),
      ],
      diagnostics: diagnostics,
    );
    final scheduler = TomSyncScheduler(diagnostics: diagnostics);
    // The D3 §4 offline journal — durable, on the module's own directory,
    // and never inside a document bundle.
    final journal = TomMediumCommitJournal(medium: _deviceMedium);
    final sync = WebworkSyncController(
      scheduler: scheduler,
      journal: journal,
      documentStore: documents,
      persistSettings: (value) async =>
          await _settings?.persistSync(value) ?? false,
    );
    final annotations = WebworkAnnotationController(
      settings: WebworkCollaborationSettings(),
      diagnostics: diagnostics,
      createStore: _annotationStores(
        WebworkForgeCollaboration(
          keys: _collaborationKeys,
          tokens: _tokens,
          journalMedium: _deviceMedium,
          storageBackends: tiers.backends,
          diagnostics: diagnostics,
        ),
      ),
      convertContainer: webworkCollaborationConverter(keys: _collaborationKeys),
      // D28 §9: the folder's container joins the same loop the documents are
      // on, addressed through the same store a save goes through.
      sync: sync,
      syncUnits: webworkCollaborationSyncUnits(
        documents: documents,
        keys: _collaborationKeys,
      ),
      persistSettings: (value) async =>
          await _settings?.persistCollaboration(value) ?? false,
      persistIdentity: (value) async =>
          await _settings?.persistIdentity(value) ?? false,
    );
    scheduler.start();
    final settings = _settings;
    final session = _WebworkForgeSession(
      tiers: tiers,
      documents: documents,
      journal: journal,
      scheduler: scheduler,
      sync: sync,
      annotations: annotations,
    );
    if (settings != null) session.adopt(settings);
    return session;
  }

  /// Binds what a hosted state takes after construction: the shell actions,
  /// the preferences write and — once the container is open — every group.
  void _bindHosted(WebworkAppState app) {
    app.actions ??= _shellActions;
    // D12 §3.3: the hosted document's context menus are Forge's. The
    // Explorer row and the bodies hand their menus here instead of drawing
    // them, and the shell draws this module's contributions at the focus.
    app.contextMenuHost ??= _showContextMenu;
    final settings = _settings;
    if (settings != null) webworkForgeAdoptSettings(app, settings);
  }

  /// Registers the folder [locator] sits in as a D3 §1.2 location, as the
  /// standalone root does on open: the group is the list of places Webwork
  /// offers, and a place a document was just opened from is one — the
  /// repository folder for a `github:` or `git:` document, the directory for
  /// a local one.
  Future<void> _rememberLocation(String locator) async {
    final settings = _settings;
    if (settings == null) return;
    final location = _steps.folderOf(locator);
    if (location != null) await settings.register(location);
  }

  void _onEditorsChanged(EditorListChangeEvent event) {
    for (final closed in event.closed) {
      // A section's tab closes the tab, not the document.
      if (closed is ForgeWebworkSectionEditor) {
        final key = (closed.documentLocator, closed.sectionId);
        if (identical(_sections[key], closed)) {
          _sections.remove(key);
          closed.dispose();
        }
        continue;
      }
      if (closed is ForgeWebworkEditor &&
          identical(_open[closed.documentLocator], closed)) {
        _open.remove(closed.documentLocator);
        _release(closed);
      }
    }
    _refreshActive();
  }

  /// Closes [editor]'s document in the session: its tabs, its history and
  /// its indexes go, and the views stop listing it. Nothing is saved — Forge's
  /// close prompt has asked about unsaved work.
  void _release(ForgeWebworkEditor editor) {
    editor.dispose();
    _app?.workspace.closeDocument(editor.documentLocator);
  }

  /// Whether a re-entrant workspace notification is being answered.
  bool _following = false;

  /// Keeps Forge's tabs equal to the session's open documents: **every open
  /// document has exactly one Forge tab**, however it was opened — through
  /// Forge's open command, through the Webwork full-screen application's
  /// Open or New, or a Save as that moved it. A document the session closed
  /// or moved loses its tab; one it gained gets a tab. And a section of
  /// another document coming to the session's front — the Explorer, a search
  /// hit, a board card — brings that document's tab forward.
  void _onWorkspaceChanged() {
    final shell = _shell;
    final app = _app;
    if (shell == null || app == null || _following) return;
    // Forge keeps open editors per panel application, so tabs are made and
    // closed only while one is shown; switching to one catches up
    // ([_onApplicationsChanged]). The full-screen application shows the
    // session through its own panes.
    if (_fullScreenActive) return;
    _following = true;
    try {
      final open = app.workspace.documents;
      final documents = open.keys.toList();
      // A Save as keeps the model under a new locator: the section tabs of
      // the old locator move to the new one, keeping their view mode.
      final moved = <String, String>{
        for (final entry in _models.entries)
          if (!open.containsKey(entry.key))
            for (final now in open.entries)
              if (identical(now.value, entry.value)) entry.key: now.key,
      };
      for (final gone in [
        for (final locator in _open.keys)
          if (!documents.contains(locator)) locator,
      ]) {
        final editor = _open.remove(gone)!;
        shell.layout.closeEditor(editor);
        editor.dispose();
      }
      for (final key in _sections.keys.toList()) {
        final (locator, sectionId) = key;
        final document = open[locator];
        if (document != null && document.sections.containsKey(sectionId)) {
          continue;
        }
        final editor = _sections.remove(key)!;
        shell.layout.closeEditor(editor);
        editor.dispose();
        final to = moved[locator];
        if (to != null && open[to]!.sections.containsKey(sectionId)) {
          _hostSection(to, sectionId, shell, viewMode: editor.viewMode);
        }
      }
      _models
        ..clear()
        ..addAll(open);
      final front = app.workspace.activeTab?.documentLocator;
      // The front document's tab last, so it is the one left active.
      for (final locator in [
        for (final locator in documents)
          if (locator != front) locator,
        ?front,
      ]) {
        if (!_open.containsKey(locator)) _hostEditor(locator, shell);
      }
      if (front != null && activeEditor.value?.documentLocator != front) {
        final editor = _open[front];
        if (editor != null) shell.layout.openEditor(editor, editor.uri);
      }
    } finally {
      _following = false;
    }
    _refreshActive();
  }

  /// The shown application changed: a panel application catches its tabs up
  /// with the session.
  void _onApplicationsChanged() {
    final active = _shell?.applications.active;
    if (active == null || active.id == _shownApplication) return;
    _shownApplication = active.id;
    if (!active.isFullScreen) _onWorkspaceChanged();
  }

  String? _shownApplication;

  /// Whether the Webwork full-screen application is the one shown.
  bool get _fullScreenActive =>
      _shell?.applications.active?.id == webworkApplicationId;

  void _refreshActive() {
    final editor = _shell?.systemState.activeEditor;
    final webwork = editor is ForgeWebworkEditor ? editor : null;
    activeEditor.value = webwork;
    // The Forge tab in front decides the session's front: its document's
    // latest section, so the views, the actions and the status line read the
    // document the user is looking at.
    final app = _app;
    // Not while the Webwork full-screen application is shown: there the
    // shell's own panes and tabs decide the front, and Forge's hidden tabs
    // only follow it.
    if (webwork != null && app != null && !_fullScreenActive) {
      final front = app.workspace.activeTab;
      if (front?.documentLocator != webwork.documentLocator) {
        final latest = app.workspace.latestTabFor(webwork.documentLocator);
        if (latest != null) app.workspace.activateTab(latest);
      }
    }
    _status.value = webwork == null
        ? ''
        : '${webwork.title.value}'
              '${webwork.isDirty.value ? ' — unsaved changes' : ''}';
  }

  // ── Opening ──

  /// Claims a Webwork container and opens it — by **what the file is**, not
  /// only by what it is called (D12 §2.1).
  ///
  /// The extension selects a form and the bytes must confirm it
  /// ([WebworkDocumentFormat.probe]), the same answer the editor's
  /// `canHandleContent` gives: a `.webwork` name over a directory, a
  /// `.webwork.zip` that is a ZIP holding the bundle manifest, a
  /// `.webwork.kdbx` that starts with the KDBX signature. A mis-named archive,
  /// a ZIP or text file named `.webwork.kdbx`, a plain `*.kdbx` and a path
  /// that does not exist are declined here, so Forge's own open path keeps
  /// them, rather than claimed and then failed.
  ///
  /// The one thing bytes cannot decide is whether a KDBX file is Webwork's:
  /// the markers are encrypted. A KeePass database named `*.webwork.kdbx` is
  /// therefore claimed, and declined once its key has opened it
  /// ([openDocument]).
  @override
  bool openUri(Uri uri, {int? middlePanelIndex}) {
    // `<locator>#<sectionId>` is one section of the document as a tab of its
    // own — how a section tab comes back when Forge restores its tabs.
    final sectionId = uri.hasFragment && uri.fragment.isNotEmpty
        ? uri.fragment
        : null;
    final locator = webworkForgeClaim(uri.removeFragment());
    if (locator == null) return false;
    unawaited(
      sectionId == null
          ? openDocument(locator)
          : openSection(locator, sectionId),
    );
    return true;
  }

  /// Opens [sectionId] of the document at [locator] as a Forge tab of its
  /// own, opening the document first when the session does not hold it, or
  /// activates the tab when it is already open. Null when the document could
  /// not be opened or has no such section.
  Future<ForgeWebworkSectionEditor?> openSection(
    String locator,
    String sectionId,
  ) async {
    final shell = _shell;
    final app = _app;
    if (shell == null || app == null) return null;
    if (app.workspace.documentAt(locator) == null &&
        await openDocument(locator) == null) {
      return null;
    }
    final document = app.workspace.documentAt(locator);
    if (document == null || !document.sections.containsKey(sectionId)) {
      return null;
    }
    final existing = _sections[(locator, sectionId)];
    if (existing != null) {
      shell.layout.openEditor(existing, existing.uri);
      return existing;
    }
    return _hostSection(locator, sectionId, shell);
  }

  ForgeWebworkSectionEditor _hostSection(
    String locator,
    String sectionId,
    ForgeShellApi shell, {
    WebworkViewMode? viewMode,
  }) {
    final editor = ForgeWebworkSectionEditor(
      app: _app!,
      documentLocator: locator,
      sectionId: sectionId,
    );
    if (viewMode != null) editor.viewMode = viewMode;
    _sections[(locator, sectionId)] = editor;
    shell.layout.openEditor(editor, editor.uri);
    return editor;
  }

  /// Opens the document at [locator] into the session state and hands its
  /// editor to Forge, or activates it when it is already open. Null when it could not
  /// be opened; the shell's notifications say why.
  Future<ForgeWebworkEditor?> openDocument(String locator) async {
    final shell = _shell;
    if (shell == null) return null;
    final existing = _open[locator];
    if (existing != null) {
      shell.layout.openEditor(existing, existing.uri);
      return existing;
    }
    final app = _app;
    if (app == null) return null;
    final WebworkOpenDocument open;
    try {
      final opened = await _openPrompting(app, locator);
      if (opened == null) return null;
      open = opened;
      // Re-checked: a second open of the same locator may have finished
      // while this one was prompting.
      final raced = _open[locator];
      if (raced != null) {
        shell.layout.openEditor(raced, raced.uri);
        return raced;
      }
      // The workspace listener gives it its tab.
      app.workspace.openDocument(open);
    } on WebworkForeignContainerException {
      // D12 §2.1's decline, met only now because the markers are encrypted:
      // the file is not Webwork's, so no tab and no failure — the user is
      // told which file it was and where it belongs. Forge cannot be handed
      // it back: its next step reads a file as text, which no editor it has
      // could show a KeePass database as.
      unawaited(
        shell.notifications.showWarning(webworkForgeDeclinedMessage(locator)),
      );
      return null;
    } catch (error) {
      // One notice, two destinations, as in the standalone shell: the event to
      // the §6 log (and so to Forge's Problems panel), the sentence to the
      // user.
      final notice = webworkStorageFailureNotice(
        step: WebworkStorageStep.open,
        locator: locator,
        error: error,
      );
      _diagnostics.log(notice.event);
      await shell.notifications.showError(notice.message);
      return null;
    }
    unawaited(_rememberLocation(locator));
    // An open through Forge — its open command, a file Forge handed over —
    // is a Forge tab, whichever application is shown.
    return _open[open.locator] ?? _hostEditor(open.locator, shell);
  }

  /// Hosts [open] — a document already read — in the session and hands its
  /// editor to Forge: what [openDocument] does once the storage step is done,
  /// for a test that built the document itself. An open locator's editor is
  /// activated instead.
  @visibleForTesting
  ForgeWebworkEditor? hostOpened(WebworkOpenDocument open) {
    final shell = _shell;
    final app = _app;
    if (shell == null || app == null) return null;
    final existing = _open[open.locator];
    if (existing != null) {
      shell.layout.openEditor(existing, existing.uri);
      return existing;
    }
    app.workspace.openDocument(open);
    return _open[open.locator] ?? _hostEditor(open.locator, shell);
  }

  ForgeWebworkEditor _hostEditor(String locator, ForgeShellApi shell) {
    final editor = ForgeWebworkEditor(app: _app!, documentLocator: locator);
    _open[locator] = editor;
    shell.layout.openEditor(editor, editor.uri);
    return editor;
  }

  /// Opens [locator], asking for its P8 key whenever the store reports that no
  /// key it holds opens it (§5), and for an access token whenever the
  /// backend has none for the host or the host refused the one it had (D3
  /// §1.2 `tokens`) — the shell's own key and token flows, run here because
  /// a module open has no `WebworkAppState` on screen to run them from.
  ///
  /// The prompts are Webwork's own masked dialogs shown on the shell's
  /// navigator — the host's dialog surface — rather than Forge's generic input
  /// box, which would show a passphrase in clear. A key goes straight to
  /// [keys]; a token to the module's token source, which keeps it for the
  /// session and writes it to the container's `tokens` group when the
  /// container is open — the standalone root's decision. Null when the user
  /// cancels, or when there is no navigator to ask on; the latter rethrows so
  /// the caller reports it.
  Future<WebworkOpenDocument?> _openPrompting(
    WebworkAppState app,
    String locator,
  ) async {
    var prompted = false;
    while (true) {
      try {
        return await app.lifecycle.open(locator);
      } on WebworkForeignContainerException {
        // A key entered for a file that turned out not to be a Webwork
        // document is not kept: it would open nothing of Webwork's.
        if (prompted) await keys.forgetOverride(locator);
        rethrow;
      } on TomKeyRequiredException catch (e) {
        final context = navigatorKey?.currentContext;
        if (context == null || !context.mounted) rethrow;
        final request = await showTomKeyDialog(
          context,
          locator: locator,
          reason: e.reason,
        );
        if (request == null) return null;
        prompted = true;
        await keys.registerOverride(
          locator,
          request.material,
          remember: request.remember,
        );
      } on TomTokenRequiredException catch (e) {
        final context = navigatorKey?.currentContext;
        if (context == null || !context.mounted) rethrow;
        if (!await _promptToken(context, host: e.host, rejected: false)) {
          return null;
        }
      } on TomTokenRejectedException catch (e) {
        final context = navigatorKey?.currentContext;
        if (context == null || !context.mounted) rethrow;
        if (!await _promptToken(context, host: e.host, rejected: true)) {
          return null;
        }
      }
    }
  }

  /// The shell's navigator, when there is one on screen to prompt on.
  BuildContext? _promptContext() {
    final context = navigatorKey?.currentContext;
    return context == null || !context.mounted ? null : context;
  }

  /// The shell's token prompt for [host]; false when the user declined.
  Future<bool> _promptToken(
    BuildContext context, {
    required String host,
    required bool rejected,
  }) async {
    final token = await showTomTokenDialog(
      context,
      host: host,
      rejected: rejected,
    );
    if (token == null) return false;
    await _tokens.storeToken(token);
    return true;
  }

  /// Opens what a picker returned: a `github:` or `git:` locator as the
  /// dialog validated it, or a local path when [webworkForgeClaim] claims it — the
  /// file pickers cannot filter by double extension, so a picked file is
  /// judged as a file handed over by Forge is, and one that is not a Webwork
  /// container is declined with a sentence rather than failed.
  Future<ForgeWebworkEditor?> _openPicked(String path) async {
    if (WebworkStorageTier.of(path) != WebworkStorageTier.localFolder) {
      return openDocument(path);
    }
    final shell = _shell;
    final locator = webworkForgeClaim(Uri.file(path));
    if (locator == null) {
      if (shell != null) {
        unawaited(
          shell.notifications.showWarning(
            '"${path.substring(path.lastIndexOf('/') + 1)}" is not a Webwork '
            'document.',
          ),
        );
      }
      return null;
    }
    return openDocument(locator);
  }

  // ── Actions (§4.1) ──

  bool _hasActiveEditor() => activeEditor.value?.hostContext != null;

  /// Runs [flow] from the active Webwork editor's rendering.
  Future<Object?> _inActive(Future<Object?> Function(BuildContext) flow) async {
    final context = activeEditor.value?.hostContext;
    if (context == null) return null;
    return flow(context);
  }

  /// The D12 §3.3 focus of the active Webwork editor's state, or none: the
  /// Explorer row last pointed at, else — in a section's own tab — that
  /// section, else the session's front tab.
  WebworkActionFocus _focus() {
    final editor = activeEditor.value;
    final app = editor?.app;
    if (app == null) return WebworkActionFocus.none;
    if (editor is ForgeWebworkSectionEditor && app.treeFocus == null) {
      return WebworkActionFocus.at(app, editor.target);
    }
    return WebworkActionFocus.of(app);
  }

  /// One `ForgeAction` for a shared [WebworkAction] — generated, never written
  /// by hand, so Forge offers exactly the standalone app's commands with the
  /// standalone app's enablement.
  ///
  /// Enabled while the active editor is on screen (its flows raise dialogs
  /// from its rendering) and the table offers the action at its focus.
  ForgeAction _generated(WebworkAction action) => ForgeAction(
    id: action.id,
    label: action.label,
    icon: action.icon,
    menu: switch (action.group) {
      WebworkActionGroup.create => ForgeMenuLocation.file,
      WebworkActionGroup.fold => ForgeMenuLocation.view,
      _ => ForgeMenuLocation.edit,
    },
    group: 'webwork',
    execute: (parameters) async {
      // From a context menu: at the target the menu was opened on, which
      // need not be the active editor's focus — a row of another
      // document's tree, a cell the pointer is on.
      final target = WebworkForgeContextTarget.fromParameters(parameters);
      if (target != null) {
        final context = target.flowContext;
        final app = target.editor.app;
        if (context == null || !action.offeredAt(app, target.focus)) {
          return null;
        }
        await action.invoke(context, app, target.focus);
        return null;
      }
      return _inActive((context) async {
        final app = activeEditor.value?.app;
        if (app == null) return null;
        final focus = _focus();
        if (!action.offeredAt(app, focus)) return null;
        await action.invoke(context, app, focus);
        return null;
      });
    },
    isEnabled: () {
      final app = activeEditor.value?.app;
      return _hasActiveEditor() &&
          app != null &&
          action.offeredAt(app, _focus());
    },
    isVisible: () => true,
    defaultShortcut: switch (action.shortcut) {
      final s? => ForgeShortcutKey(
        key: s.key,
        primaryModifier: true,
        alt: s.alt,
        shift: s.shift,
      ),
      null => null,
    },
    showInContextMenu: true,
  );

  /// The shared vocabulary, generated from the table in its order.
  @visibleForTesting
  late final List<ForgeAction> sharedActions = [
    for (final action in webworkActions) _generated(action),
  ];

  /// The generated action [id].
  @visibleForTesting
  ForgeAction sharedAction(String id) =>
      sharedActions.firstWhere((a) => a.id == id);

  /// A host-scoped action, drawn with the table's label and icon.
  ForgeAction _host(
    String id, {
    required ForgeMenuLocation menu,
    required Future<Object?> Function(Map<String, Object> parameters) execute,
    required bool Function() isEnabled,
    ForgeShortcutKey? defaultShortcut,
    bool showInContextMenu = false,
  }) {
    final entry = webworkHostAction(id);
    assert(
      entry.hosts.contains(WebworkActionHost.forge),
      '$id is not one of the Forge host\'s actions',
    );
    return ForgeAction(
      id: id,
      label: entry.label,
      icon: entry.icon,
      menu: menu,
      group: 'webwork',
      execute: execute,
      isEnabled: isEnabled,
      isVisible: () => true,
      defaultShortcut: defaultShortcut,
      showInContextMenu: showInContextMenu,
    );
  }

  /// The open command: the standalone root's location picker — the
  /// registered places of every tier as one list, then one "somewhere else"
  /// row per tier — on the shell's navigator, then the
  /// tier's own way of naming the document. With no navigator to show the
  /// picker on, the platform's file dialog alone, as a host with one tier
  /// would offer.
  @visibleForTesting
  late final ForgeAction openDocumentAction = _host(
    'webwork.openDocument',
    menu: ForgeMenuLocation.file,
    execute: (_) async {
      final context = _promptContext();
      final locator = context == null
          ? await _pickLocalDocument()
          : await _pickOpenLocation(context);
      return locator == null ? null : _openPicked(locator);
    },
    isEnabled: () => _shell != null,
    defaultShortcut: const ForgeShortcutKey(
      key: LogicalKeyboardKey.keyO,
      primaryModifier: true,
      alt: true,
    ),
  );

  // ── Locations (D3 §1.2, D4 §6.1) ──

  /// Every tier, as the standalone desktop root offers them, with the
  /// platform's dialogs behind the two on this computer.
  late final WebworkLocationSteps _steps = WebworkLocationSteps(
    tiers: WebworkStorageTier.values,
    local: WebworkLocalPickers(
      directory: ({String? initialDirectory}) => FilePicker.getDirectoryPath(
        dialogTitle: 'Choose a folder',
        initialDirectory: initialDirectory,
      ),
      containerFile: ({String? initialDirectory}) async =>
          (await FilePicker.pickFile(
            dialogTitle:
                'Open a Webwork document (.webwork.zip / .webwork.kdbx)',
            initialDirectory: initialDirectory,
          ))?.path,
      saveFile:
          ({required String suggestedName, String? initialDirectory}) async =>
              (await getSaveLocation(
                suggestedName: suggestedName,
                initialDirectory: initialDirectory,
              ))?.path,
      folderLocation: (folder) {
        final name = folder.substring(folder.lastIndexOf('/') + 1);
        return TomStorageLocation(
          displayName: name.isEmpty ? folder : name,
          locator: folder,
        );
      },
      parentFolder: (path) {
        final trimmed = path.endsWith('/')
            ? path.substring(0, path.length - 1)
            : path;
        final slash = trimmed.lastIndexOf('/');
        return slash <= 0 ? trimmed : trimmed.substring(0, slash);
      },
    ),
  );

  /// D4 §4.2 Open from a hosted shell — the Webwork full-screen application's
  /// icon bar, the Explorer's Open: the shell's own flow, keys and refusals
  /// included, into the session; the document's Forge tab follows.
  Future<void> _openInSession(BuildContext context) => runWebworkOpen(
    context,
    pickLocator: _pickOpenLocation,
    onOpened: _rememberLocation,
  );

  /// D4 §4.1 New: the shell's create flow, the document landing in the
  /// session.
  Future<void> _newInSession(BuildContext context) => runWebworkCreate(
    context,
    pickLocator: (context, request) =>
        _pickSaveLocation(context, request, dialogTitle: 'New document'),
    newId: const Uuid().v4,
    onCreated: _rememberLocation,
  );

  /// D4 §4.4 Save as: the shell's conversion; the session moves the open
  /// document to the copy, and its Forge tab moves with it.
  Future<void> _saveAsInSession(BuildContext context, {String? locator}) async {
    await runWebworkSaveAs(
      context,
      locator: locator,
      pickLocator: (context, request) =>
          _pickSaveLocation(context, request, dialogTitle: 'Save as'),
      onSaved: _rememberLocation,
    );
  }

  /// Where a new document or a copy goes: the location picker, then the
  /// tier's own way of naming it.
  Future<String?> _pickSaveLocation(
    BuildContext context,
    WebworkCreateRequest request, {
    required String dialogTitle,
  }) async {
    final pick = await _steps.pick(
      context,
      locations: registeredLocations,
      onForget: forgetLocation,
    );
    if (pick == null || !context.mounted) return null;
    return _steps.newWithin(
      context,
      pick,
      format: request.format,
      title: request.title,
      dialogTitle: dialogTitle,
    );
  }

  /// Where a document is: the location picker, then the tier's own way of
  /// naming the place.
  Future<String?> _pickOpenLocation(BuildContext context) async {
    final pick = await _steps.pick(
      context,
      locations: registeredLocations,
      onForget: forgetLocation,
    );
    if (pick == null || !context.mounted) return null;
    return _steps.openWithin(context, pick);
  }

  /// A local container through the platform's dialogs, with no navigator to
  /// show the picker on: a file first (zip / kdbx), then a directory (folder
  /// bundle).
  Future<String?> _pickLocalDocument() async {
    final local = _steps.local!;
    return await local.containerFile() ?? await local.directory();
  }

  /// D4 §6.1 — the Explorer's LOCATIONS rows: the container's `locations`
  /// group, empty until it has been read.
  @override
  List<TomStorageLocation> get registeredLocations =>
      _settings?.locations ?? const [];

  /// D4 §6.1 — a LOCATIONS row: the tier's own step, started at the place.
  @override
  Future<void> openFrom(BuildContext context, String locator) async {
    final picked = await _steps.openWithin(
      context,
      WebworkPickedLocation(locator),
    );
    if (picked != null) await _openPicked(picked);
  }

  /// D4 §5 — the Settings area's Add: which tier, then the tier's way of
  /// naming a place.
  @override
  Future<TomStorageLocation?> pickLocation(BuildContext context) =>
      _steps.place(context, onForget: forgetLocation);

  /// D4 §5 — a location the Settings area added or renamed; "not saved"
  /// before the container has been read.
  @override
  Future<bool> registerLocation(TomStorageLocation location) async =>
      await _settings?.register(location) ?? false;

  /// D3 §6 "Forget this repo/location": asks, then scrubs every trace this
  /// module keeps for [locator] — the `locations` entry, the keys, the
  /// cache, the journal and what the backends hold for it. Nothing to forget
  /// before the container has been read or while no session is open.
  @override
  Future<bool> forgetLocation(BuildContext context, String locator) async {
    final settings = _settings;
    final session = _session;
    if (settings == null || session == null) return false;
    String? displayName;
    for (final location in settings.locations) {
      if (location.locator == locator) displayName = location.displayName;
    }
    return runWebworkForgetLocation(
      context,
      forgetting: TomLocationForgetting(
        locations: settings,
        keyStore: keys.store,
        keyRegistries: [_keyProvider, _collaborationKeys],
        cache: session.tiers.cache.cache,
        journal: session.journal,
        backends: session.tiers.backends,
      ),
      location: locator,
      displayName: displayName,
    );
  }

  late final ForgeAction _openBundleAction = _host(
    'webwork.openBundle',
    menu: ForgeMenuLocation.file,
    execute: (_) async {
      final path = await FilePicker.getDirectoryPath(
        dialogTitle: 'Open a Webwork folder bundle (.webwork)',
      );
      return path == null ? null : _openPicked(path);
    },
    isEnabled: () => _shell != null,
  );

  /// D37 §2.3: a section as a Forge tab of its own — the Explorer row's or
  /// the section's the menu was opened on, else the focused section.
  @visibleForTesting
  late final ForgeAction openSectionTabAction = _host(
    'webwork.openSectionTab',
    menu: ForgeMenuLocation.view,
    execute: (parameters) async {
      final target = WebworkForgeContextTarget.fromParameters(parameters);
      final focus = target?.focus ?? _focus();
      final locator = focus.locator ?? focus.treeLocator;
      final section = focus.section;
      if (locator == null || section == null) return null;
      return openSection(
        _app?.holderOf(locator, section.id) ?? locator,
        section.id,
      );
    },
    isEnabled: () => _focus().section != null,
    showInContextMenu: true,
  );

  late final ForgeAction _conflictsAction = _host(
    'webwork.showConflicts',
    menu: ForgeMenuLocation.view,
    execute: (_) => _inActive(
      (context) => showWebworkMergeView(
        context,
        locator: activeEditor.value?.documentLocator,
      ),
    ),
    isEnabled: _hasActiveEditor,
  );

  /// Runs one of the session state's [WebworkShellActions] from its
  /// editor's rendering — the same host commands the standalone icon bar
  /// runs, through the state's own actions so the Explorer's row menu and
  /// these menu entries cannot reach different hosts.
  Future<Object?> _hostCommand(
    Future<void> Function(WebworkShellActions actions, BuildContext context)
    command,
  ) => _inActive((context) async {
    final actions = activeEditor.value?.app.actions;
    if (actions != null) await command(actions, context);
    return null;
  });

  /// D5 §8 print/export of the active section, through the platform print
  /// path or to an HTML file the shell's save dialog picks.
  @visibleForTesting
  late final ForgeAction printAction = _host(
    'webwork.print',
    menu: ForgeMenuLocation.file,
    execute: (_) => _hostCommand((a, c) => a.printSection(c)),
    isEnabled: _hasActiveEditor,
    showInContextMenu: true,
  );

  /// D5 §7 copy with formatting of the active section — both flavors, in one
  /// act, through the desktop clipboard channel.
  @visibleForTesting
  late final ForgeAction copyFormattedAction = _host(
    'webwork.copyFormatted',
    menu: ForgeMenuLocation.edit,
    execute: (_) => _hostCommand((a, c) => a.copyWithFormatting(c)),
    isEnabled: _hasActiveEditor,
    showInContextMenu: true,
  );

  /// D9 §6.2 iCalendar export of the active calendar or task list, to a file
  /// the shell's save dialog picks.
  @visibleForTesting
  late final ForgeAction exportICalendarAction = _host(
    'webwork.exportICalendar',
    menu: ForgeMenuLocation.file,
    execute: (_) => _hostCommand((a, c) => a.exportICalendar(c)),
    isEnabled: _hasActiveEditor,
    showInContextMenu: true,
  );

  /// The host-scoped actions this module contributes, each named in
  /// [webworkHostActions] as a Forge one.
  @visibleForTesting
  late final List<ForgeAction> hostActions = [
    openDocumentAction,
    _openBundleAction,
    openSectionTabAction,
    _conflictsAction,
    printAction,
    copyFormattedAction,
    exportICalendarAction,
  ];

  /// D6 §4's formatting group as Forge actions — one per command of
  /// [webworkFormattingActions], sent to the rich-text body that has focus,
  /// in a document's tab or a section's own. Enabled while that body can take
  /// the command now. No default keys: the body handles its own (Cmd+B in
  /// the text editor), and Forge's are taken.
  @visibleForTesting
  late final List<ForgeAction> formattingActions = [
    for (final format in webworkFormattingActions)
      ForgeAction(
        id: format.id,
        label: format.label,
        icon: format.icon,
        menu: ForgeMenuLocation.edit,
        group: 'webwork.format',
        execute: (_) => _inActive((context) async {
          final sink = _app?.richText.sink;
          if (sink != null) await format.run(context, sink);
          return null;
        }),
        isEnabled: () {
          final sink = _app?.richText.sink;
          return _hasActiveEditor() && sink != null && format.offeredBy(sink);
        },
        isVisible: () => true,
      ),
  ];

  @override
  List<ForgeAction> get actions => [
    ...sharedActions,
    ...hostActions,
    ...formattingActions,
  ];

  @override
  List<ForgeShortcutBinding> get shortcuts => [
    for (final action in actions)
      if (action.defaultShortcut != null)
        ForgeShortcutBinding(action: action, key: action.defaultShortcut!),
  ];

  /// The tree-node, cell, card and section context menus (D12 §4.1): one
  /// contribution per shared action **per kind of place it is offered at**
  /// — `webwork.treeNode`, `webwork.cell`, `webwork.card`, `webwork.section`
  /// — applicable where the table says the action applies, labelled as the
  /// table labels it there, and disabled with the table's reason; then the
  /// host commands on the editor-reported kinds. Forge draws them when a
  /// hosted surface reports its target through [_showContextMenu] or the
  /// editor answers `contextTargetAt`.
  @override
  List<ForgeContextMenuContribution> get contextMenus => [
    for (final (index, action) in sharedActions.indexed)
      for (final kind in webworkActions[index].focuses)
        _contribution(kind, action, webworkActions[index]),
    for (final kind in const [
      WebworkFocusKind.section,
      WebworkFocusKind.cell,
      WebworkFocusKind.card,
    ])
      for (final action in [
        printAction,
        copyFormattedAction,
        exportICalendarAction,
      ])
        ForgeContextMenuContribution(
          targetKind: webworkForgeTargetKind(kind),
          actionId: action.id,
          group: 'host',
          isApplicable: (target) =>
              WebworkForgeContextTarget.of(target) != null,
        ),
    for (final kind in const [
      WebworkFocusKind.treeNode,
      WebworkFocusKind.section,
    ])
      ForgeContextMenuContribution(
        targetKind: webworkForgeTargetKind(kind),
        actionId: openSectionTabAction.id,
        group: 'host',
        isApplicable: (target) =>
            WebworkForgeContextTarget.of(target)?.focus.section != null,
      ),
  ];

  ForgeContextMenuContribution _contribution(
    WebworkFocusKind kind,
    ForgeAction action,
    WebworkAction entry,
  ) => ForgeContextMenuContribution(
    targetKind: webworkForgeTargetKind(kind),
    actionId: action.id,
    group: entry.group.name,
    isApplicable: (target) {
      final webwork = WebworkForgeContextTarget.of(target);
      return webwork != null && entry.appliesTo(webwork.focus);
    },
    label: (target) => webworkSheetActionLabel(
      entry,
      WebworkForgeContextTarget.of(target)?.focus.cell,
    ),
    unavailableReason: (target) {
      final webwork = WebworkForgeContextTarget.of(target);
      if (webwork == null) return 'Not a Webwork target.';
      return entry.unavailable(webwork.editor.app, webwork.focus);
    },
  );

  /// The editor presenting the document [focus] is in — a hosted body's, or
  /// an Explorer row's in the session views — else the active one. Null for a
  /// state this module does not present.
  ForgeWebworkEditor? _editorOf(WebworkAppState app, WebworkActionFocus focus) {
    if (!identical(app, _app)) return null;
    return _open[focus.locator ?? focus.treeLocator] ?? activeEditor.value;
  }

  /// A hosted surface's context menu, drawn by Forge (D12 §3.3): the
  /// request's focus becomes a Forge target of the matching kind, with the
  /// surface's own commands as the target's items, and the shell draws this
  /// module's contributions at it. The host the session state is bound to.
  /// False — and the surface draws its own menu — while no Forge shell is on
  /// screen to draw on, or for a state this module does not present.
  Future<bool> _showContextMenu(WebworkContextMenuRequest request) async {
    final shell = _shell;
    if (shell == null) return false;
    final app = WebworkAppState.maybeOf(request.context);
    final editor = app == null ? null : _editorOf(app, request.focus);
    if (editor == null) return false;
    final target = WebworkForgeContextTarget(
      editor: editor,
      focus: request.focus,
      context: request.context,
    ).toForgeTarget(own: request.own);
    return shell.contextMenus.show(target, request.at);
  }

  // ── Views, status, settings (§4.1, §4.2) ──

  /// D4's activity areas as Forge side-panel views, each following the
  /// active Webwork editor. Cross-document search is one of them — a module
  /// view, not the per-editor `supportsFind` (§3.2).
  @override
  late final List<ForgeView> views = [
    _WebworkPanelView(
      this,
      'Webwork Explorer',
      Icons.account_tree_outlined,
      () => const WebworkExplorerPanel(),
    ),
    _WebworkPanelView(
      this,
      'Webwork Search',
      Icons.search,
      () => const WebworkSearchPanel(),
    ),
    _WebworkPanelView(
      this,
      'Webwork Outline',
      Icons.list_alt,
      () => const WebworkTocPanel(),
    ),
    _WebworkPanelView(
      this,
      'Webwork Categories',
      Icons.label_outline,
      () => const WebworkCategoriesPanel(),
    ),
    _WebworkPanelView(
      this,
      'Webwork Boards',
      Icons.view_kanban_outlined,
      () => const WebworkBoardsPanel(),
    ),
    // D13 §12.5: the sessions' trails, as the standalone shell docks them
    // below its editing area.
    _WebworkPanelView(
      this,
      'Webwork AI Trail',
      Icons.auto_awesome_outlined,
      () => Builder(
        builder: (context) =>
            TomAiTrailView(controller: WebworkAppState.of(context).aiTrail),
      ),
    ),
    _WebworkPanelView(
      this,
      'Webwork Collaboration',
      Icons.forum_outlined,
      () => const WebworkCollaborationPanel(),
    ),
  ];

  @override
  List<StatusBarItem> get statusBarItems => [
    StatusBarItem(
      text: _status,
      icon: Icons.account_tree_outlined,
      alignment: StatusBarAlignment.right,
      tooltip: 'The active Webwork document',
      isActive: (state) => state.activeEditor is ForgeWebworkEditor,
    ),
    ..._statusItems.items,
  ];

  @override
  List<ForgeConfigPanel> get configPanels => [
    ForgeConfigPanel(
      id: 'webwork',
      title: 'Webwork',
      icon: Icons.account_tree_outlined,
      priority: 100,
      builder: (context) => _ActiveScope(
        module: this,
        // The panel is a list of its own; wrapping it in a scroll view
        // would hand it an unbounded height.
        child: () => const WebworkSettingsPanel(),
        empty: 'Open a Webwork document to see its settings.',
      ),
    ),
  ];
}

/// What the D3 §5 storage tiers a module is given are built over — the
/// module's token source (the container's `tokens` group), the data
/// directory its D3 §3 cache lives under, and its diagnostics sink.
class WebworkForgeStorage {
  const WebworkForgeStorage({
    required this.tokens,
    required this.dataDirectory,
    required this.diagnostics,
    required this.identity,
  });

  /// The D3 §1.2 `tokens` group, for the GitHub and git tiers.
  final TomTokenSource tokens;

  /// The D3 §1.2 `identity`, which git commits are by; null until the
  /// module's settings have been read.
  final TomIdentity? Function() identity;

  /// Where the cache lives, or null for a cache kept in memory.
  final String? dataDirectory;

  final TomDiagnostics diagnostics;
}

/// Builds the module's storage tiers. The desktop ones unless a test says
/// otherwise — the same builder the standalone root calls, so the two desktop
/// hosts cannot drift into two tier sets (woneqrc1).
typedef WebworkForgeStorageTiers =
    WebworkDesktopStorageTiers Function(WebworkForgeStorage storage);

/// The production [WebworkForgeStorageTiers]: `tom_webwork_desktop`'s
/// desktop tiers, the cache sealed — when the device asks — under the platform
/// keychain.
WebworkDesktopStorageTiers webworkForgeStorageTiers(
  WebworkForgeStorage storage,
) => webworkDesktopStorageTiers(
  tokens: storage.tokens,
  secrets: webworkPlatformSecretStore,
  dataDirectory: storage.dataDirectory,
  diagnostics: storage.diagnostics,
  committer: storage.identity,
);

/// What the D11 store factory a module is given is built over — the
/// module's collaboration key registry, its token source, the journal medium
/// its queues live on, the storage backends its documents resolve through,
/// and its diagnostics sink.
class WebworkForgeCollaboration {
  const WebworkForgeCollaboration({
    required this.keys,
    required this.tokens,
    required this.journalMedium,
    required this.storageBackends,
    required this.diagnostics,
  });

  /// The registry collaboration containers open through (D11 §2.3).
  final TomKdbxKeyProvider keys;

  /// The D3 §1.2 `tokens` group, for the GitHub Issues backend.
  final TomTokenSource tokens;

  /// Where the §7.3 and §7.1.1 queues live: the module's data directory.
  final TomBundleMedium journalMedium;

  /// The same set the documents resolve through (woneprpc76).
  final List<TomStorage> storageBackends;

  final TomDiagnostics diagnostics;
}

/// Builds the module's D11 store factory. The desktop one unless a test says
/// otherwise — the same builder the standalone root calls, so the two desktop
/// hosts cannot drift into two refusal policies.
typedef WebworkForgeAnnotationStores =
    WebworkAnnotationStoreFactory Function(
      WebworkForgeCollaboration collaboration,
    );

/// The production [WebworkForgeAnnotationStores]: `tom_webwork_desktop`'s
/// factory over the module's transports.
WebworkAnnotationStoreFactory webworkForgeAnnotationStores(
  WebworkForgeCollaboration collaboration,
) => webworkAnnotationStores(
  keys: collaboration.keys,
  tokens: collaboration.tokens,
  journalMedium: collaboration.journalMedium,
  storageBackends: collaboration.storageBackends,
  diagnostics: collaboration.diagnostics,
);

/// The objects one Forge session shares across every document it hosts.
class _WebworkForgeSession {
  _WebworkForgeSession({
    required this.tiers,
    required this.documents,
    required this.journal,
    required this.scheduler,
    required this.sync,
    required this.annotations,
  });

  /// Both wave-1 tiers and the cache the GitHub one reads through.
  final WebworkDesktopStorageTiers tiers;
  final WebworkDocumentStore documents;

  /// The D3 §4 commit journal, which a forget scrubs too.
  final TomCommitJournal journal;
  final TomSyncScheduler scheduler;
  final WebworkSyncController sync;
  final WebworkAnnotationController annotations;

  /// Hands the groups the shared controllers run on to them — by the
  /// adopting path, so reading the container does not commit it back.
  void adopt(WebworkAppSettings settings) {
    if (!settings.identity.isUnknown) {
      annotations.identity = settings.identity;
    }
    annotations.adoptSettings(settings.collaboration);
    sync.adoptSettings(settings.sync);
  }

  /// Releases the loop and the stores. The states that listened to these
  /// have already been disposed.
  void close() {
    annotations.dispose();
    sync.dispose();
    unawaited(scheduler.dispose());
  }
}

/// Renders [child] inside the session's [WebworkAppScope] — every open
/// document, as the standalone shell's areas show them — and [empty] while no
/// Webwork document is open.
class _ActiveScope extends StatelessWidget {
  const _ActiveScope({
    required this.module,
    required this.child,
    required this.empty,
  });

  final WebworkForgeModule module;
  final Widget Function() child;
  final String empty;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([module.activeEditor, ?module.app?.workspace]),
    builder: (context, _) {
      final app = module.app;
      return app == null || module.openEditors.isEmpty
          ? Padding(padding: const EdgeInsets.all(16), child: Text(empty))
          : WebworkAppScope(state: app, child: child());
    },
  );
}

/// One of D4's activity areas contributed as a Forge view (§4.1).
class _WebworkPanelView extends ForgeView {
  _WebworkPanelView(this.module, String title, this.icon, this.panel)
    : title = ValueNotifier<String>(title);

  final WebworkForgeModule module;
  final Widget Function() panel;

  @override
  final ValueNotifier<String> title;

  @override
  final ValueListenable<String?> titleExtension = ValueNotifier<String?>(null);

  @override
  final IconData icon;

  @override
  ForgeComponentSizeHints get sizeHints => const ForgeComponentSizeHints();

  @override
  Widget buildMain(BuildContext context) => _ActiveScope(
    module: module,
    child: panel,
    empty: 'No Webwork document is open.',
  );

  @override
  Widget buildCopy(BuildContext context) => buildMain(context);
}
