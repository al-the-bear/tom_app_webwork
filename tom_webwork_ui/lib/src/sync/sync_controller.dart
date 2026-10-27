/// The shell's view of D28 sync: one status per document, one aggregate, and
/// the two actions the user has (sync now, resolve conflicts).
///
/// The controller holds **no sync logic**. Every state transition it reports
/// came off [TomSyncScheduler.statuses], every cycle it starts is
/// [TomSyncEngine.syncNow], and the conflicts it routes are the ones the
/// merge already produced. What it adds is the thing core has no business
/// computing: how a workspace of documents reads as one line of text.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// One sync unit's conflicts, with the locator that identifies them.
///
/// The merge view is section-scoped but the conflict *list* is not — a user
/// with two conflicted documents has one queue of work, not two — so the
/// locator has to travel with the conflict or the view cannot say which
/// container it is resolving.
///
/// Typed on [TomSyncConflict] rather than on section conflicts because a
/// D28 §9 unit is a document *or* a collaboration sidecar, and both feed this
/// one queue. That is what makes "D28 adds no new conflict UI" structural: the
/// heterogeneity stops at the row renderer, not at the queue.
class WebworkDocumentConflicts {
  final String locator;
  final List<TomSyncConflict> conflicts;

  const WebworkDocumentConflicts({
    required this.locator,
    required this.conflicts,
  });
}

/// The storage location [locator]'s sync is reported under (D3 §4: "offline —
/// N pending changes" **per storage location**).
///
/// **A location is what goes offline together and replays together**: for a
/// `github:` locator the repository (`github:<owner>/<repo>`) — one remote,
/// one credential, one journal replay path, and the unit D3 §6 forgets — with
/// the branch dropped, since two branches of a repository are reachable or not
/// together; for a `git:` locator likewise the repository (`git:<url>`). For any other locator it is the folder holding the document, with
/// the scheme kept (`mem:/library`, `/Users/me/notes`). A locator that does not
/// parse as GitHub falls back to the folder rule rather than failing: grouping
/// is a presentation, and a status must never be lost to it.
String webworkSyncLocationOf(String locator) {
  if (TomGitHubLocator.matches(locator)) {
    try {
      final parsed = TomGitHubLocator.parse(locator);
      return '${TomGitHubLocator.scheme}${parsed.owner}/${parsed.repo}';
    } on FormatException {
      // The folder rule below.
    }
  }
  if (TomGitLocator.matches(locator)) {
    try {
      return '${TomGitLocator.scheme}${TomGitLocator.parse(locator).remote}';
    } on FormatException {
      // The folder rule below.
    }
  }
  final slash = locator.lastIndexOf('/');
  if (slash <= 0) return locator;
  return locator.substring(0, slash);
}

/// How a storage location reads in a sentence: `owner/repo` for GitHub, a git
/// repository by its host and path or its folder's name, the location itself
/// otherwise.
String webworkSyncLocationLabel(String location) {
  if (location.startsWith(TomGitHubLocator.scheme)) {
    return location.substring(TomGitHubLocator.scheme.length);
  }
  if (location.startsWith(TomGitLocator.scheme)) {
    final repository = Uri.tryParse(
      location.substring(TomGitLocator.scheme.length),
    );
    if (repository != null) return webworkGitRepositoryName(repository);
  }
  return location;
}

/// One storage location that is offline, and how much waits for it.
class WebworkOfflineLocation {
  /// The location, as [webworkSyncLocationOf] names it.
  final String location;

  /// Journaled commits waiting for it — the location's "N pending changes".
  final int pendingCount;

  const WebworkOfflineLocation(this.location, this.pendingCount);

  @override
  bool operator ==(Object other) =>
      other is WebworkOfflineLocation &&
      other.location == location &&
      other.pendingCount == pendingCount;

  @override
  int get hashCode => Object.hash(location, pendingCount);

  @override
  String toString() => 'WebworkOfflineLocation($location, $pendingCount)';
}

/// One storage location's documents rolled into one status (D3 §4).
class WebworkSyncLocationStatus {
  /// The location, as [webworkSyncLocationOf] names it.
  final String location;

  /// The units tracked under it, by locator.
  final List<String> locators;

  /// The rollup over just those — the same reduction as the workspace's.
  final WebworkAggregateSyncStatus status;

  const WebworkSyncLocationStatus({
    required this.location,
    required this.locators,
    required this.status,
  });

  /// [webworkSyncLocationLabel] of [location].
  String get label => webworkSyncLocationLabel(location);
}

/// The workspace-level rollup D28 §8 asks for alongside the per-document
/// indicators.
class WebworkAggregateSyncStatus {
  /// Documents under the scheduler's clock.
  final int documentCount;

  /// The worst state present, by the severity order in [TomSyncState].
  final TomSyncState state;

  final int dirtyDocuments;

  /// Flagged conflicts across every document — what the status line counts.
  final int conflictCount;

  /// Journaled commits across every document — the "N pending changes" of
  /// D3 §4.
  final int pendingCount;

  /// Whether *any* document's transport is down.
  ///
  /// Any, not all: an offline document is work that has not been delivered,
  /// and a workspace that reports itself online while one document cannot
  /// reach its remote is telling the user the thing they most need to not
  /// believe.
  final bool offline;

