/// The desktop hosts' user-settings bootstrap (D3 §1.1/§1.2).
///
/// Shared by both desktop hosts: the standalone app binds it in its root, and
/// the Tom Forge adapter binds the same object for every document it hosts
/// (D12 §5 — hosted settings live in Webwork's own container, never Forge's).
///
/// D3 §1.1 places `settings.webwork.kdbx` at "a storage location like any
/// document". A desktop host's only registered location in wave 1 is the
/// local filesystem, so its default is the platform app-support directory —
/// the same place the device settings would sit, reached through the *same*
/// [TomStorage] backend the documents use rather than through `dart:io`, so
/// pointing the container at a GitHub location later is a change of locator and
/// nothing else.
///
/// **There is no plaintext fallback, by design.** The container holds tokens
/// and P8 keys (D3 §1.2), so D3 §1.3 forbids an unencrypted copy of it — which
/// has a visible consequence: until a key exists, user settings cannot be
/// stored at all. That is the spec's own arithmetic, not a shortcut. Every
/// write therefore reports whether it landed, and [storageState] says for the
/// whole session which of the states the container is in — what the Settings
/// area leads with.
///
/// **A secret store that fails is a state, not a crash (woneqrb9).** The §1.4
/// bootstrap reaches the platform keychain, and a keychain can be locked,
/// denied, missing an entitlement, or behind a channel that errors. That is
/// caught here, logged as `settings.key.unavailable` (the failure's type and
/// the platform's code — never a secret), said once, and the session runs on
/// in-memory settings until [retryBootstrap] finds the store answering.
library;

import 'package:tom_credentials_ui/tom_credentials_ui.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'settings_storage/default_storage.dart';

/// Reads and writes the D3 §1.2 groups the desktop hosts use.
///
/// Deliberately thin: it owns *when* the container is read and committed, and
/// delegates every question of layout to the group bindings
/// (`WebworkSettingsGroups`). Adding a group here is adding a getter/setter
/// pair, never a change to the loading logic — the same open-registry shape
/// seam S23 asks of the store itself.
class WebworkAppSettings implements TomLocationRegistry {
  final TomKdbxSettingsContainer container;

  /// The D3 §1.1 **device** half of the pair, or null when this build has none.
  ///
  /// Held rather than discarded after the §1.4 bootstrap because a second key
  /// lives in it: §7.1 puts the diagnostics log's location in device settings,
  /// and the root reconciles that after the container is open. Loaded by the
  /// bootstrap, so a reader here needs no second read.
  final TomDeviceSettings? device;

  /// The last value read from (or written to) the container.
  ///
  /// Held rather than re-read because settings are advisory and read on every
  /// tick: a cached value that is one commit stale costs a slightly late
  /// cadence change, whereas decrypting a KDBX file on the sync clock costs
  /// the clock.
  WebworkSyncSettings sync = WebworkSyncSettings.defaults;

  /// The D3 §1.2 `collaboration` group — the per-location backend and container
  /// form the D11 store factory selects on (§4.2, §5).
  ///
  /// Written only by a completed §5 migration, never by a settings toggle: the
  /// pin says which backend a folder's annotations *are in*, so flipping it on
  /// its own would point the folder at a store holding none of them. The
  /// migration copies first and pins second — see [persistCollaboration].
  WebworkCollaborationSettings collaboration = WebworkCollaborationSettings();

  /// The D3 §1.2 `identity` group — who authored content is attributed to.
  TomIdentity identity = TomIdentity.unknown;

  /// The D3 §1.2 roaming `preferences` group — the choices that follow the user
  /// between devices (theme, default categories).
  WebworkRoamingPreferences preferences = WebworkRoamingPreferences.defaults;

  /// The D3 §1.2 `ai` group (D13 §9) — which VS Code window's CLI server the
  /// hosted transport pins to.
  WebworkAiSettings ai = WebworkAiSettings.defaults;

  /// The D35 §10 `agentTools` group.
  WebworkAgentToolSettings agentTools = WebworkAgentToolSettings.defaults;

  /// The D3 §1.2 `scripting` group (D32 §4.3.2 step 1) — the **ceiling** every
  /// script run resolves against: what this machine's user is willing to let
  /// *any* document do.
  ///
  /// Empty by default, and empty states nothing: the narrowing's neutral
  /// element, so an unconfigured machine runs on the built-in defaults rather
  /// than on a guess. It narrows only — no layer can re-grant what a lower one
  /// withheld — so a stale container can never widen a run.
  ScriptingPermissionSet scripting = ScriptingPermissionSet.empty;

