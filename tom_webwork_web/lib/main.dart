import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart'
    show tomSetReaderTimeZone;
import 'package:tom_credentials_ui/tom_credentials_ui.dart';
import 'package:tom_core_sync/tom_core_sync.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:tom_core_storage/git.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_core_storage/web.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_forge_kit/tom_forge_kit.dart' show ForgeKitModule;
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
// The KDBX container format (D1 §6), which runs in a browser since
// `tom_kdbx_store` moved onto `tom_kpasslib` — encrypted documents, encrypted
// collaboration sidecars and the settings container.
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
// The settings binding and the collaboration sync units the desktop roots
// use, from the entry point that needs no `dart:io`.
import 'package:tom_webwork_desktop/portable.dart';
import 'package:tom_webwork_file_drop/tom_webwork_file_drop.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'generated/summary_scopes.g.dart';
import 'src/annotation_stores.dart';
import 'src/kit_modules.dart';
import 'src/texts.dart';

import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_script_editor/tom_webwork_script_editor.dart';

import 'src/repository_actions.dart';
import 'src/unload_guard.dart';

import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';
import 'package:tom_ui_support/tom_ui_support.dart';

/// This application's own texts.
TomTexts get _texts => webworkWebTexts();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The texts the components read when they are constructed: the assembled
  // file of the packages this application mounts (buildkit :tom-resources).
  await webworkInstallTextResources('assets/resources/tom_webwork_web_en.json');
  // The reader's time zone, the device's: a time a text formats reads in it,
  // as the calendar's days do (D9 §3 rule 2). The time-zone database is set up
  // with it (fetched in a browser).
  await tomSetReaderTimeZone();
  // The grades every component presents: the packages' defaults. Webwork
  // ships no policy (webwork decision 05d_woneb2) and has no principal of
  // Tom Core's, so the adapter's principal is null; a policy is one file
  // (auth_policy.yaml beside buildkit.yaml) when teams bring roles.
  await webworkInstallAuthorization(
    'assets/resources/tom_webwork_web_auth.json',
  );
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
  runApp(
    WebworkWebApp(
      auditLog: audit,
      scriptEditor: scriptEditor,
      // D4 §2.10: reminders and appointments also ring through the browser's
      // Notification API while a Webwork tab is open and the user allows it
      // (asked from the Notifications section's button).
      systemNotifier: WebworkLocalSystemNotifier(),
      // 07_woneb16: PDF file sections in pdf.js, office ones in ZetaOffice
      // where this build offers it.
      kitModules: webworkWebKitModules,
    ),
  );
}