  /// Containers whose loop is blocked waiting for a per-file key (D28 §9,
  /// constraint 7).
  ///
  /// A count rather than a flag because the action is per file: three locked
  /// documents need three prompts, and a workspace-level "needs a key" that
  /// cannot say how many would be a badge with no next step.
  final int keyRequiredDocuments;

  /// Documents whose offline changes could not be queued on this device
  /// (D3 §4): they exist only in the open document until the remote answers.
  final int unqueuedDocuments;

  /// When polling resumes, or null when nothing is throttled.
  final DateTime? rateLimitedUntil;

  /// Which limit [rateLimitedUntil] belongs to.
  ///
  /// The kind of the document whose wait is the **longest**, so the label and
  /// the time in the rollup describe the same constraint. Picking the most
  /// severe kind independently could pair "Blocked" with a one-minute
  /// throttle's clock time, which is a sentence neither document said.
  final TomRateLimitKind? rateLimitKind;

  /// The point every document is known-current as of.
  ///
  /// The **oldest** of the per-document values, and null when any document has
  /// never completed a cycle. Taking the newest would let one busy document
  /// vouch for a stale one.
  final DateTime? lastSyncedAt;

  /// Documents with a commit on the wire right now.
  final int uploadingDocuments;

  /// The one in-flight commit's progress — **only when exactly one document is
  /// uploading**, and null otherwise.
  ///
  /// Not a sum. Two concurrent commits are two independent operations, and a
  /// combined fraction has a denominator that grows when a third save starts,
  /// so the bar would run backwards. A count is the truthful thing to say
  /// about several; a proportion is the truthful thing to say about one.
  final TomCommitProgress? commitProgress;

  /// Every storage location with an offline document, and its pending count,
  /// in the order the locations were first met (D3 §4).
  ///
  /// [offline] says *whether*; this says *where*, because "offline — 3
  /// pending" over a workspace spanning two repositories does not tell the
  /// user which remote holds their work back.
  final List<WebworkOfflineLocation> offlineLocations;

  const WebworkAggregateSyncStatus({
    this.uploadingDocuments = 0,
    this.offlineLocations = const [],
    this.unqueuedDocuments = 0,
    this.commitProgress,
    required this.documentCount,
    required this.state,
    required this.dirtyDocuments,
    required this.conflictCount,
    required this.pendingCount,
    required this.offline,
    required this.keyRequiredDocuments,
    required this.rateLimitedUntil,
    required this.rateLimitKind,
    required this.lastSyncedAt,
  });

  static const empty = WebworkAggregateSyncStatus(
    documentCount: 0,
    state: TomSyncState.clean,
    dirtyDocuments: 0,
    conflictCount: 0,
    pendingCount: 0,
    offline: false,
    keyRequiredDocuments: 0,
    rateLimitedUntil: null,
    rateLimitKind: null,
    lastSyncedAt: null,
  );

  /// Rolls a workspace's per-document statuses into one.
  ///
  /// A pure function of its inputs rather than a method on the controller,
  /// because every interesting decision in it — which state wins, whether one
  /// offline document makes the workspace offline, which instant a workspace
  /// can honestly claim to be current as of — is a *choice*, and a choice
  /// should be testable without standing up a scheduler to observe it.
  ///
  /// [schedulerDeferredUntil] is a **backstop**, not the primary route. A
  /// refused batched head read is now reported to every engine of the backend
  /// it refused (`TomSyncEngine.recordRateLimit`), so the ordinary case
  /// arrives through the per-document statuses like every other fact — which is
  /// what lets a *document* indicator say "Paused until 14:20" instead of only
  /// the workspace one. What is left for this parameter is the residue: a
  /// document closed between the refusal and this read takes its status with
  /// it, and the workspace is still waiting. Without it the aggregate would
  /// briefly claim to be current while the scheduler sits out a quota.
  factory WebworkAggregateSyncStatus.from(
    Iterable<TomSyncStatus> statuses, {
    DateTime? schedulerDeferredUntil,
  }) {
    var state = TomSyncState.clean;
    var documents = 0;
    var dirty = 0;
    var conflictCount = 0;
    var pending = 0;
    var offline = false;
    var keyRequired = 0;
    var unqueued = 0;
    var uploading = 0;
    TomCommitProgress? onlyProgress;
    DateTime? resumeAt = schedulerDeferredUntil;
    TomRateLimitKind? resumeKind;
    DateTime? oldestSync;
    var everySynced = true;
    final offlineAt = <String, int>{};

    for (final status in statuses) {
      documents++;
      if (status.offline) {
        final location = webworkSyncLocationOf(status.locator);
        offlineAt[location] = (offlineAt[location] ?? 0) + status.pendingCount;
      }
      if (_severity(status.state) > _severity(state)) state = status.state;
      if (status.state == TomSyncState.dirty) dirty++;
      conflictCount += status.conflicts.length;
      pending += status.pendingCount;
      offline = offline || status.offline;
      if (status.needsKey) keyRequired++;
      if (status.isUnqueued) unqueued++;
      final progress = status.commitProgress;
      if (progress != null) {
        uploading++;
        onlyProgress = progress;
      }

      final until = status.rateLimitedUntil;
      if (until != null) {
        if (resumeAt == null || until.isAfter(resumeAt)) {
          resumeAt = until;
          resumeKind = status.rateLimitKind;
        } else if (resumeKind == null && until == resumeAt) {
          // The tie is the ordinary case, not an edge of it. A refused
          // batched head read defers the scheduler *and* tells every document
          // of that backend the same instant, so `schedulerDeferredUntil`
          // seeds `resumeAt` with a value no document can be `isAfter`. The
          // scheduler tracks no kind, so without this the rollup would show a
          // wait it could not name while every document underneath it could.
          resumeKind = status.rateLimitKind;
        }
      }

      final synced = status.lastSyncedAt;
      if (synced == null) {
        everySynced = false;
      } else if (oldestSync == null || synced.isBefore(oldestSync)) {
        oldestSync = synced;
      }
    }

    if (documents == 0 && resumeAt == null) return empty;

    return WebworkAggregateSyncStatus(
      offlineLocations: [
        for (final entry in offlineAt.entries)
          WebworkOfflineLocation(entry.key, entry.value),
      ],
      uploadingDocuments: uploading,
      unqueuedDocuments: unqueued,
      commitProgress: uploading == 1 ? onlyProgress : null,
      documentCount: documents,
      state: state,
      dirtyDocuments: dirty,
      conflictCount: conflictCount,
      pendingCount: pending,
      offline: offline,
      keyRequiredDocuments: keyRequired,
      rateLimitedUntil: resumeAt,
      rateLimitKind: resumeKind,
      lastSyncedAt: everySynced ? oldestSync : null,
    );
  }

