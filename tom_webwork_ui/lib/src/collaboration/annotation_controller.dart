/// The shell's D11 collaboration-store registry: one store per **folder**,
/// refcounted by the documents that need it.
///
/// This controller exists because of a single mismatch. D11 §1.1 scopes a
/// collaboration store to a folder — every document beside each other shares
/// one collaboration file, one issue cache, one merge state — while the shell
/// opens and closes *documents*. Nothing else the shell holds has that shape:
/// search, sync, the tree and the key flow are all per document, so the
/// per-document map that serves them would be exactly wrong here. Two documents
/// in one repository holding two stores would each cache half the annotations,
/// and a comment added through one would be invisible in the other.
///
/// It is also the only object in the shell that genuinely needs **disposing**
/// (D11 §3: a broadcast controller, and an HTTP client on the GitHub backend).
/// Refcounting is therefore correctness, not economy — releasing on the first
/// document's close would tear the store out from under the second.
///
/// Like `WebworkSyncController.persistSettings`, the store *construction* is a
/// callback rather than something this class does itself. The three backends
/// take three unrelated transports (a `TomBundleMedium`, a `TomStorage` plus a
/// `TomKdbxKeyProvider`, a `GitHubApiClient`), and two of them sit behind
/// non-default `tom_webwork_core` entry points (seam S26). A shell that
/// constructed them would drag the KDBX layer and an HTTP stack into every build,
/// including the web one that cannot link them — so which backends exist stays
/// a composition-root decision, exactly as `WebworkLifecycleController.backends`
/// does for storage.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../sync/sync_controller.dart';

/// Builds the store for [scope] on [backend].
///
/// May throw [WebworkAnnotationBackendUnavailable] — a composition root that
/// has no GitHub token configured is in exactly the position D11 §5 describes,
/// and must say so rather than hand back a sidecar.
///
/// [FutureOr] because the sidecar backend's §4.2 *form* choice is a storage
/// read: whether the folder already holds an encrypted or a plaintext
/// collaboration file cannot be known without asking. A synchronous signature
/// would force the composition root to guess the form and then discover it was
/// wrong on the first flush — which is a new file beside the real one, not an
/// error message.
///
/// [form] is the D11 §4.2 container form the settings ask for in this
/// folder, or null when they ask for none. It is handed over, as [backend]
/// is, and a factory reads no settings of its own: the D3 §1.2
/// `collaboration` group has one reader, the controller. A factory that read
/// the group by a route of its own could be bound to a different object than
/// the controller, and a form preference that does not reach the chooser
/// does not fail. It writes a second collaboration file beside the first.
typedef WebworkAnnotationStoreFactory
    = FutureOr<WebworkAnnotationStoreResult> Function(
  WebworkAnnotationScope scope,
  WebworkAnnotationBackend backend,
  WebworkCollaborationForm? form,
);

/// Builds the D28 §9 sync unit for a folder's collaboration container, or
/// returns null when this build cannot sync it (woneprpc65).
///
/// A composition-root decision for the same S26 reason the store factory is:
/// the encrypted codec lives behind `tom_webwork_kdbx.dart`, which the shell
/// may not name, and which storage backends exist is this root's answer too. A
/// browser build binds none — it has no folder to put a sidecar in.
///
/// Called only for a folder whose backend *has* a collaboration container. An
/// issue-backed folder registers no unit at all: GitHub Issues are not a CAS
/// object and have no head, so there is nothing for the loop to compare.
typedef WebworkCollaborationSyncUnitFactory = TomSyncUnit? Function(
  WebworkAnnotationScope scope,
  WebworkAnnotationStore store,
  WebworkCollaborationForm form,
);

/// A store, plus whatever building it turned up (D11 §4.1).
///
/// The store alone is not the whole answer. Deciding which container form a
/// folder holds means *looking at the folder*, and looking can find something
/// worth saying — the §4.1 both-present case, where a folder holds an encrypted
/// and a plaintext collaboration file, the encrypted one wins and the plaintext
/// one is silently ignored. That is a diagnostic the factory computes and
/// nothing else can: re-deriving it would mean a second reader of the same
/// folder, and a second reader is a second answer.
///
/// [warnings] are D3 §7.1 warnings, not errors: the store *opened*. They are
/// shown once and consumed, not raised on every rebuild — a user who is told
/// the same thing at every frame stops reading it.
@immutable
class WebworkAnnotationStoreResult {
  final WebworkAnnotationStore store;

  /// What the folder's collaboration file turned out to be (D11 §4.1/§4.2), or
  /// null for a backend that has none — the GitHub-Issues one.
  ///
  /// Carried rather than re-derived because the §4.2 form is the axis the
  /// conversion action moves along, and the controller has no other way to
  /// learn it: naming a concrete store to ask it would cross seam D11-5, and
  /// reading the folder again would be a second reader of the one thing §4.1
  /// says has a single answer.
  final WebworkCollaborationChoice? container;

  /// Findings from building this store — each one a sentence to show and a
  /// payload to log (D3 §7.1).
  final List<TomDiagnosticNotice> warnings;

  WebworkAnnotationStoreResult(
    this.store, {
    this.container,
    List<TomDiagnosticNotice> warnings = const [],
  }) : warnings = List.unmodifiable(warnings);

  @override
  String toString() => 'WebworkAnnotationStoreResult(${store.scope.folder}, '
      '${container?.form.name ?? 'no container'}, '
      '${warnings.length} warning(s))';
}

/// One thing worth telling the user about a folder whose store *did* open.
///
/// Distinct from [WebworkAnnotationError] because the outcome differs: an
/// error means the folder has no store and the annotations are unreachable,
/// which is a dialog; a notice means the folder is working and something about
/// it is ignored, which is a snack bar. Collapsing the two would either block
/// on a warning or bury a failure.
@immutable
class WebworkAnnotationNotice {
  final WebworkAnnotationScope scope;

  /// The finding, both halves of it.
  final TomDiagnosticNotice finding;

  const WebworkAnnotationNotice({required this.scope, required this.finding});

  /// What to show. The log half went to the sink when the finding arrived, not
  /// when it was displayed — which is what makes the record outlive the
  /// snack bar.
  String get message => finding.message;

  @override
  bool operator ==(Object other) =>
      other is WebworkAnnotationNotice &&
      other.scope == scope &&
      other.finding == finding;

  @override
  int get hashCode => Object.hash(scope, finding);

  @override
  String toString() => 'WebworkAnnotationNotice(${scope.folder}: $message)';
}

/// Converts [scope]'s collaboration file to the other container form
/// (D11 §4.2), returning the form it ends up in.
///
/// A callback for the reason [WebworkAnnotationStoreFactory] is one: the
/// conversion is implemented over the KDBX layer (`tom_kdbx_store`), behind a non-default
/// `tom_webwork_core` entry point that seam S26 forbids this package to name.
/// It is also a genuine deployment decision — the browser root has no KDBX at
/// all, so it supplies none, and the action is simply not offered there rather
/// than being offered and then failing.
///
/// May raise [TomKeyRequiredException] when the target form needs a key
/// nothing has supplied yet; the caller runs it inside the P8 key flow.
typedef WebworkCollaborationConverter = Future<WebworkCollaborationForm>
    Function(WebworkAnnotationScope scope, WebworkCollaborationForm target);

/// What a completed §4.2 conversion did.
///
/// Reported rather than returned as a bare form because the interesting part is
/// what is *no longer there*: the source file was removed, which is the one
/// thing about this action a user cannot undo by running it again.
@immutable
class WebworkCollaborationFormChange {
  final WebworkAnnotationScope scope;
  final WebworkCollaborationForm from;
  final WebworkCollaborationForm to;

  const WebworkCollaborationFormChange({
    required this.scope,
    required this.from,
    required this.to,
  });