/// The Webwork **browser** application: the `tom_webwork_ui` shell over the
/// GitHub storage backend alone (D3 §5).
///
/// A separate composition root from `tom_webwork_app`, not a build flag on it,
/// because everything a root decides differs here:
///
/// * **Backends.** GitHub and git on a server. D3 §5 gives web no
///   local-filesystem backend, and the backend set is a composition-root
///   decision.
/// * **Formats.** Plaintext bundles and KDBX containers: encrypted
///   documents and encrypted collaboration sidecars open and save here, and
///   P7 password sections are readable. The plaintext sidecar is the one form
///   absent — it needs a folder on a file system.
/// * **Settings.** `settings.webwork.kdbx` in IndexedDB (D3 §1.3), under a
///   passphrase typed once per session and held in memory only (D3 §1.4: a
///   browser has no platform secret store to mint a key into). Until it is
///   typed the session runs on the defaults, tokens and P8 keys are held for
///   the tab, and the Settings area leads with an "Unlock…" banner; once it
///   is, every group, the `keys` group and the `tokens` group are read from
///   the container and written back to it.
/// * **Sign-in.** A pasted personal access token: the status line's "Sign
///   in" raises the shell's token dialog outside any open, the same dialog a
///   `github:` open raises when no token is held. Held for the tab, and kept
///   in the `tokens` group once the settings are unlocked. An OAuth device
///   flow needs a client id and a server, and is D15's (wave 3).
/// * **AI.** Absent. Both D13 §2.3 transports are local processes — a VS Code
///   server on a port, a Node child — and a browser tab can start neither. The
///   controller's default provider reports unavailable, which is the truthful
///   state and disables every D13 §5 affordance rather than offering one that fails.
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

  /// The medium the settings container (`settings.webwork.kdbx`) is kept on.
  /// `main` leaves it null and gets IndexedDB; a test passes an in-memory one.
  final TomBundleMedium? settingsMedium;

  /// The medium the local copies of documents with unsaved changes are kept
  /// on (D4 §4.3). `main` leaves it null and gets IndexedDB; a test passes an
  /// in-memory one.
  final TomBundleMedium? localCopiesMedium;

  /// The D35 §6 audit trail — IndexedDB in [main], and required for the
  /// reason the desktop root's is: the only default a widget could write is
  /// the in-memory log, which is not a record.
  final AgentAuditLog auditLog;

  /// D33 §3's analyzer-backed script editor, as [main] opened it, or null for
  /// a session without one: `script` sections then keep the D33 §3.7 editor. No
  /// script runs in a browser — this root links no host — but a script is
  /// still written here, and authoring assistance is what D33 §3 is for.
  final WebworkScriptEditorOpening? scriptEditor;

  const WebworkWebApp({
    super.key,
    required this.auditLog,
    this.scriptEditor,
    this.tokens,
    this.gitHubClient,
    this.gitClient,
    this.journalMedium,
    this.settingsMedium,
    this.localCopiesMedium,
    this.systemNotifier,
    this.kitModules,
  });

  /// The browser's notifications the reminders and appointments ring
  /// through (D4 §2.10); none: the Notifications section alone.
  final WebworkSystemNotifier? systemNotifier;

  /// The kit modules the Documents area's editors come from (07_woneb16):
  /// [webworkWebKitModules] (the PDF and office editors); none: a file
  /// section offers *Open externally* and *Save as* only.
  final List<ForgeKitModule> Function()? kitModules;

  @override
  State<WebworkWebApp> createState() => _WebworkWebAppState();
}

/// How much the session's D3 §3 cache may hold. It is memory, in a tab, so
/// it is sized like memory rather than like a disk.
const _sessionCacheBytes = 64 << 20;

/// The locator scheme of what this root keeps on its device medium, and the
/// settings container's locator under it (D3 §1.3).
const webworkBrowserPrefix = 'browser:';
const webworkBrowserSettingsLocator =
    '$webworkBrowserPrefix$webworkSettingsFileName';

class _WebworkWebAppState extends State<WebworkWebApp> {
  /// The IndexedDB store of the settings container and, beside it, the
  /// device file (D3 §1.1).
  late final TomBundleMedium _settingsMedium =
      widget.settingsMedium ?? tomOpenBrowserMedium('webwork.settings');

  late final WebworkKeyController _keys;
  late final TomKdbxKeyProvider _documentKeys;
  late final TomKdbxKeyProvider _collaborationKeys;

  /// The session's tokens, ahead of the `tokens` group once the settings are
  /// unlocked — the desktop roots' source, over this root's settings.
  late final WebworkAppTokenSource _tokens;

  /// The settings container in IndexedDB, under the session's passphrase.
  late final WebworkAppSettings _settings;

  /// Whether the passphrase has opened [_settings] this session. Until then
  /// no group is read from it or written to it.
  bool _unlocked = false;

  /// The status line's sign-in over [_tokens], and the shell's token keeper:
  /// one object, so the item and the backend's credential cannot disagree.
  late final TomSignIn _signIn;
  late final WebworkLifecycleController _lifecycle;
  late final TomSyncScheduler _scheduler;