  /// The D3 §1.2 `locations` group — the storage locations this user has
  /// registered.
  ///
  /// Cached like the other read-mostly groups: the open flow asks for it every
  /// time a picker is raised, and re-reading a KDBX container to list a handful
  /// of display names would put a file read in front of a dialog.
  @override
  List<TomStorageLocation> locations = const [];

  /// Where a malformed group is reported. A group this build cannot parse is a
  /// fact worth logging and never a reason to fail a launch.
  final TomDiagnostics diagnostics;

  /// The D3 §1.4 bootstrap that mints or recovers the container's key, held
  /// so a secret store that failed can be asked again ([retryBootstrap]).
  /// Null for a settings object built over a container whose key the caller
  /// registered itself.
  final TomKdbxSettingsBootstrap? _bootstrap;

  WebworkAppSettings(
    this.container, {
    this.device,
    this.diagnostics = const TomNullDiagnostics(),
    TomKdbxSettingsBootstrap? bootstrap,
  }) : _bootstrap = bootstrap;

  /// Builds the container over the local filesystem in the app-support
  /// directory, minting or recovering its key through the D3 §1.4 bootstrap.
  ///
  /// The bootstrap is what makes the container writable on a fresh install:
  /// §1.3 forbids a plaintext copy, so without a key there is nowhere to put
  /// user settings at all. The key is *minted*, never chosen — a first-launch
  /// passphrase prompt for a file the user has not heard of teaches them to
  /// type one without reading — and its handle goes in device settings while
  /// the secret itself goes in the platform secret store.
  ///
  /// [directory] says where the pair of files lives, and is required rather
  /// than defaulted: resolving the platform app-support path is a
  /// `path_provider` platform channel, and a channel call buried in a
  /// constructor is one a test cannot avoid and a caller cannot see. The app
  /// resolves it once, before the first frame, and hands the same directory to
  /// everything device-local — the settings pair here, the D3 §4 commit journal
  /// beside it.
  ///
  /// [device] is the device file to use when the host already holds one —
  /// the standalone root reads it before the first frame to choose a formula
  /// backend. **One object per file**, because its writes are queued on the
  /// object: two objects over one file would each believe they hold its head,
  /// and one's write would be refused for the other's. Null opens it here.
  ///
  /// **Never throws for the secret store.** A keychain that cannot be asked
  /// leaves the returned object in [WebworkSettingsStorageState.keyUnavailable]
  /// with the failure logged and a notice queued; [hydrate] then keeps every
  /// group at its defaults and the session runs in memory. Device-file
  /// failures still propagate: a directory that cannot be read is the host's
  /// problem, not the keychain's.
  static Future<WebworkAppSettings> local({
    required TomKdbxKeyProvider keys,
    required TomSecretStore secrets,
    required String directory,
    TomDeviceSettings? device,
    TomStorage? storage,
    TomDiagnostics diagnostics = const TomNullDiagnostics(),
  }) async {
    storage ??= webworkDefaultSettingsStorage();
    device ??= TomDeviceSettings(
      locator: '$directory/${WebworkDeviceKeys.fileName}',
      storage: storage,
    );
    final locator = '$directory/$webworkSettingsFileName';
    final bootstrap = TomKdbxSettingsBootstrap(
      device: device,
      secrets: secrets,
      keys: keys,
      storage: storage,
      locator: locator,
      namespace: webworkSettingsNamespace,
    );
    // The container is built here rather than taken from `ensure`, so the
    // object every caller holds outlives a bootstrap that failed and is the
    // same one a retry opens: the bootstrap's effect is the key it registers
    // on [keys], and the container reads that provider at load time.
    final settings = WebworkAppSettings(
      TomKdbxSettingsContainer(
        locator: locator,
        storage: storage,
        keys: keys,
        namespace: webworkSettingsNamespace,
      ),
      device: device,
      diagnostics: diagnostics,
      bootstrap: bootstrap,
    );
    await settings._ensureKey();
    return settings;
  }