  @override
  String toString() =>
      'WebworkCollaborationFormChange(${scope.folder}: ${from.name} -> '
      '${to.name})';
}

/// A folder whose store could not be opened (D11 §5 / §4).
///
/// Held as a list rather than thrown onward because opening a document must not
/// fail just because its folder's annotations are unreachable: the document is
/// readable, the annotations are not, and those are different facts. The shell
/// raises one dialog per entry and [WebworkAnnotationController.dismiss]es it.
@immutable
class WebworkAnnotationError {
  final WebworkAnnotationScope scope;
  final Object error;
  final StackTrace stackTrace;

  const WebworkAnnotationError({
    required this.scope,
    required this.error,
    required this.stackTrace,
  });

  @override
  String toString() => 'WebworkAnnotationError(${scope.folder}: $error)';
}

/// A backend that still holds annotations for a folder it no longer serves
/// (woneprpc75).
///
/// §5 makes retirement a deliberate, unhurried second act, and the handle that
/// performs it — [WebworkBackendMigration] — lives in an in-memory map. Close
/// the app between the report and the verdict and the handle is gone: the pin
/// says the folder is on the target, the source still holds a full copy, and no
/// surface anywhere can retire it. Nothing is lost, because an un-retired
/// source is inert — which is what makes this quietly worse than a data bug.
/// The operator is told to take their time verifying, and taking their time is
/// exactly what removes the button; the most cautious user is the one who gets
/// stranded. The way back was to migrate BACK and forward again, purely to
/// re-mint a handle.
///
/// So the offer is rebuilt from **durable state** instead. This is deliberately
/// *not* a [WebworkBackendMigration]: there is no copy to report on, and the
/// surface must say what it actually knows rather than reprint counts from a
/// migration nobody can re-verify.
///
/// **What it knows is [sectionIds]**, established by loading the backend and
/// listing the sections it still stores for — without fetching a single
/// comment thread, which on the Issues backend would cost one request per
/// section to answer a question that is already answered. So the number means
/// "this backend is still the home of these sections' annotations", not "this
/// many annotations exist".
class WebworkOrphanedSource {
  final WebworkAnnotationScope scope;

  /// The backend still holding the folder's annotations.
  final WebworkAnnotationBackend backend;

  /// The sections it still stores for, at probe time.
  final Set<String> sectionIds;

  final Future<void> Function(WebworkOrphanedSource) _retire;
  bool _retired = false;

  WebworkOrphanedSource._({
    required this.scope,
    required this.backend,
    required Set<String> sectionIds,
    required Future<void> Function(WebworkOrphanedSource) retire,
  })  : sectionIds = Set.unmodifiable(sectionIds),
        _retire = retire;

  /// How many sections it still stores for.
  int get sections => sectionIds.length;

  /// The sections it holds that [held] — the folder's open documents'
  /// sections — does not, or an empty set when the D11 §5 extent rule does
  /// not apply: only a GitHub Issues store holds more than its folder.
  Set<String> unheldBy(Set<String> held) =>
      backend == WebworkAnnotationBackend.githubIssues
          ? sectionIds.difference(held)
          : const {};

  /// True once this source has been retired.
  @visibleForTesting
  bool get isRetired => _retired;

  /// Retire it — the same observable as the §5 second act: a freshly
  /// constructed store on this backend afterwards loads **zero** buckets, and
  /// no annotation content is destroyed.
  ///
  /// Settled after the act for the reason [WebworkBackendMigration.retireSource]
  /// is: a retirement the transport refused has not happened, and must stay
  /// retryable (woneprpc74).
  ///
  /// [heldSections] bounds it the way it bounds that method: an Issues store
  /// holds its whole repository, so one holding a section no open document of
  /// the folder holds is refused with [WebworkMigrationExtentRefused] (D11 §5).
  Future<void> retireSource({required Set<String> heldSections}) async {
    if (_retired) return;
    webworkCheckRetirementExtent(
      scope: scope,
      backend: backend,
      carried: sectionIds,
      held: heldSections,
    );
    await _retire(this);
    _retired = true;
  }

  @override
  String toString() => 'WebworkOrphanedSource(${scope.folder}: '
      '${backend.wire} still holds $sections section(s))';
}

/// What asking a folder's non-serving backends turned up (woneprpc75).
///
/// [unreachable] is the half that makes the answer honest. A probe that could
/// not ask — GitHub unreachable, a P8 key missing — must not read as "nothing
/// found", which is the shape of every silent pass: the surface would quietly
/// stop offering a retirement that is still owed.
class WebworkSourceProbe {
  /// Backends that still hold annotations for the folder.
  final List<WebworkOrphanedSource> orphans;

  /// Backends the probe could not ask, and why.
  final Map<WebworkAnnotationBackend, Object> unreachable;

  WebworkSourceProbe._({
    required List<WebworkOrphanedSource> orphans,
    required Map<WebworkAnnotationBackend, Object> unreachable,
  })  : orphans = List.unmodifiable(orphans),
        unreachable = Map.unmodifiable(unreachable);

  /// Whether this probe established anything at all.
  ///
  /// False when every backend it wanted to ask refused, which is a different
  /// answer from "there is nothing there" and has to stay so.
  bool get isConclusive => unreachable.isEmpty;

  @override
  String toString() => 'WebworkSourceProbe(${orphans.length} orphan(s), '
      '${unreachable.length} unreachable)';
}

/// A copy that has happened and a source that has not yet been judged (D11 §5).
///
/// §5 splits a backend switch into two acts on purpose: the copy is **reported**,
/// and retiring the source is **separate**, because the report is what makes the
/// retirement verifiable. So there has to be a gap the operator reads across —
/// and this object is that gap, held by the controller so that a rebuild, a pane
/// move or a closed dialog cannot lose the handle and strand a source nobody can
/// retire any more.
///
/// The folder has **already switched** by the time this exists. That is forced:
/// annotations are live, and anything written into the gap has to land in the
/// backend the folder is moving *to*. Swapping at retirement instead would make
/// the interval a trap — the longer the operator verified, the more writes it
/// would swallow.
///
/// The un-retired source is inert in the meantime, because the backend a folder
/// resolves to comes from the §5 settings pin and not from §4.1 discovery.
/// Nothing reads it; that is what makes [abandon] safe and retirement unhurried.
class WebworkBackendMigration {
  final WebworkAnnotationScope scope;
  final WebworkAnnotationBackend from;
  final WebworkAnnotationBackend to;
  final WebworkAnnotationMigrationReport report;

  /// Whether the §5 backend pin reached the settings container.
  ///
  /// A plain `bool`, not `bool?`, although there are two ways to fail: there was
  /// no settings binding at all, or the write was refused. The two differ in
  /// cause and not at all in consequence — either way the folder opens on the
  /// old backend after a restart — and it is the consequence the panel has to
  /// warn about. Two names for one warning is noise.
  final bool pinPersisted;

  final WebworkAnnotationStore _source;
  final Future<void> Function(WebworkBackendMigration) _settle;
  bool _settled = false;

  WebworkBackendMigration._({
    required this.scope,
    required this.from,
    required this.to,
    required this.report,
    required this.pinPersisted,
    required WebworkAnnotationStore source,
    required Future<void> Function(WebworkBackendMigration) settle,
  })  : _source = source,
        _settle = settle;

  /// True once the source has been retired or abandoned.
  @visibleForTesting
  bool get isSettled => _settled;