  /// The D3 §7.1 sink for the browser build.
  ///
  /// In-memory and bounded, and unlike the desktop root that is where it
  /// *stays*: D3 §7.1's device-local rolling file needs a filesystem, which a
  /// tab does not have. So this is not a placeholder — it is the browser's
  /// answer, and records here live for the session.
  ///
  /// `WebworkAppState.diagnosticsLog` is correspondingly **not** bound below,
  /// so the Settings area's Diagnostics section is absent rather than offering
  /// to reveal a file that cannot exist.
  /// The session's diagnostics, in memory (a tab keeps no file): the ring
  /// the Output view's channels read (D4 §2.11).
  final WebworkSessionLog _diagnostics = WebworkSessionLog();

  /// D3 §1.3/§1.4 — the Settings area's banner: "passphrase required" until
  /// the session's passphrase opens the container, then writable.
  late final WebworkSettingsStorageStatus _settingsStorage =
      WebworkSettingsStorageStatus(
        state: WebworkSettingsStorageState.passphraseRequired,
        location: _texts.text('settings.browserLocationText.label'),
        onUnlock: _unlockSettings,
        passphraseExists: () => _settings.containerExists(),
        onReplacePassphrase: _replaceSettings,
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
    // Two providers, as on the desktop: P8 gives documents and collaboration
    // sidecars separate default keys. The store starts in-session and is
    // replaced with the D3 §1.2 `keys` group once the passphrase opens the
    // settings container — a key the W11 prompt was told to remember before
    // then is carried into the group at that point.
    _documentKeys = TomKdbxKeyProvider();
    _collaborationKeys = TomKdbxKeyProvider();
    _keys = WebworkKeyController(
      provider: _documentKeys,
      collaborationProvider: _collaborationKeys,
      store: TomInMemoryKeyStore(),
    );
    // D3 §1.3: the settings container, in IndexedDB. Its own key is not a P8
    // key and not on the providers above: D3 §1.4 gives a browser no secret
    // store, so the key is the passphrase the user types, registered on a
    // provider of its own and held in memory for the session only.
    _settings = WebworkAppSettings(
      TomKdbxSettingsContainer(
        locator: webworkBrowserSettingsLocator,
        storage: TomMediumFileStorage(
          medium: _settingsMedium,
          prefix: webworkBrowserPrefix,
        ),
        keys: TomKdbxKeyProvider(),
        namespace: webworkSettingsNamespace,
      ),
      diagnostics: _diagnostics,
    );
    _tokens = WebworkAppTokenSource(
      () => _unlocked ? _settings : null,
      session: widget.tokens,
      keepsBeyondSession: () => _unlocked,
    );
    // D3 §5: the session's sign-in, over the same source — so the item, the
    // backends and the Settings area's Tokens section read one place. The
    // note is what the status line says beside the host, and it changes when
    // the settings are unlocked and a token starts to be kept.
    _signIn = TomSignIn(
      host: TomGitHubStorage.host,
      keeper: _tokens,
      sessionNote: _texts.text('signIn.tabOnlyMessage.text'),
    );
    // Two backends, GitHub and git on a server. Not "the desktop list minus
    // the local ones" — D3 §5's web row is its own list, and a root says what
    // its build contains.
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
        codecs: [
          const WebworkBundleDocumentCodec(),
          WebworkKdbxDocumentCodec(keys: _documentKeys),
        ],
        diagnostics: _diagnostics,
      ),
      localCopiesMedium:
          widget.localCopiesMedium ??
          tomOpenBrowserMedium(webworkLocalCopiesBrowserStore),
    );
    _scheduler = TomSyncScheduler(diagnostics: _diagnostics);
    // Durable across reloads, which is the only version of this that does
    // anything: a tab closed with an undelivered commit must still have it on
    // the next visit. IndexedDB, whose quota is a share of the disk; a write
    // it still refuses is reported by the sync engine rather than dropped
    // — see `tom_core_storage`'s browser medium.
    _deviceMedium =
        widget.journalMedium ?? tomOpenBrowserMedium('webwork.journal');
    _journal = TomMediumCommitJournal(medium: _deviceMedium);
    _app = WebworkAppState(
      audit: widget.auditLog,
      workspace: WebworkWorkspaceController(),
      lifecycle: _lifecycle,
      keys: _keys,
      diagnostics: _diagnostics,
      // D3 §1.3/§1.4: the container in IndexedDB, locked until the session's
      // passphrase is typed — the banner says so and offers "Unlock…".
      settingsStorage: _settingsStorage,
      // A token typed into the status line's sign-in, the shell's prompt or
      // the Settings area is held for the tab and, once the settings are
      // unlocked, kept in the `tokens` group. The sign-in is the keeper, so
      // all three write to the one source and the item follows.
      signIn: _signIn,
      // No `device` controller: the Settings area's "This device" tab edits a
      // device file it can name; the browser's, in IndexedDB, keeps only the
      // layout and the autosave interval (`_restoreDeviceState`).
      sync: WebworkSyncController(
        scheduler: _scheduler,
        journal: _journal,
        documentStore: _lifecycle.store,
        // `false` while the settings are locked: the panel then says
        // "applied, but not saved", which is true until the passphrase is in.
        persistSettings: (settings) async =>
            _unlocked && await _settings.persistSync(settings),
      ),
      // D11 on web: GitHub Issues, or the encrypted collaboration sidecar in
      // the folder's repository — see `annotation_stores.dart`. The sidecar
      // joins the D28 §9 loop through the desktop roots' unit factory; the
      // plaintext form cannot exist off a file system.
      annotations: TomAnnotationController(
        scopeFor: webworkAnnotationScopeFor,
        settings: TomCollaborationSettings(),
        createStore: webworkWebAnnotationStores(
          keys: _collaborationKeys,
          tokens: _tokens,
          journalMedium: _deviceMedium,
          storageBackends: [_github, _git],
          diagnostics: _diagnostics,
        ),
        syncUnits: webworkCollaborationSyncUnits(
          documents: _lifecycle.store,
          keys: _collaborationKeys,
        ),
        // No `convertContainer`: the D11 §4.2 conversion moves a folder
        // between its plaintext and its encrypted form, and a browser folder
        // can hold only the encrypted one. Unbound, the shell does not offer
        // the action.
        diagnostics: _diagnostics,
        persistSettings: (settings) async =>
            _unlocked && await _settings.persistCollaboration(settings),
        persistIdentity: (identity) async =>
            _unlocked && await _settings.persistIdentity(identity),
      ),
      // `ai` is deliberately omitted: the controller's default provider reports
      // unavailable, and both D13 §2.3 transports are local processes a browser
      // tab cannot start.
    );
    // D4 §2.10: the notification history is device-local, in IndexedDB
    // beside the journal; an entry about an encrypted document stays in memory.
    _app.notifications.historyStore = WebworkMediumNotificationHistory(
      _deviceMedium,
    );
    unawaited(_app.notifications.loadHistory());
    // D4 §2.1: the device index of the areas that gather every document,
    // beside the notification history; an encrypted document's entries stay
    // in memory.
    unawaited(_app.gathering.bindFile(WebworkDeviceIndexFile(_deviceMedium)));
    if (widget.systemNotifier case final notifier?) {
      unawaited(_app.bindSystemNotifier(notifier));
    }
    // D4 §2.2: the kit the Documents area's editors are drawn with, and
    // the modules whose editors a file section opens in (07_woneb16).
    final kit = webworkKitApi(_app);
    for (final module
        in widget.kitModules?.call() ?? const <ForgeKitModule>[]) {
      kit.registerModule(module);
    }
    _app.kitApi = kit;
    // D2 §2.5: a file dragged in from the operating system becomes an item.
    _app.fileDrop = webworkFileDrop;
    _app.actions = WebworkRepositoryActions(
      _app,
      locations: _locations,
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
    unawaited(_restoreDeviceState());
    unawaited(_announceLockedSettings());
    _removeUnloadGuard = installUnloadGuard(() => webworkWorkAtRisk(_app));
  }

  /// D4 §2.7, §4.3: what the browser keeps of a session — the area layout
  /// with every tab's place, the phone overlay cluster, the autosave
  /// interval — in the device file beside the settings container in
  /// IndexedDB, unencrypted like the desktop's (it names positions, never
  /// content); and the start's question whether to continue where the user
  /// left off. A device file that cannot be read starts on the defaults and
  /// keeps the layout for the tab only.
  Future<void> _restoreDeviceState() async {
    final device = TomDeviceSettings(
      locator: '$webworkBrowserPrefix${WebworkDeviceKeys.fileName}',
      storage: TomMediumFileStorage(
        medium: _settingsMedium,
        prefix: webworkBrowserPrefix,
      ),
    );
    try {
      await device.load();
    } on TomStorageException {
      await restoreWebworkWorkspace(_app);
      return;
    }
    if (!mounted) return;
    Future<bool> save(String message) async {
      try {
        await device.save(message: message);
        return true;
      } on TomStorageException {
        return false;
      }
    }

    _app.device.adoptAutosaveInterval(device.autosaveInterval);
    // D4 §2.1: the documents the empty state lists to open again.
    _app.recentDocuments
      ..adopt(device.recentDocuments)
      ..persist = (locators) {
        device.recentDocuments = locators;
        return save('Record the recent Webwork documents');
      };
    _app.device.adoptOutputBounds(device.outputBounds);
    // D4 §2.1: what each item area gathers.
    _app.gathering
      ..adoptModes(device.areaGathering)
      ..persistModes = (modes) {
        device.areaGathering = modes;
        return save('Record what the Webwork areas gather');
      };
    _app.layoutPersistence
      ..write = (layout) {
        device
          ..overlayClusterCorner = layout.overlayCorner?.name
          ..overlayClusterArrangement = layout.overlayArrangement?.name;
        return save('Record the Webwork overlay cluster');
      }
      ..clear = () {
        device.clearLayout();
        return save('Reset the Webwork workspace layout');
      };
    await restoreWebworkWorkspace(
      _app,
      store: WebworkDeviceLayoutStore(device, save: save),
      overlayCorner: WebworkOverlayCorner.named(device.overlayClusterCorner),
      overlayArrangement: WebworkOverlayArrangement.named(
        device.overlayClusterArrangement,
      ),
    );
  }

  /// The D3 §1.2 `locations` group: held for the tab until the settings are
  /// unlocked, read from and written to the container after.
  late final _WebLocations _locations = _WebLocations(
    () => _unlocked ? _settings : null,
  );

  /// Says once, at start, that the settings exist and are locked — the one
  /// moment a returning user needs to hear it. A first visit has no
  /// container and nothing to say; the banner offers to choose a passphrase.
  Future<void> _announceLockedSettings() async {
    final bool exists;
    try {
      exists = await _settings.containerExists();
    } on Object catch (error) {
      _diagnostics.log(
        TomDiagnosticEvent(
          operation: 'settings.container.unreadable',
          level: TomDiagnosticLevel.warn,
          fields: {
            'locator': webworkBrowserSettingsLocator,
            'error': '${error.runtimeType}',
          },
        ),
      );
      return;
    }
    if (!exists || !mounted || _unlocked) return;
    final notice = TomDiagnosticNotice(
      operation: 'settings.passphrase.required',
      level: TomDiagnosticLevel.info,
      fields: {'locator': webworkBrowserSettingsLocator},
      message: _texts.text('settings.lockedMessage.text'),
    );
    _diagnostics.log(notice.event);
    _app.reportNotice(notice);
  }

  /// The banner's "Unlock…": the passphrase opens (or, on a first visit,
  /// creates) the container, and every group is adopted from it.
  Future<bool> _unlockSettings(String passphrase) async {
    final opened = await _settings.unlockWithPassphrase(passphrase);
    if (opened) await _adoptSettings();
    return opened;
  }

  /// The forgotten-passphrase way out: fresh settings under a new passphrase.
  Future<String?> _replaceSettings(
    String passphrase, {
    required bool keepBackup,
  }) async {
    final backup = await _settings.replaceWithPassphrase(
      passphrase,
      keepBackup: keepBackup,
    );
    if (_settings.storageState == WebworkSettingsStorageState.writable) {
      await _adoptSettings();
    }
    return backup;
  }

  /// Hands each D3 §1.2 group to the object that runs on it, as the desktop
  /// roots do at launch — here at unlock, the first moment the container can
  /// be read. What the tab held until then (a remembered key, a typed token,
  /// a registered location) is carried into the container.
  Future<void> _adoptSettings() async {
    _unlocked = true;
    for (final notice in _settings.takeNotices()) {
      _app.reportNotice(notice);
    }
    final keyStore = _settings.keyStore;
    if (keyStore != null) await _keys.adoptStore(keyStore);
    await _locations.carryInto(_settings);
    for (final listing in await _tokens.listTokens()) {
      final token = await _tokens.tokenFor(listing.host);
      if (token != null && await _settings.tokenFor(listing.host) == null) {
        await _settings.persistToken(token);
      }
    }
    if (!mounted) return;
    _signIn.sessionNote = null;
    final settings = _settings;
    if (!settings.identity.isUnknown) {
      _app.annotations?.identity = settings.identity;
    }
    _app.preferences
      ..adopt(settings.preferences)
      ..persist = settings.persistPreferences;
    _app.sync.adoptSettings(settings.sync);
    _app.annotations?.adoptSettings(settings.collaboration);
    // D3 §1.2 `notifications` (D4 §2.10): which sources show, the history
    // bound.
    _app.notificationSettings.value = settings.notifications;
    _app.persistNotificationSettings = settings.persistNotifications;
    // D8 §11.2: what rings is recorded and raised from now on, at the
    // `notifications` group's date-only time.
    _app.startReminderClock();
    // D3 §1.2 `areaDocuments` (D4 §2.1): each shortcut area's document.
    _app.areaDocuments
      ..adopt(settings.areaDocuments)
      ..persist = settings.persistAreaDocuments;
  }

  @override
  void dispose() {
    _removeUnloadGuard();
    unawaited(_scheduler.dispose());
    _app.dispose();
    _diagnostics.dispose();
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
      // Hosts the widgets still built on the in-SDK Material library and
      // what they show in overlays (tom_ui_support).
      builder: tomLegacyMaterialBuilder,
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
        // Once above the shell: a rebuild when the texts or the grades change.
        // The shell is constructed in its package's scope, where the root
        // mounts its texts and declarations.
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

/// The `locations` group for a root whose settings open during the session:
/// held in memory until [_settings] answers, then the container's.
class _WebLocations implements TomLocationRegistry {
  _WebLocations(this._settings);

  final TomLocationRegistry? Function() _settings;
  final TomInMemoryLocationRegistry _session = TomInMemoryLocationRegistry();

  TomLocationRegistry get _current => _settings() ?? _session;

  @override
  List<TomStorageLocation> get locations => _current.locations;

  @override
  Future<bool> register(TomStorageLocation location) =>
      _current.register(location);

  @override
  Future<bool> forget(String locator) => _current.forget(locator);

  /// Registers in [settings] what the tab registered before it was unlocked.
  Future<void> carryInto(TomLocationRegistry settings) async {
    for (final location in _session.locations) {
      if (settings.locations.every((l) => l.locator != location.locator)) {
        await settings.register(location);
      }
    }
  }
}
