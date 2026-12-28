/// Webwork on phones and tablets (iOS and Android; D3 §5, D4 §1.1, §3): the
/// `tom_webwork_ui` shell — the phone layout below 600 lp, the tablet shell
/// above it — over the storage tiers a phone reaches: local documents in the
/// app's own documents folder, GitHub (D3 §2.3) and git (§2.5).
///
/// What the desktop root has and this one leaves out: the D13 AI transports
/// (no agent runs on a phone), the D36 Workspace browser, the desktop
/// clipboard's native halves, the office and PDF editors, file drop, and the
/// analyzer-backed script editor (a `script` section keeps D33 §3.7's plain
/// editor).
library;

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tom_basics/diagnostics_io.dart';
import 'package:tom_basics/tom_basics.dart'
    show TomDiagnosticsLogOutput, TomLogOutput, tomLog;
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart'
    show tomSetReaderTimeZone;
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:tom_file_system/io.dart' show TomLocalFileSystem;
import 'package:tom_file_session/io.dart' show tomDocumentStorageOf;
import 'package:tom_file_session/tom_file_session.dart' show TomDocumentStorage;
import 'package:tom_file_system/tom_file_system.dart' show TomFileSystem;
import 'package:tom_forge_kit/tom_forge_kit.dart'
    show ForgeFileStateStore, ForgeKitModule;
import 'package:tom_forge_pdf_pdfium/tom_forge_pdf_pdfium.dart'
    show ForgePdfiumModule;
import 'package:tom_host_ui/tom_host_ui.dart' show TomFlutterClipboardPort;
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_ui_support/tom_ui_support.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_scripts/d4rt.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

import 'src/another_app.dart';
import 'src/sandbox_files.dart';
import 'src/texts.dart';

/// This application's own texts.
TomTexts get _texts => webworkMobileTexts();

Future<void> main() async {
  // path_provider needs the binding.
  WidgetsFlutterBinding.ensureInitialized();
  // The texts the components read when they are constructed: the assembled
  // file of the packages this application mounts (buildkit :tom-resources).
  await webworkInstallTextResources(
    'assets/resources/tom_webwork_mobile_en.json',
  );
  // The reader's time zone, the device's (D9 §3.2).
  await tomSetReaderTimeZone();
  // The grades every component presents: the packages' defaults (Webwork
  // ships no policy, webwork decision 05d_woneb2).
  await webworkInstallAuthorization(
    'assets/resources/tom_webwork_mobile_auth.json',
  );
  // Device-local state — the settings container and its key handle, the
  // commit journal, the cache, the device file, the copies of unsaved
  // documents — under the app-support directory, never shown to the user;
  // the user's local documents in the documents folder (on iOS visible in
  // the Files app).
  final data = await getApplicationSupportDirectory();
  final documents = await getApplicationDocumentsDirectory();
  final audit = await openWebworkAuditLog(data.path);
  // D3 §1.1: the device file, read once and handed to everything that
  // writes it.
  final device = TomDeviceSettings(
    locator: '${data.path}/${WebworkDeviceKeys.fileName}',
    storage: const TomLocalFileSystemStorage(),
  );
  await device.load();
  // D34 §4.1: one formula backend per process, chosen from this device's
  // settings before any sheet is evaluated.
  final formulaBackend = selectWebworkFormulaBackend(device);
  // Open in another app (OR-12): the copies handed to other apps, under the
  // app's cache (the folder Android's FileProvider shares); what a previous
  // run left there is removed.
  final handover = '${(await getTemporaryDirectory()).path}/handover';
  await WebworkHandover.clear(handover);
  runApp(
    WebworkMobileApp(
      dataDirectory: data.path,
      documentsDirectory: documents.path,
      device: device,
      auditLog: audit,
      formulaBackend: formulaBackend,
      handoverDirectory: handover,
      kitModules: webworkMobileKitModules,
      // D4 §2.10: reminders and appointments also ring as the platform's
      // notifications.
      systemNotifier: WebworkLocalSystemNotifier(),
    ),
  );
}

/// The Webwork application for phones and tablets: builds the composition
/// root ([WebworkAppState]) over the app's own folders, the platform keystore
/// and the D28 background sync, then hosts the [WebworkShell].
///
/// Everything the first frame needs is built synchronously in
/// [State.initState]; what needs IO — the settings container and the keys it
/// holds — is hydrated afterwards and applied to the running objects, as in
/// the desktop root.
class WebworkMobileApp extends StatefulWidget {
  const WebworkMobileApp({
    super.key,
    required this.dataDirectory,
    required this.documentsDirectory,
    required this.auditLog,
    this.device,
    this.secrets,
    this.gitClient,
    this.scriptHost,
    this.formulaBackend,
    this.sessionTokens = const [],
    this.systemNotifier,
    this.handoverDirectory,
    this.openFileInAnotherApp = webworkOpenFileInAnotherApp,
    this.kitModules,
  });