  /// Runs the §1.4 bootstrap; answers whether the key is registered.
  ///
  /// A [TomSecretStoreException] — the store could not be asked — is the
  /// one failure absorbed: the state becomes [keyUnavailable], the event is
  /// logged on **every** attempt (each is a line a support reader may need),
  /// and the notice is queued **once per episode** — when the state *enters*
  /// `keyUnavailable`, not when a retry finds it still there. The person who
  /// pressed "Try again" is looking at the banner; a second sentence would
  /// tell them what they can see.
  ///
  /// The event carries the failed step, the failure's type and the platform's
  /// code when it gave one. Not its message: a keychain's message is prose
  /// about the failure, and D3 §7.1 keeps the log to the structural facts.
  Future<bool> _ensureKey() async {
    final bootstrap = _bootstrap;
    if (bootstrap == null) return true;
    try {
      await bootstrap.ensure();
      // A store that answers ends the episode: the state goes back to "not
      // read yet" so [hydrate] reads the container rather than standing on
      // the failure it was told to keep.
      if (storageState == WebworkSettingsStorageState.keyUnavailable) {
        storageState = WebworkSettingsStorageState.keyPending;
      }
      return true;
    } on TomSecretStoreException catch (error) {
      final cause = error.cause;
      final notice = TomDiagnosticNotice(
        operation: 'settings.key.unavailable',
        fields: {
          'locator': container.locator,
          'step': error.step.name,
          'error': '${cause.runtimeType}',
          if (cause is PlatformException) 'code': cause.code,
        },
        message: 'Webwork could not reach this device\'s secret store, so it '
            'has no key for your settings. Changes you make apply until '
            'Webwork closes but are not saved. Your documents are '
            'unaffected: they have their own keys.',
      );
      if (storageState == WebworkSettingsStorageState.keyUnavailable) {
        diagnostics.log(notice.event);
      } else {
        _report(notice);
      }
      storageState = WebworkSettingsStorageState.keyUnavailable;
      return false;
    }
  }

  /// Asks the secret store again — the Settings banner's "Try again" — and,
  /// if it now answers, reads the container as a launch would.
  ///
  /// Afterwards [storageState] is whatever [hydrate] found: writable when the
  /// key opens the file, locked or unreadable when the store answered but the
  /// container does not, and still `keyUnavailable` when the store did not.
  /// The groups are re-read from the container, so what it holds supersedes
  /// what this session edited in memory — those edits were reported unsaved,
  /// and a retry that succeeds should leave the session where a launch over
  /// a working keychain would. The caller re-adopts [keyStore] so a key
  /// remembered while the store was down is carried into the `keys` group.
  Future<void> retryBootstrap() async {
    if (!await _ensureKey()) return;
    await hydrate();
  }

  /// Opens the container with a passphrase — D3 §1.4's web rule, where there
  /// is no platform secret store to mint a key into: the settings key is a
  /// passphrase typed once per session, held in memory for the session and
  /// never written anywhere.
  ///
  /// Registers [passphrase] as the container's key and reads it as a launch
  /// would. A container that does not exist yet is created under it and
  /// written at once — the passphrase is then the file's, and the next
  /// session asks for it rather than offering to choose one — so the same
  /// call both chooses a passphrase and unlocks with one. A passphrase the container refuses is withdrawn again — a wrong
  /// guess must not stay registered, where the next write would try to commit
  /// under it — and [storageState] goes back to
  /// [WebworkSettingsStorageState.passphraseRequired]; the dialog that asked
  /// says why, so the locked notice [hydrate] queues for a reset keychain is
  /// dropped and an event is logged instead. Answers whether it opened.
  Future<bool> unlockWithPassphrase(String passphrase) async {
    container.keys.setKeyFor(
      container.locator,
      Credentials(ProtectedValue.fromString(passphrase)),
    );
    final existed = await containerExists();
    final before = _notices.length;
    await hydrate();
    if (storageState != WebworkSettingsStorageState.locked) {
      if (storageState != WebworkSettingsStorageState.writable) return false;
      return existed || await _persist('Choose the settings passphrase', (_) {});
    }
    container.keys.removeKeyFor(container.locator);
    _notices.removeRange(before, _notices.length);
    diagnostics.log(TomDiagnosticEvent(
      operation: 'settings.passphrase.refused',
      level: TomDiagnosticLevel.info,
      fields: {'locator': container.locator},
    ));
    storageState = WebworkSettingsStorageState.passphraseRequired;
    return false;
  }

  /// The forgotten-passphrase way out on the web: fresh settings under the
  /// new [passphrase] in place of a container no passphrase typed this
  /// session opens, the old file kept beside them when [keepBackup] is set.
  /// Answers the backup's locator or null.
  ///
  /// [startFresh] re-proves that the file does not open under the configured
  /// key before it touches it, and the new passphrase is that key — so a
  /// "new" passphrase that is in fact the old one opens the container
  /// instead of replacing it, and nothing is discarded.
  Future<String?> replaceWithPassphrase(
    String passphrase, {
    required bool keepBackup,
  }) async {
    container.keys.setKeyFor(
      container.locator,
      Credentials(ProtectedValue.fromString(passphrase)),
    );
    if (!await containerExists()) {
      await hydrate();
      return null;
    }
    try {
      await container.load();
    } on TomKeyRequiredException {
      final backup = await startFresh(keepBackup: keepBackup);
      await hydrate();
      return backup;
    }
    await hydrate();
    return null;
  }