  bool get hasConflicts => conflictCount > 0;

  /// Whether any container in the workspace is waiting for a key.
  bool get needsKey => keyRequiredDocuments > 0;

  /// The rollup's precedence order.
  ///
  /// `conflicted` first because it is the only state that needs a person.
  /// `syncing` above `dirty` because it is the only one that is *moving*: in a
  /// workspace where something is always dirty, ranking dirty higher would mean
  /// the activity indicator never once appears.
  static int _severity(TomSyncState state) => switch (state) {
        TomSyncState.clean => 0,
        TomSyncState.dirty => 1,
        TomSyncState.syncing => 2,
        TomSyncState.conflicted => 3,
      };
}

/// Binds the D4 shell to the D28 loop.
///
/// Constructed as [WebworkSyncController.unsynced] for a purely local
/// workspace, in which case [isSyncing] is false and every status is null. That
/// is a real configuration, not a degenerate one: a bundle on the local
/// filesystem has no remote to converge with, and the shell must not show a
/// sync indicator that can never move.
class WebworkSyncController extends ChangeNotifier {
  final TomSyncScheduler? scheduler;

  /// Where a commit the transport refused is recorded (D3 §4).
  ///
  /// Supplied by the composition root together with the scheduler, and non-null
  /// exactly when it is — a loop that pushes needs somewhere to put a push that
  /// failed, and a workspace with no loop has nothing to journal.
  ///
  /// It arrives from outside for the same reason [persistSettings] does: the
  /// journal is device-local state on a *storage location*, and which one is a
  /// deployment decision. D3 §3.1 puts it under the device cache — a folder on
  /// desktop, browser storage on web, and on a host that has chosen not to
  /// persist a queue, nowhere at all. The shell cannot pick among those, and a
  /// shell that defaulted could only default to the volatile one, which is the
  /// single configuration in which "your offline edit is safe" is false.
  final TomCommitJournal? journal;

  /// The store [track] builds a [WebworkDocumentSyncUnit] over.
  ///
  /// Held here rather than on the scheduler because a D28 §9 unit is not always
  /// a document: the scheduler drives collaboration sidecars too, and those have
  /// no document store to be built from. Pushing the store down to the one place
  /// that constructs a *document* unit is what lets the scheduler stay
  /// unit-shaped — it asks each unit for its own backend rather than resolving
  /// one for everybody.
  final WebworkDocumentStore? documentStore;

  /// Where an edited D3 §1.2 `sync` group is written.
  ///
  /// A callback rather than a settings store, because **where user settings
  /// live is a deployment decision, not a shell one**. D3 §1.1 puts them at "a
  /// storage location like any document", which for the standalone app is the
  /// platform app-support directory, for a synced workspace is the same remote
  /// as the documents, and for the D12 Forge host is whatever the host already
  /// opened. The shell has no business choosing among those, so it takes the
  /// binding from whoever composed it.
  ///
  /// It reports **whether the write landed**, because it legitimately may not:
  /// D3 §1.2 puts settings in an encrypted container and D3 §1.3 allows no
  /// plaintext copy, so before any P8 key exists there is nowhere to store
  /// them. That outcome has to reach the panel ([settingsPersisted]) — a change
  /// that is live but will not survive a restart is a different promise from a
  /// saved one, and only the user can decide whether it is good enough.
  final Future<bool> Function(WebworkSyncSettings settings)? persistSettings;