  /// The app's device-local directory (the app-support directory): the D3
  /// §1.1 settings pair, the D3 §4 commit journal, the D3 §3 cache, the
  /// copies of unsaved documents. Never a document's folder.
  final String dataDirectory;

  /// The app's documents folder: every local document lives below it.
  final String documentsDirectory;

  /// The D35 §6 audit trail, opened by [main].
  final AgentAuditLog auditLog;

  /// The D3 §1.1 device file, as [main] read it, or null to open the one
  /// under [dataDirectory] at hydration.
  final TomDeviceSettings? device;

  /// The D3 §1.4 secret store, or null for the platform keystore (Keychain
  /// on iOS, Keystore on Android). A test passes an in-memory one.
  final TomSecretStore? secrets;

  /// The HTTP client git servers are reached through; null in production.
  final http.Client? gitClient;

  /// The D32 host, or null for the production one.
  final WebworkD4rtScriptHost? scriptHost;

  /// D34 §4.5's backend choice, as [main] selected it, or null.
  final WebworkFormulaBackendChoice? formulaBackend;

  /// Credentials for this session (a test's GitHub token), held by the token
  /// source and never written to the settings container.
  final List<TomToken> sessionTokens;

  /// The platform's notifications; none: the Notifications section alone.
  final WebworkSystemNotifier? systemNotifier;

  /// Where the copies handed to other apps are written ([WebworkHandover]);
  /// null for `handover/` under [dataDirectory]. [main] passes the one under
  /// the app's cache, which Android's FileProvider shares.
  final String? handoverDirectory;

  /// The native *Open in another app*; a test passes its own.
  final WebworkOpenFileInAnotherApp openFileInAnotherApp;

  /// The kit modules the Documents area's file sections open in: [main]
  /// passes [webworkMobileKitModules] (a PDF in PDFium); null registers
  /// none (a test without the native library).
  final List<ForgeKitModule> Function(WebworkAppState app)? kitModules;

  @override
  State<WebworkMobileApp> createState() => _WebworkMobileAppState();
}

class _WebworkMobileAppState extends State<WebworkMobileApp> {
  late final WebworkKeyController _keys;
  late final TomKdbxKeyProvider _documentKeys;
  late final TomKdbxKeyProvider _collaborationKeys;
  late final WebworkAppTokenSource _tokens;
  late final WebworkDesktopStorageTiers _storage;
  List<TomStorage> get _storageBackends => _storage.backends;
  WebworkDeviceCache get _cache => _storage.cache;
  late final WebworkLifecycleController _lifecycle;
  late final TomSyncScheduler _scheduler;
  late final TomCommitJournal _journal;
  late final TomBundleMedium _deviceMedium;
  late final WebworkD4rtScriptHost _scriptHost;
  late final WebworkDesktopDeviceBinding _deviceBinding;
  late final WebworkAppState _app;
  late final WebworkHandover _handover;
  late final TomFileDiagnostics _logFile;
  late final WebworkSessionLog _diagnostics;
  late final TomLogOutput _previousTomLogOutput;
  WebworkAppSettings? _settings;

  TomSecretStore get _secrets => widget.secrets ?? webworkPlatformSecretStore;

  late final WebworkSettingsStorageStatus _settingsStorage =
      WebworkSettingsStorageStatus(
        state: WebworkSettingsStorageState.keyPending,
        location: '${widget.dataDirectory}/$webworkSettingsFileName',
        onStartFresh: _startFreshSettings,
        onRetry: _retrySettings,
      );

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