  /// Whether the container exists yet, so a passphrase prompt can say whether
  /// it is choosing a passphrase or asking for the one already chosen.
  Future<bool> containerExists() async =>
      await container.storage.headOf(container.locator) != null;

  /// The D3 §1.2 `keys` group, once the container is open.
  ///
  /// Null before then — the group lives *inside* `settings.webwork.kdbx`, so
  /// there is no key store until the file it is in has been read. Callers hand
  /// it to [WebworkKeyController.store]; before it exists the controller keeps
  /// its in-session store, which is the truthful state rather than a stub.
  /// Key files are resolved through the container's own backend: a `keys` entry
  /// stores a *locator*, not the bytes, so the bytes come from wherever that
  /// locator points — the same place documents and settings come from.
  ///
  /// **Every write commits the container.** The `keys` group is entries inside
  /// `settings.webwork.kdbx`, so a key put into it lives in memory until the
  /// file is written; a key prompt's "remember" that waited for some *other*
  /// group's write to carry it would be forgotten by any session that changed
  /// nothing else. The commit fails closed like every other write here
  /// ([_persist]): a container this device cannot open is never replaced.
  TomKeyStore? get keyStore {
    final store = container.store;
    return store == null
        ? null
        : _CommittingKeyStore(
            TomKdbxKeyStore(store, keyFiles: container.storage),
            (message) => _persist(message, (_) {}),
          );
  }

  /// Which of the D3 §1.3/§1.4 states the container is in, as [hydrate] found
  /// it: writable, no key yet, key unavailable (the secret store could not be
  /// asked), locked (a key the file refuses), or unreadable.
  ///
  /// `keyPending` until [hydrate] has run, which is the truthful answer before
  /// anything has been read. The composition root hands it to the shell's
  /// Settings area, which leads with it for the whole session.
  WebworkSettingsStorageState storageState =
      WebworkSettingsStorageState.keyPending;

  /// Replaces a locked container with fresh settings (the Settings area's
  /// confirmed "start fresh"), keeping the old file beside it as a backup when
  /// [keepBackup] is set; answers the backup's locator or null.
  ///
  /// The container's [TomKdbxSettingsContainer.discardUnopenable] re-proves
  /// that the file does not open before it touches it. Every group is already
  /// at its defaults — a locked container never hydrated any — so nothing here
  /// needs resetting; the fresh container simply makes the next write land.
  Future<String?> startFresh({required bool keepBackup}) async {
    final backup = await container.discardUnopenable(keepBackup: keepBackup);
    diagnostics.log(TomDiagnosticEvent(
      operation: 'settings.container.reset',
      level: TomDiagnosticLevel.warn,
      fields: {
        'locator': container.locator,
        'backup': ?backup,
      },
    ));
    storageState = WebworkSettingsStorageState.writable;
    return backup;
  }