  final Map<String, TomSyncStatus> _statuses = {};
  StreamSubscription<TomSyncStatus>? _feed;

  WebworkSyncController({
    required TomSyncScheduler this.scheduler,
    required TomCommitJournal this.journal,
    this.documentStore,
    this.persistSettings,
  }) {
    final source = scheduler!;
    for (final engine in source.engines) {
      _statuses[engine.locator] = engine.status;
    }
    _feed = source.statuses.listen((status) {
      _statuses[status.locator] = status;
      notifyListeners();
    });
  }

  /// A workspace with no sync loop — a purely local one, or the D12 Forge host
  /// before it has been given a remote.
  ///
  /// A named constructor rather than omitted arguments because the scheduler
  /// and the journal are not independently optional: an engine without a
  /// journal cannot record a refused push, so "syncing, but with nowhere to put
  /// the failures" is not a configuration anyone should be able to reach by
  /// forgetting an argument.
  WebworkSyncController.unsynced({this.documentStore, this.persistSettings})
      : scheduler = null,
        journal = null;

  /// Whether this workspace has a sync loop at all.
  bool get isSyncing => scheduler != null;

  /// The `sync` group in force: the one last adopted, else the one the loop
  /// was built with.
  ///
  /// Held here rather than read back off the scheduler, which knows only the
  /// [TomSyncPolicy] it applies — the group carries more than a policy (its
  /// requested interval, its relay account) and the settings panel edits all
  /// of it.
  WebworkSyncSettings get settings =>
      _settings ??
      switch (scheduler?.policy) {
        final WebworkSyncSettings group => group,
        _ => WebworkSyncSettings.defaults,
      };

  WebworkSyncSettings? _settings;

  TomSyncStatus? statusFor(String locator) => _statuses[locator];

  /// Whether a sync engine will carry this document's changes without the user
  /// saving — i.e. whether it is under the loop at all.
  ///
  /// **Not `statusFor(locator) != null`**, and the difference is a trap worth
  /// naming because it reads like the same question. `recordConflicts`
  /// SYNTHESIZES a status for a document with no engine, deliberately, so that
  /// every downstream reader works off one shape (see the `else` branch there).
  /// A local-only workspace therefore has statuses, and a predicate built on
  /// them answers "is anything known about this document" rather than "is
  /// anything going to happen to it".
  ///
  /// The D5 §5 merge view asks the second question: it has to tell a user
  /// whether a resolution needs their save (`woneprpc49`).
  bool isTracked(String locator) => scheduler?.engineFor(locator) != null;

  /// Every tracked document's status, by locator.
  Map<String, TomSyncStatus> get statuses => Map.unmodifiable(_statuses);

  /// Takes an engine's status straight off the engine.
  ///
  /// The stream feed is how the controller hears about state it did *not*
  /// cause — a timer tick, a cycle finishing. For a transition this controller
  /// just performed, waiting for the broadcast echo would leave the very next
  /// read stale, so an action that returns has already published its result.
  void _absorb(TomSyncEngine? engine) {
    if (engine == null) return;
    _statuses[engine.locator] = engine.status;
  }

  // ── Membership ──────────────────────────────────────────────────────────

  /// Puts an open document under the loop.
  ///
  /// Returns null without a [documentStore] as well as without a scheduler:
  /// there is nothing to build the unit over, and silently tracking a document
  /// that can never cycle would be worse than not tracking it.
  TomSyncEngine? track(WebworkOpenDocument open) {
    final store = documentStore;
    if (store == null) return null;
    return trackUnit(WebworkDocumentSyncUnit(store: store, open: open));
  }

  /// Puts any D28 §9 sync unit under the loop — a document, or a folder's
  /// collaboration sidecar (D11).
  ///
  /// The one entrance, which is what makes "the collaboration file syncs by the
  /// same loop" structural: a sidecar is not a special case here, it is the same
  /// call with a different unit. The engine is built here rather than by the
  /// caller so the journal and the cadence come from one place; a caller that
  /// builds its own engine may still hand it to [TomSyncScheduler.add],
  /// which applies the settings either way.
  ///
  /// There is deliberately no per-call journal override. Every unit in a
  /// workspace shares [journal] — that is what makes `pending()` with no
  /// locator the workspace-wide queue the D28 §8 indicator aggregates, and a
  /// caller that could substitute one would be able to strand a document's
  /// offline edits somewhere nothing else reads.
  ///
  /// A unit whose locator is already tracked is **disposed** rather than
  /// adopted. It was constructed speculatively by the caller and never
  /// subscribed to anything the tracked one is not; leaking its edit stream
  /// would leave a controller listening to a store nobody syncs.
  TomSyncEngine? trackUnit(TomSyncUnit unit) {
    final source = scheduler;
    if (_disposed || source == null) {
      unawaited(unit.dispose());
      return null;
    }
    final existing = source.engineFor(unit.locator);
    if (existing != null) {
      unawaited(unit.dispose());
      return existing;
    }
    final engine = TomSyncEngine(
      unit: unit,
      journal: journal!,
      pollInterval: source.pollInterval,
      diagnostics: source.diagnostics,
    );
    source.add(engine);
    _absorb(engine);
    notifyListeners();
    return engine;
  }