  /// The second act: retire the source (D11 §5).
  ///
  /// Idempotent, because the panel's confirmation and a stale rebuild can both
  /// reach it, and a second retirement of a spent store is not a second fact.
  ///
  /// **Settled after the retirement, not before** (woneprpc74). Marking it
  /// first made a *failed* retirement permanent: the flag said the verdict was
  /// taken, so every later attempt returned early and the source could never be
  /// retired — while the migration stayed in the registry, because the settle
  /// callback had not run either. A retirement is the one act §5 says cannot be
  /// re-run, and that is a statement about a retirement that HAPPENED; one the
  /// transport refused has not happened, and the surface now tells an operator
  /// they can try again, which has to be true.
  ///
  /// The window this opens — two concurrent callers both retiring — is not one
  /// the flag was closing anyway, since it was never held across the await, and
  /// every backend's retirement is idempotent in its own terms (a container
  /// already moved aside, entries already in the recycle bin, markers already
  /// neutralised).
  ///
  /// [heldSections] is the section ids the folder's **open** documents hold,
  /// which the host's app state knows and this controller does not. A copy
  /// out of GitHub Issues that carried a section outside it is refused with
  /// [WebworkMigrationExtentRefused] and stays unsettled, so the operator can
  /// open the folder's other documents and retire again, or abandon (D11 §5).
  Future<void> retireSource({required Set<String> heldSections}) async {
    if (_settled) return;
    await webworkRetireMigrationSource(
      source: _source,
      sourceBackend: from,
      report: report,
      heldSections: heldSections,
    );
    _settled = true;
    await _settle(this);
  }

  /// Leave the source alone and stop tracking the migration.
  ///
  /// Not a rollback — the folder stays on the new backend, because it has been
  /// serving it. What is abandoned is the *verdict*, which the operator can
  /// reach again by re-running the migration: the id-keyed skip makes a re-run
  /// report the overlap and change nothing.
  Future<void> abandon() async {
    if (_settled) return;
    _settled = true;
    await _settle(this);
  }
}

/// One [WebworkAnnotationStore] per folder, retained by document locator.
class WebworkAnnotationController extends ChangeNotifier {
  /// The D3 §1.2 `collaboration` group — read for its per-location backend
  /// preference (D11 §5). Replaced wholesale by [adoptSettings]; a controller
  /// never edits it, because the settings container is the shell's, not this
  /// controller's.
  WebworkCollaborationSettings settings;

  final WebworkAnnotationStoreFactory _factory;

  /// Builds the store for [scope] on [backend], in the form [settings] ask
  /// for. The one place the factory is called, so that both halves of the
  /// `collaboration` group reach it from the same object.
  FutureOr<WebworkAnnotationStoreResult> _createStore(
    WebworkAnnotationScope scope,
    WebworkAnnotationBackend backend,
  ) =>
      _factory(scope, backend, settings.formFor(scope.folder));

  final Map<WebworkAnnotationScope, _FolderEntry> _folders = {};

  /// Folders whose store is being built right now.
  ///
  /// Separate from [_folders] because a store only enters that map once it has
  /// loaded, and the window between the two is real: the factory may read
  /// storage to choose the §4.2 container form, and the GitHub backend loads
  /// over the network. A second `retain` in that window has to find *something*
  /// to join, or it will build a second store for the same folder.
  final Map<WebworkAnnotationScope, _Opening> _openings = {};

  /// Retain count per **document locator**, so two panes on one document
  /// balance independently (each pane retains, each close releases).
  final Map<String, int> _documents = {};

  final List<WebworkAnnotationError> _errors = [];

  final List<WebworkAnnotationNotice> _notices = [];

  /// Folders whose open already failed, so a later document in the same folder
  /// does not re-attempt it.
  ///
  /// Without this, restoring a workspace with ten documents in one unreachable
  /// repository raises ten identical dialogs — one folder failed, but the shell
  /// would report it once per document. Retrying is a *gesture*, not a side
  /// effect of opening another file: the entry is cleared when the settings
  /// change (the user acted on the cause) and when the last document in the
  /// folder closes (the next open is a fresh attempt).
  final Set<WebworkAnnotationScope> _failed = {};

  /// Who this installation is (D3 §1.2 `identity`) — the answer every
  /// annotation this shell writes is stamped with (D11 §1.2, §1.3).
  ///
  /// Held here rather than in the D3 `collaboration` settings group because it
  /// is not a preference about a *folder*: it is one fact about the person, and
  /// it roams between their devices. The default has to be truthful about
  /// knowing nothing rather than guess a plausible name, which is what
  /// [TomIdentity.unknown] is for.
  ///
  /// The **whole** identity and not just the id, because the group has two
  /// fields and they are not interchangeable — see [author].
  TomIdentity identity;

  /// The string stamped into an annotation envelope.
  ///
  /// The **stable id**, never the display name. D11 §1.2 calls `author` a "free
  /// string — a display name, or the GitHub login", and the second half is the
  /// one that settles it: the GitHub backend stamps `gh.user.login`, a stable
  /// handle, so stamping a renameable display name locally would make the same
  /// person two different authors depending on which backend a folder used.
  /// `TomIdentity` separates the two for exactly this reason — a rename
  /// must not orphan everything already written.
  String get author => identity.authorId;

  /// Writes the D3 §1.2 `collaboration` group back to the settings container,
  /// answering whether the write landed.
  ///
  /// This controller has exactly one reason to *edit* settings — [beginMigration]
  /// moves the §5 backend pin — and it is not optional bookkeeping. The pin is
  /// what `webworkResolveAnnotationBackend` reads, so a switch that does not write it
  /// is undone by the next launch, which would then re-resolve the folder to a
  /// backend whose store had just been retired. It reports whether the write
  /// landed because it legitimately may not (D3 §1.3 allows no plaintext
  /// settings copy, so before a P8 key exists there is nowhere to put one), and
  /// a switch that is live but will not survive a restart is a different promise
  /// from a saved one.
  final Future<bool> Function(WebworkCollaborationSettings settings)?
      persistSettings;

  /// Writes the D3 §1.2 `identity` group, answering whether the write landed.
  ///
  /// A second callback rather than a wider one, because the two groups are
  /// written for unrelated reasons and by unrelated gestures: the
  /// `collaboration` pin is moved by a completed §5 migration and never by a
  /// toggle, while the identity is edited by a person in the settings panel.
  /// One callback taking a union would make each caller state a group it is not
  /// touching.
  ///
  /// Reports whether it landed for the reason [persistSettings] does: D3 §1.3
  /// forbids a plaintext settings copy, so before a P8 key exists there is
  /// nowhere to put one, and an identity that is live but will not survive a
  /// restart is a different promise from a saved one.
  final Future<bool> Function(TomIdentity identity)? persistIdentity;

  /// Copies that have not yet been retired or abandoned, one per folder.
  final Map<WebworkAnnotationScope, WebworkBackendMigration> _migrations = {};

  /// The last [probeSources] result per folder (woneprpc75).
  ///
  /// Memoised because the probe is a **storage read** — on the Issues backend a
  /// paginated family-label walk — and the surface that reads it rebuilds
  /// whenever anything about the folder changes. Absent means "not asked yet",
  /// which is a third state the surface has to keep apart from "asked, nothing
  /// there": only one of them is worth offering a button for.
  final Map<WebworkAnnotationScope, WebworkSourceProbe> _probes = {};

  bool _disposed = false;

  /// Where D3 §7.1 findings are recorded.
  ///
  /// A const discard by default rather than a nullable field, for the reason
  /// core's own producers take one that way: a sink that may be absent grows a
  /// null check per call site and one of them is eventually missing. A build
  /// that logs nowhere behaves identically to one that logs, which is what
  /// makes forgetting to bind a sink a loss of records and never a change of
  /// behaviour.
  final TomDiagnostics diagnostics;

  final WebworkCollaborationConverter? _convert;

  /// The D28 loop, and the root's unit factory — together, or neither.
  ///
  /// Both are needed for a folder to sync and each is useless alone, so they
  /// are read as a pair at every use. Absent, the sidecar keeps the behaviour
  /// it had: its store persists its own container and converges only when this
  /// device happens to write.
  final WebworkSyncController? sync;
  final WebworkCollaborationSyncUnitFactory? _syncUnits;