  /// Reads the container if a key allows it, leaving every group at its
  /// defaults otherwise.
  ///
  /// Never throws and never prompts: this runs at start-up, before the user
  /// has opened anything, and an application that demands a passphrase for a
  /// file the user has not heard of has taught them to type it without
  /// reading. A locked container simply means the built-in defaults — the
  /// bottom rung of the D3 §1.1 ladder — stay in force.
  ///
  /// **Each group is read independently.** A group whose fragment this build
  /// cannot parse — a newer version's key, a hand-edited file — falls back to
  /// that group's own defaults and is logged; it does not cost the others.
  /// Reading them in one `try` would make a single malformed `preferences`
  /// fragment silently reset the sync cadence and the collaboration pin, which
  /// is a far larger consequence than the fault that caused it.
  ///
  /// **A key the secret store could not provide is left as it was found.**
  /// The bootstrap already said so, so the read is not attempted: it would
  /// raise the same "no key" condition and then mislabel it `keyPending`.
  Future<void> hydrate() async {
    if (storageState == WebworkSettingsStorageState.keyUnavailable) return;
    final TomKdbxSettingsStore store;
    try {
      // No `container.hasKey` guard: `load` raises the same
      // [TomKeyRequiredException] when no key is configured, so a guard
      // here would be a second exit for one condition — and the silent one.
      store = await container.load();
    } on TomKeyRequiredException catch (error) {
      if (!container.hasKey) {
        // Not locked: there is no key to refuse. The §1.4 bootstrap mints one
        // at start-up and reports a store that could not, so this is a
        // settings object built without a bootstrap whose caller has not
        // registered a key yet.
        storageState = WebworkSettingsStorageState.keyPending;
        return;
      }
      storageState = WebworkSettingsStorageState.locked;
      // The D3 §1.4 case this whole arrangement exists to survive: a wiped or
      // migrated keychain makes the bootstrap re-mint a secret under the same
      // handle, after which the existing container no longer opens. Nothing is
      // destroyed — `_persist` fails closed too — but every group reverts to
      // its default, and a settings *reset* looks exactly like this. So it is
      // said out loud, because the recoverable case is the one where doing
      // nothing is right.
      _report(TomDiagnosticNotice(
        operation: 'settings.container.locked',
        fields: {'locator': container.locator, 'reason': error.reason},
        message: 'Your settings could not be opened — this device\'s settings '
            'key no longer matches the file, so Webwork is running on its '
            'defaults. Your documents are unaffected: they have their own keys.',
      ));
      return;
    } on TomKdbxSettingsVersionException catch (error) {
      // D3 §7.2: a newer major layout is refused with both versions named.
      // Unreadable rather than locked — the key is fine, the format is not
      // this build's — and fail-closed like every unreadable state, so the
      // newer build's settings are never overwritten by this one's defaults.
      storageState = WebworkSettingsStorageState.unreadable;
      _report(TomDiagnosticNotice(
        operation: 'settings.container.newer-version',
        fields: {
          'locator': container.locator,
          'found': error.found,
          'supported': error.supported,
        },
        message: '${error.message} Webwork is running on its defaults and '
            'will not change that file. Your documents are unaffected.',
      ));
      return;
    } on TomStorageException catch (error) {
      storageState = WebworkSettingsStorageState.unreadable;
      // Surfaced as well as logged, although only the locked case was asked
      // for: the two are indistinguishable from the user's seat — every
      // setting has reverted — and the one thing a person needs to know is the
      // same in both, that no document is involved.
      _report(TomDiagnosticNotice(
        operation: 'settings.container.unreadable',
        fields: {'locator': container.locator, 'reason': '${error.runtimeType}'},
        message: 'Your settings could not be read from this device, so Webwork '
            'is running on its defaults. Your documents are unaffected.',
      ));
      return;
    }
    storageState = WebworkSettingsStorageState.writable;
    sync = _group('sync', () => store.syncSettings, WebworkSyncSettings.defaults);
    collaboration = _group('collaboration', () => store.collaborationSettings,
        WebworkCollaborationSettings());
    identity =
        _group('identity', () => store.identity, TomIdentity.unknown);
    preferences = _group('preferences', () => store.roamingPreferences,
        WebworkRoamingPreferences.defaults);
    ai = _group('ai', () => store.aiSettings, WebworkAiSettings.defaults);
    agentTools = _group('agentTools', () => store.agentToolSettings,
        WebworkAgentToolSettings.defaults);
    scripting = _group('scripting', () => store.scriptingSettings,
        ScriptingPermissionSet.empty);
    locations = _group('locations', () => store.locationStore.locations,
        const <TomStorageLocation>[]);
  }

  /// Findings this settings layer made that a person should be told about
  /// once, in the order they were made.
  ///
  /// Drained by the composition root into `WebworkAppState.reportNotice`, which
  /// is the shell's one-permanent-widget route. Held rather than pushed,
  /// because hydration runs before the first frame: a notice that went straight
  /// to a messenger would go to one that does not exist yet.
  List<TomDiagnosticNotice> get notices => List.unmodifiable(_notices);
  final List<TomDiagnosticNotice> _notices = [];

  /// Returns the pending notices and empties the queue.
  List<TomDiagnosticNotice> takeNotices() {
    if (_notices.isEmpty) return const [];
    final taken = List<TomDiagnosticNotice>.unmodifiable(_notices);
    _notices.clear();
    return taken;
  }

  /// Logs a finding and keeps its sentence for the shell.
  ///
  /// Both halves from one object, so the field map that reaches D3 §7 and the
  /// sentence that reaches the user cannot drift apart.
  void _report(TomDiagnosticNotice notice) {
    diagnostics.log(notice.event);
    _notices.add(notice);
  }

  /// Records a refused write. No notice: the caller already returns `false`,
  /// and the panel that asked for the write is what tells the user.
  void _log(String operation, String action, String reason) {
    diagnostics.log(TomDiagnosticEvent(
      operation: operation,
      level: TomDiagnosticLevel.warn,
      fields: {
        'locator': container.locator,
        'action': action,
        'reason': reason,
      },
    ));
  }