  /// Puts work that waits for a transport on the loop (D28 §9), and says
  /// whether there is a loop to put it on.
  bool trackRetry(TomSyncRetry member) {
    final source = scheduler;
    if (_disposed || source == null) return false;
    source.addRetry(member);
    return true;
  }

  /// Takes the member registered under [key] off the loop.
  void untrackRetry(String key) => scheduler?.removeRetry(key);

  /// A member's wait has changed; the timer re-reads it.
  void retriesChanged() => scheduler?.retriesChanged();

  /// Takes a closed document off the loop and drops its status.
  ///
  /// The status goes whether or not there is a loop. A workspace with no remote
  /// still accumulates statuses — [recordConflicts] synthesizes one for every
  /// save-time conflict — and leaving them behind would keep a closed
  /// document's conflicts in the workspace count and in the D5 §5 queue, with
  /// no document open for the view to write a resolution into. It also made
  /// reopening a document a no-op for the queue, since the flag it was supposed
  /// to raise was still standing from last time.
  Future<void> untrack(String locator) async {
    if (_disposed) return;
    final source = scheduler;
    if (source != null) {
      final engine = source.engineFor(locator);
      await source.remove(locator);
      await engine?.dispose();
    }
    if (_statuses.remove(locator) == null && source == null) return;
    // The controller may have been disposed while the engine was let go: a
    // host that ends tears its controllers down in one turn.
    if (!_disposed) notifyListeners();
  }

  // ── Actions (D28 §8) ────────────────────────────────────────────────────

  /// "Sync now" for one document, or for the whole workspace when [locator] is
  /// omitted.
  Future<void> syncNow({String? locator}) async {
    final source = scheduler;
    if (source == null) return;
    if (locator == null) {
      await source.syncAll();
      source.engines.forEach(_absorb);
    } else {
      // Through the scheduler, not the engine: the engine's own `syncNow`
      // knows nothing of the backend's wait, and the per-document button was
      // the one path that asked a blocked backend for its head.
      await source.syncOne(locator);
      _absorb(source.engineFor(locator));
    }
    notifyListeners();
  }

  /// What pressing "Sync now" would do right now (D28 §4 as amended,
  /// woneprpd86): ask, or be refused by a wait — and which.
  ///
  /// The button reads this so that its state matches its effect. Per
  /// document the verdict is that document's backend's; for the workspace it
  /// is refused only when **every** backend on the loop is inside a wait a
  /// manual pass does not ask through, since otherwise pressing it still
  /// syncs the others.
  WebworkManualSyncVerdict manualSync({String? locator}) {
    final source = scheduler;
    if (source == null) return const WebworkManualSyncVerdict.allowed();
    if (locator == null) {
      if (source.manualSyncAsksAny) {
        return const WebworkManualSyncVerdict.allowed();
      }
      // Every backend waits: name the latest, which is what the line names.
      TomSyncDeferral? latest;
      for (final engine in source.engines) {
        final deferral = source.deferralFor(engine.locator);
        if (deferral != null &&
            (latest == null || deferral.until.isAfter(latest.until))) {
          latest = deferral;
        }
      }
      return WebworkManualSyncVerdict.refused(latest!);
    }
    final deferral = source.deferralFor(locator);
    return deferral == null || source.manualSyncAsks(locator)
        ? const WebworkManualSyncVerdict.allowed()
        : WebworkManualSyncVerdict.refused(deferral);
  }

  /// Flags conflicts a **save** produced, or a reopened document still carries,
  /// so they reach the same place a sync cycle's do.
  ///
  /// D1 §8.4 records come out of `WebworkSaveResult.conflicts` whenever a save
  /// lost a CAS race and had to converge — an event that happens on a purely
  /// local bundle exactly as it does under the loop — and out of
  /// `WebworkDocument.conflicts` when a document that was closed unsettled is
  /// opened again. Routing all of them through here is what makes D28 §8's
  /// "adds no new conflict UI" structural rather than a convention: there is
  /// one flagged set, one count in the status line, and one D5 §5 view.
  void recordConflicts(String locator, Iterable<TomSyncConflict> found) {
    if (found.isEmpty) return;
    final (:admit, :retire) = _reconcileRecords(locator, found.toList());
    if (admit.isEmpty) return;
    final engine = scheduler?.engineFor(locator);
    if (engine != null) {
      for (final stale in retire) {
        engine.clearConflictRecord(stale);
      }
      engine.recordConflicts(admit);
      _absorb(engine);
    } else {
      // No engine — this workspace has no remote to converge with. The status
      // the engine *would* have published is synthesized instead, so every
      // reader downstream (aggregate, indicator, merge view) keeps working off
      // one shape and none of them needs a local-only branch.
      final prior = _statuses[locator];
      _statuses[locator] = TomSyncStatus(
        locator: locator,
        state: TomSyncState.conflicted,
        pendingCount: prior?.pendingCount ?? 0,
        conflicts: [
          for (final held in prior?.conflicts ?? const <TomSyncConflict>[])
            if (!retire.any((stale) => identical(stale, held))) held,
          ...admit,
        ],
        offline: false,
        lastSyncedAt: prior?.lastSyncedAt,
        lastError: null,
        keyRequiredReason: prior?.keyRequiredReason,
        unqueuedReason: prior?.unqueuedReason,
      );
    }
    notifyListeners();
  }