  @override
  void initState() {
    super.initState();
    _documentKeys = TomKdbxKeyProvider();
    _collaborationKeys = TomKdbxKeyProvider();
    _keys = WebworkKeyController(
      provider: _documentKeys,
      collaborationProvider: _collaborationKeys,
      store: TomInMemoryKeyStore(),
    );
    _tokens = WebworkAppTokenSource(() => _settings);
    // D3 §7.1: the device-local rolling log under the app-support directory.
    _logFile = TomFileDiagnostics(
      path: '${widget.dataDirectory}/logs/webwork.log',
    );
    _diagnostics = WebworkSessionLog(sink: _logFile);
    _previousTomLogOutput = tomLog.logOutput;
    tomLog.logOutput = TomDiagnosticsLogOutput(_diagnostics);
    for (final token in widget.sessionTokens) {
      _tokens.holdForSession(token);
    }
    // D3 §5: the phone's tiers — local storage in the app's folders, GitHub
    // and git — with the 256 MiB cache default.
    _storage = webworkDesktopStorageTiers(
      tokens: _tokens,
      secrets: _secrets,
      dataDirectory: widget.dataDirectory,
      diagnostics: _diagnostics,
      committer: () => _app.annotations?.identity,
      gitClient: widget.gitClient,
      cacheQuotaBytes: webworkMobileCacheQuotaBytes,
    );
    _lifecycle = WebworkLifecycleController(
      keys: _keys,
      backends: _storageBackends,
      codecs: [
        const WebworkBundleDocumentCodec(),
        WebworkKdbxDocumentCodec(keys: _documentKeys),
      ],
      diagnostics: _diagnostics,
      // D4 §4.3: the copies of documents with unsaved changes, beside the
      // device file and outside the cache.
      localCopiesMedium: TomDirectoryBundleMedium(
        Directory('${widget.dataDirectory}/$webworkLocalCopiesFolder'),
      ),
    );
    _scheduler = TomSyncScheduler(diagnostics: _diagnostics);
    _deviceMedium = TomDirectoryBundleMedium(Directory(widget.dataDirectory));
    _journal = TomMediumCommitJournal(medium: _deviceMedium);
    _scriptHost =
        widget.scriptHost ?? WebworkD4rtScriptHost(diagnostics: _diagnostics);
    final sync = WebworkSyncController(
      scheduler: _scheduler,
      journal: _journal,
      documentStore: _lifecycle.store,
      persistSettings: (settings) async =>
          await _settings?.persistSync(settings) ?? false,
    );
    _app = WebworkAppState(
      audit: widget.auditLog,
      workspace: WebworkWorkspaceController(),
      lifecycle: _lifecycle,
      keys: _keys,
      sync: sync,
      // D3 §6: the portable clipboard binding (Flutter's clipboard; the
      // copied value is compared, not flagged, when it is cleared).
      clipboardPort: const TomFlutterClipboardPort(),
      formulaBackend: widget.formulaBackend,
      settingsStorage: _settingsStorage,
      tokens: _tokens,
      device: WebworkDeviceSettingsController(
        location: '${widget.dataDirectory}/${WebworkDeviceKeys.fileName}',
      ),
      diagnostics: _diagnostics,
      cache: _cache.controller,
      annotations: TomAnnotationController(
        scopeFor: webworkAnnotationScopeFor,
        settings: TomCollaborationSettings(),
        diagnostics: _diagnostics,
        createStore: webworkAnnotationStores(
          keys: _collaborationKeys,
          tokens: _tokens,
          journalMedium: _deviceMedium,
          storageBackends: _storageBackends,
          diagnostics: _diagnostics,
        ),
        convertContainer: webworkCollaborationConverter(
          keys: _collaborationKeys,
        ),
        sync: sync,
        syncUnits: webworkCollaborationSyncUnits(
          documents: _lifecycle.store,
          keys: _collaborationKeys,
        ),
        persistSettings: (settings) async =>
            await _settings?.persistCollaboration(settings) ?? false,
        persistIdentity: (identity) async =>
            await _settings?.persistIdentity(identity) ?? false,
      ),
      scripts: WebworkScriptController(
        host: _scriptHost,
        diagnostics: _diagnostics,
        persistSettings: (settings) async =>
            await _settings?.persistScripting(settings) ?? false,
      ),
    );
    _app.notifications.historyStore = WebworkMediumNotificationHistory(
      _deviceMedium,
    );
    unawaited(_app.notifications.loadHistory());
    unawaited(_app.gathering.bindFile(WebworkDeviceIndexFile(_deviceMedium)));
    if (widget.systemNotifier case final notifier?) {
      unawaited(_app.bindSystemNotifier(notifier));
    }
    // D4 §2.2: the kit the Documents area's editors are drawn with, and the
    // file sections' editors in it (OR-13: a PDF in PDFium; an office file
    // has none on a phone and goes to another app).
    final kit = webworkKitApi(
      _app,
      stateStore: ForgeFileStateStore(
        TomLocalFileSystem(widget.dataDirectory),
        folder: 'kit/',
      ),
    );
    for (final module
        in widget.kitModules?.call(_app) ?? const <ForgeKitModule>[]) {
      kit.registerModule(module);
    }
    _app.kitApi = kit;
    _handover = WebworkHandover(
      folder: widget.handoverDirectory ?? '${widget.dataDirectory}/handover',
      open: widget.openFileInAnotherApp,
    );
    _app.actions = WebworkMobileFileActions(
      _app,
      handover: _handover,
      pickers: WebworkSandboxFiles(
        root: widget.documentsDirectory,
        context: () => _app.flowContext?.call(),
        handover: _handover,
      ),
      newDocumentTitle: () => _texts.text('files.newDocumentTitleText.label'),
      saveAsTitle: () => _texts.text('files.saveAsTitleText.label'),
      forgetting: (locations) => TomLocationForgetting(
        locations: locations,
        keyStore: _keys.store,
        keyRegistries: [_keys.provider, _keys.collaborationProvider],
        cache: _cache.cache,
        journal: _journal,
        backends: _storageBackends,
      ),
    );
    registerWebworkContentViews(_app);
    // The device file's theme and pane layout, bound at hydration; no AI
    // trails and no Workspace roots on a phone.
    _deviceBinding = WebworkDesktopDeviceBinding(
      app: _app,
      resolveTrailDirectory: (setting) => webworkResolveAiTrailDirectory(
        setting: setting,
        commandLine: null,
        workingDirectory: null,
        dataDirectory: widget.dataDirectory,
      ),
    );
    _scheduler.start();
    unawaited(_hydrate());
  }