  /// Reads one D3 §1.2 group, falling back to [fallback] when it cannot be
  /// parsed.
  ///
  /// Only the groups read here reach this path, and none of them holds a secret
  /// — `tokens` and `keys` are entry-based consumers, not fragments — so the
  /// parse message is safe to carry as a field (D3 §7.1 redaction).
  T _group<T>(String name, T Function() read, T fallback) {
    try {
      return read();
    } on WebworkFormatException catch (error) {
      diagnostics.log(TomDiagnosticEvent(
        operation: 'settings.group.unreadable',
        level: TomDiagnosticLevel.warn,
        fields: {'group': name, 'reason': error.message},
      ));
      return fallback;
    }
  }

  /// Writes the D3 §1.2 `sync` group.
  ///
  /// Returns whether it landed. A false is not an error the caller must handle
  /// — the loop has already adopted the value (see
  /// `WebworkSyncController.applySettings`) — it is what the panel reports.
  Future<bool> persistSync(WebworkSyncSettings settings) async {
    sync = settings;
    return _persist(
        'Update sync settings', (store) => store.syncSettings = settings);
  }

  /// Writes the D3 §1.2 `collaboration` group.
  ///
  /// Called by the D11 §5 migration once the copy has landed, and it is the
  /// half of the switch that makes it outlast the session: the store factory
  /// resolves a folder's backend from this pin, so a migration that copied but
  /// did not pin would come back on the old backend at next launch — and read
  /// a store the operator may since have retired.
  ///
  /// Returns whether it landed, for the same reason [persistSync] does: before
  /// a P8 key exists there is nowhere to write it (D3 §1.3 forbids a plaintext
  /// copy), and the migration panel reports that rather than pretending. The
  /// in-memory value is updated either way, so the running session stays on the
  /// backend that now holds the annotations.
  Future<bool> persistCollaboration(WebworkCollaborationSettings settings) async {
    collaboration = settings;
    return _persist('Update collaboration settings',
        (store) => store.collaborationSettings = settings);
  }

  /// Registers a D3 §1.2 `locations` entry.
  ///
  /// Applied before it is written and kept either way, the rule every group
  /// here follows: a location the user just opened is offered for the rest of
  /// the session whether or not there was anywhere to remember it.
  @override
  Future<bool> register(TomStorageLocation location) async {
    locations = [
      for (final held in locations)
        if (held.locator != location.locator) held,
      location,
    ];
    return _persist('Register a storage location',
        (store) => store.locationStore.put(location));
  }

  /// Forgets a D3 §1.2 `locations` entry.
  ///
  /// Touches nothing stored *at* the location: the group is a list of places
  /// the shell offers, not a list of places the user is allowed to open.
  @override
  Future<bool> forget(String locator) async {
    locations = [
      for (final held in locations)
        if (held.locator != locator) held,
    ];
    return _persist('Forget a storage location',
        (store) => store.locationStore.remove(locator));
  }

  /// Writes the D35 §10 `agentTools` group — the master switch, the default
  /// scope, the budgets and the audit retention;
  /// consent is never stored (§5.2).
  Future<bool> persistAgentTools(WebworkAgentToolSettings settings) async {
    agentTools = settings;
    return _persist(
      'Update agent tool settings',
      (store) => store.agentToolSettings = settings,
    );
  }

  /// Writes the D3 §1.2 `scripting` group — the D32 §4.3.2 ceiling every run
  /// resolves against. It only ever withholds: the set is reduced against the
  /// built-in defaults before it reaches here, so nothing stored can raise a
  /// profile above them.
  Future<bool> persistScripting(ScriptingPermissionSet settings) async {
    scripting = settings;
    return _persist(
      'Update scripting settings',
      (store) => store.scriptingSettings = settings,
    );
  }

  /// Writes the D3 §1.2 `ai` group.
  ///
  /// Returns whether it landed, for the reason [persistSync] does. The pin is
  /// worth keeping even when the editor it names is closed — a user configures
  /// settings and starts VS Code in whichever order suits them — so nothing
  /// here checks that the workspace is currently answering.
  Future<bool> persistAi(WebworkAiSettings settings) async {
    ai = settings;
    return _persist('Update AI settings', (store) => store.aiSettings = settings);
  }

  /// Writes the D3 §1.2 `identity` group.
  Future<bool> persistIdentity(TomIdentity value) async {
    identity = value;
    return _persist('Update identity', (store) => store.identity = value);
  }