  /// Splits [incoming] into what the queue should gain and what it should drop.
  ///
  /// A document-section conflict reaches the queue in two grades. A merge that
  /// has just run produces a rich conflict with both sides and the ancestor in
  /// hand; a document reopened from disk produces the §8.4
  /// [TomConflictRecord], which knows only the section and the state that
  /// lost. They are **the same conflict at different resolutions** — the merge
  /// writes a record for every conflict it flags — so one section must not
  /// occupy two rows in the D5 §5 view, and where both exist the richer one
  /// wins: it can show an ancestor, and a record never can.
  ///
  /// The reconciliation is order-independent on purpose. A save records its
  /// rich conflicts after the merged model is already bound, and a sync cycle
  /// publishes them before — so whichever arrives second must not duplicate the
  /// first, in either direction.
  ///
  /// Annotation conflicts (D11 §7.2) are exempt: several legitimately share one
  /// section anchor, and folding them together by anchor would discard comments
  /// nobody has read.
  ({List<TomSyncConflict> admit, List<TomSyncConflict> retire})
      _reconcileRecords(
    String locator,
    List<TomSyncConflict> incoming,
  ) {
    final flagged = _statuses[locator]?.conflicts ?? const <TomSyncConflict>[];
    bool sectionScoped(TomSyncConflict c) => c is! WebworkAnnotationConflict;
    final admit = <TomSyncConflict>[];
    final retire = <TomSyncConflict>[];
    for (final conflict in incoming) {
      if (conflict is TomConflictRecord<WebworkSection>) {
        final covered = flagged.any((held) =>
            sectionScoped(held) && held.anchor == conflict.key);
        if (!covered) admit.add(conflict);
        continue;
      }
      admit.add(conflict);
      if (!sectionScoped(conflict)) continue;
      retire.addAll(flagged.whereType<TomConflictRecord<WebworkSection>>().where(
            (record) => record.key == conflict.anchor,
          ));
    }
    return (admit: admit, retire: retire);
  }

  /// Whether anything anywhere in the workspace needs the merge view.
  ///
  /// Asked separately from [isSyncing] because a save-time conflict exists in
  /// workspaces that never sync, and an indicator hidden on "no remote" would
  /// hide exactly the state that cannot resolve itself.
  bool get hasConflicts =>
      _statuses.values.any((status) => status.conflicts.isNotEmpty);

  /// Every flagged conflict in the workspace, grouped by document and in the
  /// order the merges found them.
  List<WebworkDocumentConflicts> get conflicts => [
        for (final status in _statuses.values)
          if (status.conflicts.isNotEmpty)
            WebworkDocumentConflicts(
              locator: status.locator,
              conflicts: status.conflicts,
            ),
      ];

  /// Discards a flagged conflict once the D5 §5 merge view has resolved it —
  /// one section when [sectionId] is given, all of [locator]'s otherwise.
  ///
  /// The view *writes* its result into the document like any other edit, which
  /// re-dirties it and lets the next cycle publish it. All this does is retire
  /// the flag, which is why it is a one-liner and why there is no "resolution"
  /// object to pass back: the resolution is already in the document.
  void resolved(String locator, {String? sectionId}) {
    final engine = scheduler?.engineFor(locator);
    if (engine != null) {
      if (sectionId == null) {
        engine.clearConflicts();
      } else {
        engine.clearConflict(sectionId);
      }
      _absorb(engine);
    } else {
      _retireSynthesized(locator, sectionId);
    }
    notifyListeners();
  }

  /// Discards exactly one flagged conflict, by identity.
  ///
  /// The row-level counterpart to [resolved], and necessary because a section
  /// anchor is not unique for every unit: a sidecar merge (D11 §7.2) flags one
  /// conflict per annotation *item*, and several can share a section. Retiring
  /// by anchor there would discard the comments the user has not reviewed yet.
  void resolvedRecord(String locator, TomSyncConflict conflict) {
    final engine = scheduler?.engineFor(locator);
    if (engine != null) {
      engine.clearConflictRecord(conflict);
      _absorb(engine);
    } else {
      _retireSynthesizedRecord(locator, conflict);
    }
    notifyListeners();
  }

  /// Writes the merge view's decision for one sidecar conflict (D11 §7.2) and
  /// retires it.
  ///
  /// Unlike a section resolution — which the view writes into the open document
  /// itself, so [resolvedRecord] alone suffices — an annotation lives in the
  /// collaboration store, which the view has no handle on and must not acquire:
  /// decoding a chosen map back into a comment/todo/appointment is a core
  /// concern, and the unit already owns the store. So the view hands over the
  /// map it is showing and this routes it to the unit that produced the
  /// conflict.
  Future<void> resolveAnnotation(
    String locator,
    WebworkAnnotationConflict conflict,
    Map<String, Object?>? chosen,
  ) async {
    final unit = scheduler?.engineFor(locator)?.unit;
    if (unit is WebworkCollaborationSyncUnit) {
      await unit.applyResolution(conflict, chosen);
    }
    resolvedRecord(locator, conflict);
  }