  WebworkAnnotationController({
    required this.settings,
    required WebworkAnnotationStoreFactory createStore,
    WebworkCollaborationConverter? convertContainer,
    WebworkCollaborationSyncUnitFactory? syncUnits,
    this.sync,
    this.diagnostics = const TomNullDiagnostics(),
    this.persistSettings,
    this.persistIdentity,
    this.identity = TomIdentity.unknown,
  })  : _factory = createStore,
        _convert = convertContainer,
        _syncUnits = syncUnits;

  /// Puts [entry]'s collaboration container under the D28 §9 loop, if this
  /// build can (woneprpc65).
  ///
  /// The whole of the sidecar's membership, and the reason it is a method
  /// rather than three lines in `_open`: a folder's store is replaced by a §5
  /// migration and by a §4.2 conversion as well as created by an open, and a
  /// unit left pointing at a store nobody holds — or at the locator of a
  /// container that no longer exists — is worse than no unit. The locator is
  /// remembered on the entry so the untrack cannot be a second derivation of
  /// something that may since have changed form.
  ///
  /// A folder with no container (the Issues backend) has no CAS object and no
  /// head, so the loop has nothing to compare. It joins as a **retry**
  /// instead (woneprpd75): its D11 §7.3 queue is tried again on every tick
  /// that finds something in it, so an annotation written offline reaches the
  /// service once it can, with nobody having to ask.
  void _trackSync(WebworkAnnotationScope scope, _FolderEntry entry) {
    final loop = sync;
    final build = _syncUnits;
    final container = entry.container;
    if (loop != null && container == null) {
      final retry = _FolderRetry(this, scope, entry);
      if (loop.trackRetry(retry)) entry.retryKey = retry.key;
      return;
    }
    if (loop == null || build == null || container == null) return;
    final unit = build(scope, entry.store, container.form);
    if (unit == null) return;
    entry.syncLocator = unit.locator;
    // `trackUnit` disposes a unit it cannot or need not adopt, which releases
    // the store's container again — so a null engine here leaves the store
    // owning its own writes rather than stranded between the two.
    if (loop.trackUnit(unit) == null) entry.syncLocator = null;
  }

  /// Takes [entry]'s container off the loop. Safe for an entry that never
  /// joined it.
  Future<void> _untrackSync(_FolderEntry entry) async {
    final retry = entry.retryKey;
    if (retry != null) {
      entry.retryKey = null;
      sync?.untrackRetry(retry);
    }
    final locator = entry.syncLocator;
    if (locator == null) return;
    entry.syncLocator = null;
    await sync?.untrack(locator);
  }

  /// Folders that could not be opened, newest last. Never auto-cleared: a
  /// dialog the user has not seen must survive the next rebuild.
  List<WebworkAnnotationError> get errors => List.unmodifiable(_errors);

  /// Drops one reported error once its dialog has been acknowledged.
  void dismiss(WebworkAnnotationError error) {
    if (_errors.remove(error)) notifyListeners();
  }

  /// Warnings about folders that opened fine — the §4.1 both-present case and
  /// anything else a factory decided was worth passing on.
  ///
  /// Unlike [errors] these are *consumed*: the shell shows them once and
  /// [takeNotices] them, the way the D13 §8 AI notice is consumed on display.
  /// A warning re-raised on every rebuild is one a user learns to dismiss
  /// unread, which is worse than not showing it.
  List<WebworkAnnotationNotice> get notices => List.unmodifiable(_notices);

  /// Logs [findings] and queues them for display.
  ///
  /// The two destinations are filled at the **same** moment and emptied at
  /// different ones, which is the whole point: `takeNotices` empties the queue
  /// when the shell has shown them, and nothing ever empties the log. A finding
  /// recorded here therefore outlives the snack bar that showed it.
  void _record(
    WebworkAnnotationScope scope,
    List<TomDiagnosticNotice> findings, {
    bool display = true,
  }) {
    for (final finding in findings) {
      diagnostics.log(finding.event);
      if (display) {
        _notices.add(WebworkAnnotationNotice(scope: scope, finding: finding));
      }
    }
  }

  /// Reports an annotation write that was applied locally and could not be
  /// delivered (D11 §7.3).
  ///
  /// Public because both halves of one rule need it and they live in different
  /// places: the §8.1 panel performs the write, and `WebworkUndoStack`
  /// performs its reversal. Routing both here is what keeps a user from being
  /// told a comment could not be filed and not told the same of its undo.
  ///
  /// [scope] rather than a document locator, because a collaboration backend
  /// is a **folder's** and a failure to reach it is not one document's news.
  /// It **notifies**, unlike `_record`'s other callers. Those run inside a
  /// flow that notifies when it finishes; this one arrives from a gesture the
  /// controller knows nothing about, and the shell drains its notice queue on
  /// notification — so without this the report would be logged, queued, and
  /// shown at whatever unrelated moment happened to notify next.
  void reportDeliveryFailure(
    WebworkAnnotationScope scope,
    TomDiagnosticNotice finding,
  ) {
    _record(scope, [finding]);
    if (!_disposed) notifyListeners();
  }

  /// Hands the pending notices over and clears them.
  List<WebworkAnnotationNotice> takeNotices() {
    if (_notices.isEmpty) return const [];
    final taken = List<WebworkAnnotationNotice>.unmodifiable(_notices);
    _notices.clear();
    return taken;
  }

  /// The store serving [documentLocator], or null when the folder has none —
  /// either because nothing retained it or because opening it failed.
  ///
  /// Consumers take the [WebworkAnnotationStore] interface and never learn the
  /// backend behind it (D2 §4.2).
  WebworkAnnotationStore? storeFor(String documentLocator) =>
      _folders[WebworkAnnotationScope.forDocument(documentLocator)]?.store;

  /// The live store for [scope], if one is open.
  @visibleForTesting
  WebworkAnnotationStore? storeForScope(WebworkAnnotationScope scope) =>
      _folders[scope]?.store;

  /// Every open store, for the panels that aggregate across folders.
  Iterable<WebworkAnnotationStore> get stores =>
      _folders.values.map((entry) => entry.store);

  /// Opens (or shares) the store for [documentLocator]'s folder.
  ///
  /// Awaits the store's [WebworkAnnotationStore.load], so a caller that awaits
  /// this has annotations to render rather than an empty store that fills in
  /// later. A failure is recorded in [errors] and leaves no store behind — a
  /// store that never loaded would report empty buckets that are indexed as
  /// "this section has no annotations", which is a claim it cannot make.
  Future<void> retain(String documentLocator) async {
    _documents.update(documentLocator, (n) => n + 1, ifAbsent: () => 1);

    final scope = WebworkAnnotationScope.forDocument(documentLocator);
    final existing = _folders[scope];
    if (existing != null) {
      existing.holders++;
      return;
    }

    // A folder that already failed is not retried by opening another document
    // in it. The document still counts in `_documents`, so the release that
    // balances this retain is the one that clears the failure.
    if (_failed.contains(scope)) return;

    // An open in flight for the same folder is *joined*, never duplicated. Two
    // documents in one folder are routinely opened in the same tick — a
    // restored workspace does exactly that — and building a second store would
    // give each half the annotations and two merge ancestors for one file. The
    // holder is counted on the in-flight open rather than after it, so a close
    // that lands mid-open is not lost.
    final opening = _openings[scope];
    if (opening != null) {
      opening.holders++;
      await opening.future;
      return;
    }

    final open = _Opening();
    _openings[scope] = open;
    open.future = _open(scope, open);
    await open.future;
  }