  /// Writes the D3 §1.2 roaming `preferences` group.
  Future<bool> persistPreferences(WebworkRoamingPreferences value) async {
    preferences = value;
    return _persist('Update preferences', (store) {
      store.roamingPreferences = value;
    });
  }

  /// Records [token] in the D3 §1.2 `tokens` group; answers whether it landed.
  ///
  /// A KDBX entry per host, its secret a protected value — the reason tokens
  /// live in the encrypted container and nowhere else (D3 §1.3).
  Future<bool> persistToken(TomToken token) => _persist(
        'Store an access token for ${token.host}',
        (store) => store.tokenStore.put(token),
      );

  /// Removes the `tokens` entry for [host]; answers whether that landed.
  Future<bool> revokeToken(String host) => _persist(
        'Revoke the access token for $host',
        (store) => store.tokenStore.remove(host),
      );

  /// The `tokens` group's hosts and accounts — never a secret — or nothing
  /// when the container cannot be read.
  Future<List<TomTokenListing>> tokenListings() async {
    try {
      final store = container.store ?? await container.load();
      return TomKdbxTokenStore(store).listings;
    } on TomKeyRequiredException {
      return const [];
    } on TomStorageException {
      return const [];
    }
  }

  /// Applies [write] to the open container and commits it.
  ///
  /// Returns whether it landed, which is a report rather than an error: the
  /// in-memory value is already updated, so the running session honours the
  /// change either way. Before a P8 key exists there is nowhere to write it at
  /// all (§1.3 forbids a plaintext copy), and the settings panel says so rather
  /// than pretending the edit was saved.
  ///
  /// **Writes are serialized.** Each one is a whole-file commit of the
  /// container, and two in flight at once race each other's revision: the
  /// second save finds the file changed underneath it and is refused, so a
  /// setting the user just chose would be reported unsaved because some other
  /// group — a location registered on open, a key remembered by the prompt —
  /// happened to commit at the same moment. Queued, each write applies to the
  /// container the previous one left.
  Future<bool> _persist(
    String message,
    void Function(TomKdbxSettingsStore store) write,
  ) {
    final result = _writes.then((_) => _persistNow(message, write));
    _writes = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  /// The tail of the write queue [_persist] appends to.
  Future<void> _writes = Future<void>.value();

  Future<bool> _persistNow(
    String message,
    void Function(TomKdbxSettingsStore store) write,
  ) async {
    try {
      // No `container.hasKey` guard, for the reason [hydrate] has none: `load`
      // raises the same exception, so the guard was the one exit that reported
      // nothing.
      write(container.store ?? await container.load());
      await container.save(message: message);
      return true;
    } on TomKeyRequiredException catch (error) {
      // Fails **closed**: nothing is written, so a container this device cannot
      // open is never replaced by one holding only what this session changed.
      // The caller reports the refusal to the user; this is the record a
      // support reader needs, since "my setting did not stick" arrives long
      // after the snack bar has gone.
      _log('settings.write.locked', message, error.reason);
      return false;
    } on TomStorageException catch (error) {
      _log('settings.write.unreadable', message, '${error.runtimeType}');
      return false;
    }
  }

  /// The credential for [host], read from the container's `tokens` group.
  ///
  /// Never cached, unlike [sync] and [collaboration]: those are read on the
  /// sync clock and a stale copy costs a late cadence change, whereas a token
  /// is read once per backend authentication and a stale copy is a session
  /// that keeps using a credential the user just revoked.
  ///
  /// Null — never an exception — when the container is unreadable. The caller
  /// is a backend that is about to raise its own, better-placed
  /// [TomTokenRequiredException]; a second exception here would only
  /// obscure it.
  Future<TomToken?> tokenFor(String host) async {
    try {
      // No `container.hasKey` guard, for the reason [hydrate] has none. Unlogged,
      // unlike the other two paths: this is called once per backend
      // authentication rather than once per launch, and the caller's own
      // exception is the better-placed report.
      final store = container.store ?? await container.load();
      return await TomKdbxTokenStore(store).tokenFor(host);
    } on TomKeyRequiredException {
      return null;
    } on TomStorageException {
      return null;
    }
  }
}

/// The app's [TomTokenSource], deferring to the settings container once it
/// has been hydrated.
///
/// Indirect through a callback because the container is built asynchronously
/// while the storage backends are registered synchronously in `initState` —
/// and the backends need a token source at *construction*, not at first use.
/// Resolving the settings lazily is what lets the two live on different
/// clocks; the alternative is a `FutureBuilder` gate over the whole shell for
/// the benefit of a credential most sessions never ask for.
///
/// A null settings object answers null, which every consumer already treats as
/// "no credential configured" — the same answer a container with no `tokens`
/// entry gives.
class WebworkAppTokenSource extends TomTokenSource
    implements TomTokenKeeper {
  final WebworkAppSettings? Function() _settings;

  /// Tokens entered this session, consulted before the settings container.
  ///
  /// Ahead of it on purpose: a token the user has just typed — after the one
  /// on file was refused, typically — is the one they mean, and it must work
  /// whether or not the container could take it (a locked container cannot).
  ///
  /// [session] names the source when a caller already holds one — the browser
  /// root keeps a test's tokens there — and a fresh one is made otherwise.
  final TomInMemoryTokenSource _session;

  /// Whether a token stored now outlives the session; null means always, the
  /// desktop's answer. The browser root answers by whether its settings are
  /// unlocked, which can change during the session.
  final bool Function()? _keepsBeyondSession;

  WebworkAppTokenSource(
    this._settings, {
    TomInMemoryTokenSource? session,
    bool Function()? keepsBeyondSession,
  }) : _session = session ?? TomInMemoryTokenSource(),
       _keepsBeyondSession = keepsBeyondSession;

  @override
  Future<TomToken?> tokenFor(String host) async =>
      await _session.tokenFor(host) ?? await _settings()?.tokenFor(host);

  /// A desktop has a settings container; a token is kept beyond the session
  /// whenever the container can be written.
  @override
  bool get keepsBeyondSession => _keepsBeyondSession?.call() ?? true;

  /// The hosts held this session and in the container, once each; the
  /// session's account wins, for the reason [tokenFor] consults it first.
  @override
  Future<List<TomTokenListing>> listTokens() async {
    final byHost = <String, TomTokenListing>{
      for (final listing in await _settings()?.tokenListings() ??
          const <TomTokenListing>[])
        listing.host: listing,
      for (final listing in _session.listings) listing.host: listing,
    };
    return byHost.values.toList()..sort((a, b) => a.host.compareTo(b.host));
  }

  /// Keeps [token] for this session and records it in the container;
  /// answers whether it was recorded. The shell's token prompt and the
  /// Settings area's Tokens section call this.
  @override
  Future<bool> storeToken(TomToken token) async {
    _session.put(token);
    return await _settings()?.persistToken(token) ?? false;
  }

  /// Keeps [token] for this session **only** — never written to the
  /// container. The root calls this with a credential it was launched with
  /// ([webworkGitHubSessionTokenEnvVar], woneqrb8): the environment
  /// is the user's to manage, and a token that arrived through it is not one
  /// the user asked to have remembered. It is consulted before the container,
  /// like a typed one, and [revokeToken] forgets it the same way.
  void holdForSession(TomToken token) => _session.put(token);

  /// Forgets [host]'s token in the session and the container, so the next
  /// request asks for one; answers whether the container's copy went.
  @override
  Future<bool> revokeToken(String host) async {
    _session.remove(host);
    return await _settings()?.revokeToken(host) ?? false;
  }
}

/// A `keys` group whose every write is committed to the container it lives in.
///
/// Reads go straight through; a write lands in the KDBX entries first and is
/// then committed, so the key a prompt was told to remember is on disk when the
/// prompt returns. The commit's answer is not surfaced: the key is registered
/// for the session either way, and a refused write is logged by the container.
class _CommittingKeyStore implements TomKeyStore {
  _CommittingKeyStore(this._inner, this._commit);

  final TomKeyStore _inner;
  final Future<bool> Function(String message) _commit;

  @override
  Future<TomKeyMaterial?> loadDefaultKey() => _inner.loadDefaultKey();

  @override
  Future<TomKeyMaterial?> loadCollaborationDefaultKey() =>
      _inner.loadCollaborationDefaultKey();

  @override
  Future<Map<String, TomKeyMaterial>> loadOverrides() =>
      _inner.loadOverrides();

  @override
  Future<void> saveDefaultKey(TomKeyMaterial? material) async {
    await _inner.saveDefaultKey(material);
    await _commit('Update the default document key');
  }

  @override
  Future<void> saveCollaborationDefaultKey(TomKeyMaterial? material) async {
    await _inner.saveCollaborationDefaultKey(material);
    await _commit('Update the default collaboration key');
  }

  @override
  Future<void> saveOverride(String locator, TomKeyMaterial material) async {
    await _inner.saveOverride(locator, material);
    await _commit('Remember the key for a document');
  }

  @override
  Future<void> removeOverride(String locator) async {
    await _inner.removeOverride(locator);
    await _commit('Forget the key for a document');
  }
}