  /// Clears flags from a status this controller synthesized in
  /// [recordConflicts] because no engine owns the document.
  void _retireSynthesized(String locator, String? sectionId) {
    final prior = _statuses[locator];
    if (prior == null) return;
    _rewriteSynthesized(
      prior,
      sectionId == null
          ? const <TomSyncConflict>[]
          : [
              for (final conflict in prior.conflicts)
                if (conflict.anchor != sectionId) conflict,
            ],
    );
  }

  /// [_retireSynthesized] for one record rather than one anchor.
  void _retireSynthesizedRecord(
    String locator,
    TomSyncConflict resolved,
  ) {
    final prior = _statuses[locator];
    if (prior == null) return;
    _rewriteSynthesized(prior, [
      for (final conflict in prior.conflicts)
        if (!identical(conflict, resolved)) conflict,
    ]);
  }

  void _rewriteSynthesized(
    TomSyncStatus prior,
    List<TomSyncConflict> remaining,
  ) {
    final locator = prior.locator;
    if (remaining.isEmpty) {
      // Nothing left to say about a document with no loop: drop the row rather
      // than leave a permanent `clean` status implying a remote it never had.
      _statuses.remove(locator);
      return;
    }
    _statuses[locator] = TomSyncStatus(
      locator: locator,
      state: TomSyncState.conflicted,
      pendingCount: prior.pendingCount,
      conflicts: remaining,
      offline: prior.offline,
      lastSyncedAt: prior.lastSyncedAt,
      lastError: prior.lastError,
      keyRequiredReason: prior.keyRequiredReason,
      unqueuedReason: prior.unqueuedReason,
    );
  }

  // ── Per-file keys (D28 §9, constraint 7) ────────────────────────────────

  /// Whether any tracked container is waiting for its key.
  bool get needsKey =>
      _statuses.values.any((status) => status.needsKey);

  /// Whether any document has a commit on the wire right now.
  ///
  /// A third reason for the indicator to appear in a workspace with no sync
  /// loop, beside a conflict and a key block — and it earns its place on the
  /// opposite grounds. Those two are shown because they will *not* clear
  /// themselves; this one is shown because it is happening, and a document on
  /// a remote backend saves in seconds whether or not the poll loop is armed.
  /// Without it, turning sync off would turn the only sign of a 27-second
  /// upload off with it.
  bool get hasCommitInFlight =>
      _statuses.values.any((status) => status.commitProgress != null);

  /// Reports a **foreground** save's progress (D28 §8).
  ///
  /// The sync engine publishes its own through the status stream; this is the
  /// other producer — a save the user asked for, which no engine is running
  /// and which therefore has no status of its own to ride on. A document with
  /// no held status gets one synthesized, exactly as [recordConflicts] does
  /// for a workspace with no loop, so every reader downstream keeps working
  /// off one shape.
  ///
  /// Pass null to clear. A caller MUST clear in a `finally`: a save that threw
  /// is a save no longer in flight, and a bar left behind over a stopped
  /// document is a worse report than none.
  void reportCommitProgress(String locator, TomCommitProgress? progress) {
    final prior = _statuses[locator];
    if (prior == null && progress == null) return;
    if (progress == null &&
        scheduler?.engineFor(locator) == null &&
        prior != null &&
        prior.conflicts.isEmpty &&
        !prior.needsKey) {
      // The same rule `_rewriteSynthesized` applies when the last conflict
      // clears: nothing left to say about a document with no loop, so drop the
      // row rather than leave a permanent `dirty` status implying a remote it
      // never had. Without this, saving an untracked document once would put a
      // synthesized row in the workspace count for the rest of the session —
      // invisible while nothing else opened the indicator's gate, and wrong
      // the moment something did.
      _statuses.remove(locator);
      notifyListeners();
      return;
    }
    _statuses[locator] = TomSyncStatus(
      locator: locator,
      state: prior?.state ?? TomSyncState.dirty,
      pendingCount: prior?.pendingCount ?? 0,
      conflicts: prior?.conflicts ?? const [],
      offline: prior?.offline ?? false,
      lastSyncedAt: prior?.lastSyncedAt,
      lastError: prior?.lastError,
      rateLimitedUntil: prior?.rateLimitedUntil,
      rateLimitKind: prior?.rateLimitKind,
      keyRequiredReason: prior?.keyRequiredReason,
      unqueuedReason: prior?.unqueuedReason,
      commitProgress: progress,
    );
    notifyListeners();
  }

  /// Why [locator] did not open, or null when a key is not what is missing.
  String? keyRequiredFor(String locator) =>
      _statuses[locator]?.keyRequiredReason;

  /// Every container currently waiting for a key, in tracking order.
  ///
  /// A list rather than a flag because the remedy is per file: constraint 7
  /// allows every KDBX file its own key, so a workspace with three locked
  /// containers needs three prompts and the shell has to know which.
  List<String> get keyRequiredLocators => [
        for (final status in _statuses.values)
          if (status.needsKey) status.locator,
      ];