  /// Resolves the backend, builds the store and loads it. Everything that can
  /// fail is in one place, so every failure ends the same way: an entry in
  /// [errors], no store in the map, and nothing left undisposed.
  Future<void> _open(WebworkAnnotationScope scope, _Opening open) async {
    try {
      final backend = webworkResolveAnnotationBackend(
        scope,
        configured: settings.backendFor(scope.folder),
      );
      final built = await _createStore(scope, backend);
      final store = built.store;
      _record(scope, built.warnings);
      try {
        await store.load();
      } catch (_) {
        // Disposed rather than kept: it holds a broadcast controller and, on
        // the GitHub backend, an HTTP client, and a store that never loaded
        // would report empty buckets — a claim it cannot make.
        await store.dispose();
        rethrow;
      }
      if (open.holders <= 0 || _disposed) {
        // Every document that wanted this folder closed again while it was
        // loading — or the controller itself was disposed under the load, a
        // Forge module deactivated with a document still opening (woneqrb1).
        // The store is correct and useless; dropping it here is what keeps
        // "the last document in a folder disposes exactly one store" true
        // even when the last close beats the first load.
        await store.dispose();
        return;
      }
      final entry = _FolderEntry(
        store: store,
        backend: backend,
        container: built.container,
      )
        ..holders = open.holders
        ..subscription = store.changes.listen((_) => notifyListeners());
      _folders[scope] = entry;
      _trackSync(scope, entry);
    } catch (error, stack) {
      _failed.add(scope);
      _errors.add(
        WebworkAnnotationError(scope: scope, error: error, stackTrace: stack),
      );
      // Logged as well as queued for its dialog, for the reason a notice is:
      // the dialog is dismissed and the fact is then gone from the process. The
      // payload is a locator and a reason — never a bucket, a token or a key —
      // which is D3 §7.1's rule stated as the shape of the map rather than as
      // care taken at the call site — and the failure enters it as its type
      // and what it says about itself structurally, never as its text.
      diagnostics.log(TomDiagnosticEvent(
        operation: 'collaboration.open.failed',
        level: TomDiagnosticLevel.error,
        fields: {
          'folder': scope.folder,
          // Structure only (D3 §7.1): the failure's text can quote the file
          // it failed on.
          ...tomFailureFields(error),
        },
      ));
    } finally {
      _openings.remove(scope);
      // A controller disposed under the open has nobody left to tell, and a
      // disposed `ChangeNotifier` refuses to be asked.
      if (!_disposed) notifyListeners();
    }
  }

  /// Releases one retain of [documentLocator], disposing the folder's store
  /// when the last document in that folder closes.
  Future<void> release(String documentLocator) async {
    final held = _documents[documentLocator];
    if (held == null) return; // Never retained — a close before an open.
    if (held > 1) {
      _documents[documentLocator] = held - 1;
    } else {
      _documents.remove(documentLocator);
    }

    final scope = WebworkAnnotationScope.forDocument(documentLocator);

    // A close that lands while the store is still loading decrements the
    // *opening*, not the folder — there is no folder entry yet. `_open` reads
    // the count when it finishes and disposes a store nobody is waiting for
    // any more, which is what keeps "the last close disposes exactly one
    // store" true even when the close beats the load.
    final opening = _openings[scope];
    if (opening != null) {
      opening.holders--;
      return;
    }

    // A failed folder has no entry to decrement, so its retry gate is cleared
    // by the *documents*: once the last one in the folder closes, the next open
    // is a fresh attempt rather than a repeat of a failure nobody re-triggered.
    if (_failed.contains(scope) && !_holdsFolder(scope)) {
      _failed.remove(scope);
    }

    final entry = _folders[scope];
    if (entry == null) return;
    entry.holders--;
    if (entry.holders > 0) return;

    _folders.remove(scope);
    // The memo describes which backends are NOT serving this folder, which is
    // a statement about a folder that is open. Kept across a close it would be
    // handed to the next open as an answer nobody asked for.
    _probes.remove(scope);
    await _untrackSync(entry);
    await entry.close();
    // A pending migration outlives neither the folder nor the session, and
    // closing a document is not a judgement about one — so it is **abandoned**,
    // never retired. The source keeps its annotations, the pin keeps pointing at
    // the target, and re-opening the folder gets the operator back to the same
    // decision with the same evidence.
    await _migrations[scope]?.abandon();
    notifyListeners();
  }

  /// Adopts [next] as this installation's identity and persists it.
  ///
  /// Returns whether the write landed; the value is adopted either way, because
  /// refusing to attribute the next annotation to a person who has just told us
  /// who they are would be a worse answer than an unsaved preference. Nothing
  /// already written is restamped — a rename is not a rewrite of history, which
  /// is the whole reason the id and the display name are separate fields.
  Future<bool> applyIdentity(TomIdentity next) async {
    identity = next;
    notifyListeners();
    final persist = persistIdentity;
    return persist == null ? false : await persist(next);
  }

  /// Adopts a new `collaboration` group **and writes it back** — what the
  /// settings panel's edit path does, where [adoptSettings] is what loading
  /// does.
  ///
  /// The split is the one `WebworkSyncController` makes and for the same
  /// reason: hydrating through the persisting path would author a settings
  /// revision on every launch, so a user who never opened the panel would
  /// still commit one — and on a shared location, a conflict — purely by
  /// starting the app.
  ///
  /// Applied before it is written. A pin is advisory and takes effect on the
  /// next open either way, so a failed write leaves a user whose preference is
  /// live and will not survive a restart, which [settingsPersisted] then says
  /// out loud.
  Future<bool> applySettings(WebworkCollaborationSettings next) async {
    adoptSettings(next);
    final stored = await _persistCollaboration();
    if (!_disposed) notifyListeners();
    return stored;
  }

  /// Writes the current [settings] through [persistSettings] and records the
  /// outcome.
  ///
  /// The one place the group is written, so `beginMigration`'s pin and a
  /// panel edit cannot disagree about whether the container took the last
  /// write. No binding at all counts as "refused": the two differ in cause and
  /// not at all in consequence — the preference is live and gone at restart.
  Future<bool> _persistCollaboration() async {
    final persist = persistSettings;
    final stored = persist == null ? false : await persist(settings);
    _settingsPersisted = stored;
    return stored;
  }

  bool? _settingsPersisted;

  /// Whether the last write of the `collaboration` group reached the settings
  /// container.
  ///
  /// Null until something has been written: "not yet asked" is not the same
  /// answer as "asked and refused", and only one of them is worth warning
  /// about.
  bool? get settingsPersisted => _settingsPersisted;

  /// Replaces the settings this controller selects with.
  ///
  /// Deliberately does **not** re-open the open folders: a backend change is a
  /// D11 §5 migration, which copies annotations and is reported, never a silent
  /// swap under a document that is already showing the other backend's data.
  void adoptSettings(WebworkCollaborationSettings next) {
    settings = next;
    // The user changed the thing the open failed on, so the next document in a
    // failed folder tries again. Clearing rather than re-opening keeps the §5
    // rule intact: a folder that is already serving a store is left alone.
    _failed.clear();
    notifyListeners();
  }

  /// True while any open document still lives in [scope].
  bool _holdsFolder(WebworkAnnotationScope scope) => _documents.keys
      .any((locator) => WebworkAnnotationScope.forDocument(locator) == scope);

  // ── D11 §5 backend switching ────────────────────────────────────────────

  /// The backend [scope] is being served by right now, or null if it is closed.
  ///
  /// The one place the active backend is *named*. Every other consumer takes the
  /// [WebworkAnnotationStore] interface and never learns which backend is behind
  /// it (D2 §4.2); the §5 switch is the sole surface that has to, because it is
  /// the surface that changes it.
  WebworkAnnotationBackend? backendOf(WebworkAnnotationScope scope) =>
      _folders[scope]?.backend;