  /// Opens the settings container (its key from the platform keystore, D3
  /// §1.4), then the keys it holds, then hands each D3 §1.2 group to the
  /// object that runs on it — as the desktop root does.
  Future<void> _hydrate() async {
    final WebworkAppSettings settings;
    TomDeviceSettings? device;
    try {
      settings = await WebworkAppSettings.local(
        keys: _documentKeys,
        secrets: _secrets,
        directory: widget.dataDirectory,
        device: widget.device,
        diagnostics: _diagnostics,
      );
      device = settings.device;
      await settings.hydrate();
    } finally {
      await _cache.adopt(device);
    }
    for (final notice in settings.takeNotices()) {
      _app.reportNotice(notice);
    }
    _settingsStorage.state = settings.storageState;
    final keyStore = settings.keyStore;
    if (keyStore != null) await _keys.adoptStore(keyStore);
    if (!mounted) return;
    _settings = settings;
    _adoptSettings(settings);
    await _deviceBinding.bind(settings.device);
  }

  void _adoptSettings(WebworkAppSettings settings) {
    if (!settings.identity.isUnknown) {
      _app.annotations?.identity = settings.identity;
    }
    _app.preferences
      ..adopt(settings.preferences)
      ..persist = settings.persistPreferences;
    _app.notificationSettings.value = settings.notifications;
    _app.persistNotificationSettings = settings.persistNotifications;
    _app.startReminderClock();
    _app.areaDocuments
      ..adopt(settings.areaDocuments)
      ..persist = settings.persistAreaDocuments;
    final actions = _app.actions;
    if (actions is WebworkFileActions) actions.locations = settings;
    _app.sync.adoptSettings(settings.sync);
    _app.annotations?.adoptSettings(settings.collaboration);
    _app.scripts.adoptSettings(settings.scripting);
  }

  @override
  void dispose() {
    unawaited(_handover.dispose());
    unawaited(_scheduler.dispose());
    unawaited(_scriptHost.dispose());
    _app.dispose();
    _diagnostics.dispose();
    _lifecycle.close();
    _settingsStorage.dispose();
    tomLog.logOutput = _previousTomLogOutput;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_app.preferences, _app.device]),
    builder: (context, _) => MaterialApp(
      builder: tomLegacyMaterialBuilder,
      title: 'Webwork',
      debugShowCheckedModeBanner: false,
      theme: webworkLightTheme(),
      darkTheme: webworkDarkTheme(),
      themeMode: switch (_app.device.effectiveTheme(
        _app.preferences.preferences.themeMode,
      )) {
        WebworkThemeMode.system => ThemeMode.system,
        WebworkThemeMode.light => ThemeMode.light,
        WebworkThemeMode.dark => ThemeMode.dark,
      },
      home: WebworkAppScope(
        state: _app,
        child: WebworkResourcesScope(
          child: Scaffold(
            body: SafeArea(
              child: webworkInPackageScope(
                'tom_webwork_ui',
                () => const WebworkShell(),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The kit modules of the phone and tablet application (OR-13 (c)): Forge's
/// PDFium adapter, constructed under its package's name, with Webwork's
/// storage hook; PDFium is the library the build hook bundles into the app.
List<ForgeKitModule> webworkMobileKitModules(WebworkAppState app) => [
  webworkInPackageScope(
    'tom_forge_pdf_pdfium',
    () => ForgePdfiumModule(
      openExternal: webworkMobileOpenUri,
      storageOf: webworkMobileKitStorageOf,
    ),
  ),
];

/// Where a file of the kit's file system is stored, for the PDF editor: the
/// mount of Webwork's joined file system that holds it (a file section opens
/// on a working copy).
TomDocumentStorage? webworkMobileKitStorageOf(
  TomFileSystem fileSystem,
  Uri uri,
) => tomDocumentStorageOf(
  fileSystem is WebworkJoinedFileSystem
      ? fileSystem.mountOf(uri) ?? fileSystem
      : fileSystem,
  uri,
);