  /// Releases [locator]'s loop once the W11 prompt has registered its key with
  /// the `TomKdbxKeyProvider`, and cycles immediately.
  ///
  /// The controller does not take the key: it never sees one. D28 §9 keeps key
  /// material out of everything that talks to a remote, and the only thing the
  /// loop needs to be told is that the *provider* can now open the file.
  Future<void> keySupplied(String locator) async {
    final engine = scheduler?.engineFor(locator);
    if (engine == null) return;
    await engine.keySupplied();
    _absorb(engine);
    notifyListeners();
  }

  // ── Settings ────────────────────────────────────────────────────────────

  /// Adopts a new D3 §1.2 `sync` group into the running loop, without writing
  /// it back.
  ///
  /// This is what *loading* does. Separating it from [applySettings] is not
  /// symmetry for its own sake: hydrating through the persisting path would
  /// commit the settings container on every launch, so a user who never opened
  /// the settings panel would still author a settings revision — and on a
  /// shared location, a conflict — purely by starting the app.
  void adoptSettings(WebworkSyncSettings settings) {
    _settings = settings;
    scheduler?.applyPolicy(settings);
    notifyListeners();
  }

  /// Adopts a new D3 §1.2 `sync` group, live, and persists it.
  ///
  /// This is what *editing* does. Applied before it is written: settings are
  /// advisory and the loop honours them immediately, so a failed write leaves a
  /// user whose change took effect and will not survive a restart — which is
  /// recoverable — rather than one whose change was accepted by the panel and
  /// ignored by the loop.
  void applySettings(WebworkSyncSettings settings) {
    adoptSettings(settings);
    final persist = persistSettings;
    if (persist == null) return;
    unawaited(persist(settings).then((stored) {
      _settingsPersisted = stored;
      notifyListeners();
    }));
  }

  bool? _settingsPersisted;

  /// Whether the last edited `sync` group reached the settings container.
  ///
  /// Null until something has been written — "not yet asked" is not the same
  /// answer as "asked and refused", and the panel should warn about only one
  /// of them.
  bool? get settingsPersisted => _settingsPersisted;

  // ── Aggregate ───────────────────────────────────────────────────────────

  /// The tracked units grouped by storage location (D3 §4), each rolled up
  /// the way the workspace is — in the order the locations were first
  /// tracked.
  List<WebworkSyncLocationStatus> get locations {
    final grouped = <String, List<TomSyncStatus>>{};
    for (final status in _statuses.values) {
      grouped
          .putIfAbsent(webworkSyncLocationOf(status.locator), () => [])
          .add(status);
    }
    return [
      for (final entry in grouped.entries)
        WebworkSyncLocationStatus(
          location: entry.key,
          locators: [for (final status in entry.value) status.locator],
          status: WebworkAggregateSyncStatus.from(entry.value),
        ),
    ];
  }

  /// [location]'s rollup, or null when nothing tracked is stored there.
  WebworkSyncLocationStatus? statusForLocation(String location) {
    for (final candidate in locations) {
      if (candidate.location == location) return candidate;
    }
    return null;
  }

  WebworkAggregateSyncStatus get aggregate =>
      WebworkAggregateSyncStatus.from(
        _statuses.values,
        schedulerDeferredUntil: scheduler?.deferredUntil,
      );

  /// True once [dispose] has run.
  ///
  /// Needed because membership is driven from *another* controller: the
  /// annotation controller takes a folder off the loop when its store closes,
  /// and `ChangeNotifier.dispose` is synchronous while [untrack] is not — so
  /// a teardown can land an untrack after this controller is gone. A disposed
  /// controller has no engines to remove and no listeners to notify, so the
  /// truthful answer is to do nothing rather than to assert.
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    unawaited(_feed?.cancel());
    _feed = null;
    super.dispose();
  }
}

/// Whether "Sync now" would ask the backend, and when not, the wait that
/// refuses it.
///
/// Three kinds, three sentences, on the terms the §8 line already uses: a
/// quota's instant is the backend's own and is stated plainly; a block's is
/// this side's estimate and carries a `~`; a throttle never refuses, so it
/// never appears here.
class WebworkManualSyncVerdict {
  final TomSyncDeferral? _refusedBy;

  const WebworkManualSyncVerdict.allowed() : _refusedBy = null;

  const WebworkManualSyncVerdict.refused(TomSyncDeferral this._refusedBy);

  bool get allowed => _refusedBy == null;

  /// The tooltip for a refused button, or null when it is allowed.
  String? get reason {
    final deferral = _refusedBy;
    if (deferral == null) return null;
    final stamp = _stamp(deferral.until);
    return switch (deferral.kind) {
      TomRateLimitKind.quota =>
        'Paused until $stamp — the remote stated the time, so asking before '
            'it would only be refused.',
      TomRateLimitKind.blocked =>
        'Blocked until ~$stamp — the remote has blocked us for issuing too '
            'many requests, and asking now would renew the block.',
      TomRateLimitKind.throttle => null,
    };
  }

  static String _stamp(DateTime at) {
    final local = at.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(local.hour)}:${two(local.minute)}';
  }
}