  /// The backends [scope] could serve, in preference order.
  ///
  /// A property of the locator, so it is answerable for a folder that is not
  /// open — which is why it is not `null` alongside a null [backendOf].
  List<WebworkAnnotationBackend> backendsAvailableTo(
          WebworkAnnotationScope scope) =>
      webworkAvailableBackends(scope);

  /// The copy awaiting a verdict for [scope], if there is one.
  WebworkBackendMigration? pendingMigration(WebworkAnnotationScope scope) =>
      _migrations[scope];

  /// The last probe of [scope]'s non-serving backends, or null if none has run.
  ///
  /// Null is the "not asked" state and is deliberately not collapsed into an
  /// empty probe: a surface that could not tell them apart would say "nothing
  /// to retire" about a folder it has never looked at.
  WebworkSourceProbe? sourceProbe(WebworkAnnotationScope scope) =>
      _probes[scope];

  /// Ask every backend [scope] could serve, except the one serving it, whether
  /// it still holds annotations for the folder (woneprpc75).
  ///
  /// **Run on demand, not on every folder open.** On the Issues backend this is
  /// a paginated family-label walk, and an interrupted migration is rare while
  /// opening a document is not — so paying a repository walk per open, to
  /// discover nothing on almost every one of them, is the wrong trade. The one
  /// surface that offers retirement asks when it appears, and the answer is
  /// memoised for the session.
  ///
  /// Each probe **builds and disposes its own store**. Holding one open for as
  /// long as the offer stands would put a second live store on a folder that
  /// §5 says has exactly one, for a button that is usually never pressed; the
  /// retirement builds its own when the time comes.
  Future<WebworkSourceProbe> probeSources(WebworkAnnotationScope scope) async {
    final entry = _folders[scope];
    if (entry == null) {
      throw StateError(
        'Cannot look for retired sources in ${scope.folder}: no annotation '
        'store is open for it, so there is nothing to compare against.',
      );
    }
    final orphans = <WebworkOrphanedSource>[];
    final unreachable = <WebworkAnnotationBackend, Object>{};
    for (final backend in webworkAvailableBackends(scope)) {
      // Never the live one. Retiring the store the folder is being served by
      // is the one act this path must be unable to reach.
      if (backend == entry.backend) continue;
      try {
        final built = await _createStore(scope, backend);
        final store = built.store;
        try {
          await store.load();
          // `knownSections` and not a per-section read: on the Issues backend a
          // bucket's comments arrive only with `loadSection`, so counting
          // annotations would cost a request per section to refine a number
          // nobody acts on. What the offer needs is whether the backend is
          // still the home of anything at all.
          final sections = store.knownSections().toSet();
          if (sections.isNotEmpty) {
            orphans.add(WebworkOrphanedSource._(
              scope: scope,
              backend: backend,
              sectionIds: sections,
              retire: _retireOrphan,
            ));
          }
        } finally {
          await store.dispose();
        }
      } catch (error) {
        unreachable[backend] = error;
        // The panel says only that the check could not be made; what failed is
        // recorded here, as structure (D3 §7.1).
        diagnostics.log(TomDiagnosticEvent(
          operation: 'collaboration.probe.failed',
          level: TomDiagnosticLevel.warn,
          fields: {
            'folder': scope.folder,
            'backend': backend.wire,
            ...tomFailureFields(error),
          },
        ));
      }
    }
    final probe =
        WebworkSourceProbe._(orphans: orphans, unreachable: unreachable);
    _probes[scope] = probe;
    if (!_disposed) notifyListeners();
    return probe;
  }

  /// Retires an orphan by building a store for it, retiring, and disposing.
  ///
  /// Deliberately **not** through `webworkRetireMigrationSource`: that takes the
  /// migration report and refuses without one, which is exactly the check this
  /// path cannot satisfy — the report died with the session. What stands in for
  /// it is narrower and checkable: the backend is not the one serving the
  /// folder, and §5 makes every retirement recoverable (undiscoverable, never
  /// destroyed), so the worst outcome of being wrong is a store that has to be
  /// un-retired by hand rather than annotations that are gone.
  ///
  /// The re-probe afterwards is what withdraws the offer, and it is a fresh
  /// read rather than a local edit of the memo: the retirement is the thing
  /// being verified, and a surface that removed the button from its own
  /// bookkeeping would say "done" whether or not it was.
  Future<void> _retireOrphan(WebworkOrphanedSource orphan) async {
    final entry = _folders[orphan.scope];
    if (entry == null) {
      throw StateError(
        'Cannot retire the ${orphan.backend.wire} copy of ${orphan.scope.folder}: '
        'the folder is no longer open, so there is nothing to check it against.',
      );
    }
    if (entry.backend == orphan.backend) {
      throw StateError(
        'Refusing to retire ${orphan.backend.wire} for ${orphan.scope.folder}: '
        'it is the backend currently serving the folder.',
      );
    }
    final built = await _createStore(orphan.scope, orphan.backend);
    final store = built.store;
    try {
      await store.retire();
    } finally {
      await store.dispose();
    }
    await probeSources(orphan.scope);
  }

  /// Copies [scope]'s annotations onto [to] and makes it the folder's live
  /// store, returning the report (D11 §5, first half).
  ///
  /// Retires nothing — that is [WebworkBackendMigration.retireSource], and §5
  /// requires the report to have been readable in between.
  ///
  /// Refuses a second pending migration for one folder rather than queueing it:
  /// a second `beginMigration` would drop the first migration's handle, and that
  /// handle is the only thing that can retire its source.
  Future<WebworkBackendMigration> beginMigration({
    required WebworkAnnotationScope scope,
    required WebworkAnnotationBackend to,
  }) async {
    final entry = _folders[scope];
    if (entry == null) {
      throw StateError(
        'Cannot migrate ${scope.folder}: no annotation store is open for it. '
        'A migration copies from the live store, so the folder has to be open.',
      );
    }
    if (_migrations.containsKey(scope)) {
      throw StateError(
        'A migration of ${scope.folder} is already awaiting a verdict; retire '
        'or abandon it before starting another.',
      );
    }
    if (entry.backend == to) {
      throw ArgumentError(
        '${scope.folder} already uses the "${to.wire}" backend',
      );
    }
    if (!webworkAvailableBackends(scope).contains(to)) {
      throw WebworkAnnotationBackendUnavailable(
        scope: scope,
        requested: to,
        reason: 'the folder cannot serve it',
      );
    }

    // The target's own §4.1 warnings are logged but **not displayed**: a
    // migration is a deliberate act with a report of its own and the operator
    // is looking at it, so a folder-shaped notice in the middle of one says
    // nothing the report does not. Declining to interrupt is not the same as
    // declining to record, which is why the two destinations are separable at
    // all.
    final built = await _createStore(scope, to);
    _record(scope, built.warnings, display: false);
    final target = built.store;
    try {
      await target.load();
      final report = await webworkMigrateAnnotations(
        from: entry.store,
        fromBackend: entry.backend,
        to: target,
        toBackend: to,
      );

      // The swap. Everything up to here left the folder untouched, so a failure
      // above is a folder still on its old backend with a discarded target —
      // which is the only failure mode that loses nothing.
      // Not awaited: a cancel takes effect when it is called (see
      // `_FolderEntry.detach`).
      entry.detach();
      // The source leaves the loop with the folder it served; the target joins
      // on its own terms. A migration *to* the Issues backend therefore takes
      // the folder off the loop and puts nothing back, which is right — an
      // issue thread is not a CAS object.
      await _untrackSync(entry);
      final adopted = _FolderEntry(
        store: target,
        backend: to,
        container: built.container,
      )
        ..holders = entry.holders
        ..subscription = target.changes.listen((_) => notifyListeners());
      _folders[scope] = adopted;
      // The live backend just moved, so every previous answer about which
      // backends are not serving this folder is about the other arrangement.
      _probes.remove(scope);
      _trackSync(scope, adopted);

      settings = settings.withBackend(scope.folder, to);
      final pinned = await _persistCollaboration();

      final migration = WebworkBackendMigration._(
        scope: scope,
        from: entry.backend,
        to: to,
        report: report,
        pinPersisted: pinned,
        source: entry.store,
        settle: _settleMigration,
      );
      _migrations[scope] = migration;
      notifyListeners();
      return migration;
    } catch (_) {
      // Disposed for the same reason a failed open disposes: it holds a
      // broadcast controller and possibly an HTTP client, and it is not in any
      // map for a later teardown to find.
      await target.dispose();
      rethrow;
    }
  }

  // ── D11 §4.2 container-form conversion ──────────────────────────────────

  /// Whether this build can convert a folder's collaboration file between
  /// forms at all.
  ///
  /// False in a build with no KDBX — the browser root — where the action is
  /// **not offered** rather than offered and then refused. The two are not the
  /// same: a control that is present and always fails teaches the user that the
  /// feature is broken, when in fact this build does not have it.
  bool get canConvertCollaborationForm => _convert != null;

  /// The container form [scope]'s annotations are in, or null when the folder
  /// is closed or its backend keeps no collaboration file.
  WebworkCollaborationForm? collaborationFormOf(WebworkAnnotationScope scope) =>
      _folders[scope]?.container?.form;

  /// Whether [scope] holds both collaboration files (§4.1).
  ///
  /// Read from the discovery the factory already ran, never from the rendered
  /// warning — deriving a branch by matching on a sentence is how a diagnostic
  /// quietly becomes load-bearing.
  bool collaborationBothPresent(WebworkAnnotationScope scope) =>
      _folders[scope]?.container?.discovery.bothPresent ?? false;

  /// Converts [scope]'s collaboration file to [target] (D11 §4.2).
  ///
  /// §4.2 fixes a folder's form at creation and allows exactly one way out: an
  /// **explicit** action. This is it, and the sequence is forced by the fact
  /// that the live store holds the file the conversion is about to delete:
  ///
  ///  1. **Flush**, because the converter reads storage and anything still only
  ///     in memory would be silently dropped. A flush that throws aborts here,
  ///     with the folder untouched.
  ///  2. **Dispose the live store**, so nothing holds the source while it is
  ///     rewritten and removed.
  ///  3. **Convert.**
  ///  4. **Re-open**, in a `finally`, so the folder ends with a live store
  ///     whether or not step 3 succeeded. A failed conversion leaves the source
  ///     intact, so the re-open finds the folder exactly as it was — which is
  ///     what makes the failure recoverable rather than a folder nobody can
  ///     annotate until they restart.
  ///
  /// Refuses rather than guesses when the folder holds **both** files: choosing
  /// one to convert would discard the other's annotations, and which one to
  /// keep is not a question this code can answer. (The converter refuses too;
  /// refusing here as well is what lets the surface *disable* the control and
  /// say why, instead of offering an action that always fails.)
  Future<WebworkCollaborationFormChange> convertCollaborationForm({
    required WebworkAnnotationScope scope,
    required WebworkCollaborationForm target,
  }) async {
    final convert = _convert;
    if (convert == null) {
      throw StateError(
        'This build cannot convert collaboration files: no converter is bound.',
      );
    }
    final entry = _folders[scope];
    if (entry == null) {
      throw StateError(
        'Cannot convert the collaboration file in ${scope.folder}: no '
        'annotation store is open for it.',
      );
    }
    final container = entry.container;
    if (container == null) {
      throw StateError(
        'Cannot convert the collaboration file in ${scope.folder}: its '
        'annotations are in ${entry.backend.wire}, which keeps no '
        'collaboration file.',
      );
    }
    if (container.discovery.bothPresent) {
      throw StateError(
        'Cannot convert the collaboration file in ${scope.folder}: it holds '
        'both ${WebworkCollaborationFiles.kdbx} and '
        '${WebworkCollaborationFiles.yaml}. Remove or rename one first — '
        'converting would discard the other.',
      );
    }
    final from = container.form;
    if (from == target) {
      throw ArgumentError(
        '${scope.folder} already uses the "${target.name}" container form',
      );
    }

    // Off the loop **first**. While a D28 unit owns the container the store
    // writes nothing (D11 §9 criterion 17), so a flush here would be a no-op
    // and the converter would read a file missing the last edits. Untracking
    // hands the container back, and the flush below then means what it says.
    await _untrackSync(entry);

    // An unflushed write is only in memory, and the converter reads the file.
    await entry.store.flush();

    final holders = entry.holders;
    // Out of the map and detached, in that order — which is what actually makes
    // the old store harmless: nothing can route a write to it, and it can no
    // longer notify anyone.
    _folders.remove(scope);
    // The sidecar's container has moved between forms, so what a probe of it
    // found is about a file that is no longer the one there.
    _probes.remove(scope);
    final retired = entry.store;
    entry.detach();
    // Disposed like every other store the controller lets go of: awaited.
    // Closing a change stream completes wherever it is awaited; what does not
    // is a subscription's `cancel()`, which `detach` therefore never awaits.
    await retired.dispose();

    try {
      final reached = await convert(scope, target);
      diagnostics.log(TomDiagnosticEvent(
        operation: 'collaboration.convert',
        fields: {
          'folder': scope.folder,
          'from': from.name,
          'to': reached.name,
        },
      ));
      return WebworkCollaborationFormChange(
        scope: scope,
        from: from,
        to: reached,
      );
    } catch (error) {
      diagnostics.log(TomDiagnosticEvent(
        operation: 'collaboration.convert.failed',
        level: TomDiagnosticLevel.error,
        fields: {
          'folder': scope.folder,
          'from': from.name,
          'to': target.name,
          ...tomFailureFields(error),
        },
      ));
      rethrow;
    } finally {
      // Whatever happened, the folder gets a live store back. On the failure
      // path this re-discovers the untouched source; on the success path it
      // discovers the new form — which is also how the settings pin and the
      // §4.1 warning stay honest, since both are re-read rather than assumed.
      await _reopen(scope, holders);
      notifyListeners();
    }
  }

  /// Rebuilds [scope]'s store after it was torn down for a conversion.
  ///
  /// Not a `retain`: the holders already exist and are being carried across, so
  /// counting them again would leave the folder permanently over-retained. A
  /// failure here is reported exactly as an open failure is, because that is
  /// what it is.
  Future<void> _reopen(WebworkAnnotationScope scope, int holders) async {
    if (_disposed || holders <= 0) return;
    try {
      final backend = webworkResolveAnnotationBackend(
        scope,
        configured: settings.backendFor(scope.folder),
      );
      final built = await _createStore(scope, backend);
      _record(scope, built.warnings);
      try {
        await built.store.load();
      } catch (_) {
        await built.store.dispose();
        rethrow;
      }
      final converted = _FolderEntry(
        store: built.store,
        backend: backend,
        container: built.container,
      )
        ..holders = holders
        ..subscription = built.store.changes.listen((_) => notifyListeners());
      _folders[scope] = converted;
      // Back on the loop under the *new* form's locator — which is why the old
      // one was remembered rather than re-derived.
      _trackSync(scope, converted);
    } catch (error, stack) {
      _failed.add(scope);
      _errors.add(
        WebworkAnnotationError(scope: scope, error: error, stackTrace: stack),
      );
      diagnostics.log(TomDiagnosticEvent(
        operation: 'collaboration.open.failed',
        level: TomDiagnosticLevel.error,
        fields: {
          'folder': scope.folder,
          // Structure only (D3 §7.1): the failure's text can quote the file
          // it failed on.
          ...tomFailureFields(error),
        },
      ));
    }
  }

  /// Drops a settled migration and releases the source it was holding open.
  Future<void> _settleMigration(WebworkBackendMigration migration) async {
    _migrations.remove(migration.scope);
    // A retirement changes what the source holds; an abandonment changes who
    // is responsible for it. Either way the previous answer is spent.
    _probes.remove(migration.scope);
    await migration._source.dispose();
    if (!_disposed) notifyListeners();
  }

  // ── D11 §7.3 offline surfacing ──────────────────────────────────────────

  /// Journalled-but-undelivered writes per folder.
  ///
  /// Aggregated here because §7.3 lets `flush()` **succeed** once a write is
  /// journalled — the work is durable, it simply has not been delivered — so the
  /// status line is the only place the user can find out.
  Map<WebworkAnnotationScope, Map<String, Object>> get offlineFailures => {
        for (final entry in _folders.entries)
          if (entry.value.store.offlineFailures.isNotEmpty)
            entry.key: Map.unmodifiable(entry.value.store.offlineFailures),
      };

  /// The rate limit the open folders are waiting out, or null.
  ///
  /// The latest one when several are, for the reason the D28 §8 workspace line
  /// reports its latest wait: "paused until" must not promise a delivery that
  /// one folder's limit will still refuse.
  WebworkAnnotationPause? get pause {
    WebworkAnnotationPause? latest;
    for (final entry in _folders.values) {
      final pause = entry.store.pause;
      if (pause == null) continue;
      if (latest == null || pause.until.isAfter(latest.until)) latest = pause;
    }
    return latest;
  }

  /// Total undelivered sections across every open folder.
  int get offlineFailureCount => _folders.values
      .fold(0, (sum, entry) => sum + entry.store.offlineFailures.length);

  /// Asks every folder with undelivered writes to try again (§7.3).
  ///
  /// The retry lives here rather than on the indicator, because the unit is a
  /// *folder* and the indicator counts sections across all of them. It is also
  /// the only path that exists at all: `flush()` returns early when nothing is
  /// dirty, so a user with a queue and no new work to do would otherwise wait
  /// for a write they have no reason to make.
  ///
  /// A folder whose retry raises is a backend **refusal** (§7.3 keeps those
  /// separate from being offline) and is reported the way every other store
  /// failure is. A folder that is merely still unreachable leaves its queue
  /// where it is and says so through the count, which is unchanged.
  Future<void> retryUndelivered() async {
    final folders = _folders.entries
        .where((e) => e.value.store.offlineFailures.isNotEmpty)
        .toList();
    for (final folder in folders) {
      await _retryFolder(folder.key, folder.value);
    }
    if (!_disposed) notifyListeners();
  }

  /// One folder's retry, reported the way [retryUndelivered] reports it.
  Future<void> _retryFolder(
    WebworkAnnotationScope scope,
    _FolderEntry entry,
  ) async {
    try {
      await entry.store.retryUndelivered();
    } catch (error) {
      _errors.add(WebworkAnnotationError(
        scope: scope,
        error: error,
        stackTrace: StackTrace.current,
      ));
    }
  }

  /// Re-reads the stores and repaints.
  ///
  /// `offlineFailures` is a plain map on the store rather than a stream — it is
  /// written on the flush path, which the shell drives — so the one caller that
  /// knows a flush just happened tells us, instead of every reader polling.
  ///
  /// It also re-arms the loop: a flush can have *begun* a pause, and the timer
  /// was computed before it existed, so without this a held write would wait
  /// for the next poll rather than for the instant its pause ends.
  void refresh() {
    sync?.retriesChanged();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    final entries = _folders.values.toList();
    final pending = _migrations.values.toList();
    _folders.clear();
    _migrations.clear();
    _documents.clear();
    // Fire-and-forget: `ChangeNotifier.dispose` is synchronous and the shell
    // has nothing left to await on. Each `close` still runs to completion.
    for (final entry in entries) {
      unawaited(_untrackSync(entry));
      unawaited(entry.close());
    }
    // Abandoned, never retired, for the same reason a close abandons: shutting
    // down is not a verdict on a migration. Settled by hand rather than through
    // `abandon`, because that would call back into a map we have just cleared
    // and notify a disposed listener.
    for (final migration in pending) {
      migration._settled = true;
      unawaited(migration._source.dispose());
    }
    super.dispose();
  }
}

/// A store being built, and the holders waiting on it.
///
/// Holders are counted here rather than on the finished entry so that a retain
/// and a release that both land during the open still balance: the count this
/// carries is what `_open` reads to decide whether anyone still wants the
/// store it just finished loading.
class _Opening {
  int holders = 1;

  /// Assigned immediately after construction — `_open` needs the [_Opening] to
  /// count holders on, so the future cannot be a constructor argument.
  late Future<void> future;
}

/// One folder's store plus the bookkeeping that keeps it alive.
class _FolderEntry {
  final WebworkAnnotationStore store;
  final WebworkAnnotationBackend backend;

  /// What the folder's collaboration file is, or null for a backend with none.
  final WebworkCollaborationChoice? container;

  /// How many open documents in this folder are using [store].
  int holders = 1;

  /// The D28 §9 unit's locator while this folder is on the loop, else null.
  ///
  /// Remembered rather than re-derived: a §4.2 conversion changes the form,
  /// and a locator computed at untrack time would name the container the
  /// folder holds *now* rather than the one the unit was tracked under.
  String? syncLocator;

  /// The key this folder's §7.3 queue is on the loop under, else null.
  String? retryKey;

  StreamSubscription<WebworkAnnotationChange>? subscription;

  _FolderEntry({required this.store, required this.backend, this.container});

  /// Stops listening, so this entry can no longer reach the controller.
  ///
  /// **Synchronous, and the cancel is not awaited.** `cancel()` takes effect
  /// the moment it is called — the subscription stops receiving there and then
  /// — so the future it returns is about the stream's own teardown and not
  /// about whether this entry is still live. Nothing here depends on that
  /// teardown, and awaiting it costs the one thing that matters: under
  /// `testWidgets` it does not complete, so a flow that awaited it could never
  /// be driven from a widget in a test.
  ///
  /// **This is the one rule for letting go of a store**, here and in the sync
  /// layer: a subscription's `cancel()` is never awaited; a store's `dispose()`
  /// and a **broadcast** stream controller's `close()` are, and they complete.
  /// Measured, per case, under `testWidgets`: the future `cancel()` returns
  /// does not complete for a broadcast, a synchronous broadcast or a
  /// single-subscription stream; a broadcast controller's `close()` completes
  /// with a live listener, with a cancelled one and with none; a
  /// single-subscription controller's does not once its listener is gone,
  /// which is why there is none on these paths.
  ///
  /// Split out of [close] because a conversion needs exactly this half.
  void detach() {
    final sub = subscription;
    subscription = null;
    unawaited(sub?.cancel());
  }

  Future<void> close() async {
    detach();
    await store.dispose();
  }
}

/// A folder's D11 §7.3 queue, as the D28 loop wakes it.
///
/// Reported through the controller, so that a refusal reaches the user as it
/// does from the indicator, and the indicator is redrawn when a queue empties.
final class _FolderRetry implements TomSyncRetry {
  _FolderRetry(this._controller, this._scope, this._entry);

  final WebworkAnnotationController _controller;
  final WebworkAnnotationScope _scope;
  final _FolderEntry _entry;

  @override
  String get key => 'annotations:${_scope.folder}';

  @override
  bool get hasPending => _entry.store.offlineFailures.isNotEmpty;

  @override
  DateTime? get notBefore => _entry.store.pause?.until;

  @override
  void adoptBackoff(TomBackoffPolicy policy) =>
      _entry.store.adoptBackoff(policy);

  @override
  Future<void> retry() async {
    if (_controller._disposed) return;
    await _controller._retryFolder(_scope, _entry);
    if (!_controller._disposed) _controller.refresh();
  }
}
