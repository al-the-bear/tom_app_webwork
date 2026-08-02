/// The shell's view of D28 sync: one status per document, one aggregate, and
/// the two actions the user has (sync now, resolve conflicts).
///
/// The controller holds **no sync logic**. Every state transition it reports
/// came off [WebworkSyncScheduler.statuses], every cycle it starts is
/// [WebworkSyncEngine.syncNow], and the conflicts it routes are the ones the
/// merge already produced. What it adds is the thing core has no business
/// computing: how a workspace of documents reads as one line of text.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// One document's conflicts, with the locator that identifies them.
///
/// The merge view is section-scoped but the conflict *list* is not — a user
/// with two conflicted documents has one queue of work, not two — so the
/// locator has to travel with the conflict or the view cannot say which
/// document it is resolving.
class WebworkDocumentConflicts {
  final String locator;
  final List<WebworkMergeConflict> conflicts;

  const WebworkDocumentConflicts({
    required this.locator,
    required this.conflicts,
  });
}

/// The workspace-level rollup D28 §8 asks for alongside the per-document
/// indicators.
class WebworkAggregateSyncStatus {
  /// Documents under the scheduler's clock.
  final int documentCount;

  /// The worst state present, by the severity order in [WebworkSyncState].
  final WebworkSyncState state;

  final int dirtyDocuments;
  final int conflictedDocuments;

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

  /// When polling resumes, or null when nothing is throttled.
  final DateTime? rateLimitedUntil;

  /// The point every document is known-current as of.
  ///
  /// The **oldest** of the per-document values, and null when any document has
  /// never completed a cycle. Taking the newest would let one busy document
  /// vouch for a stale one.
  final DateTime? lastSyncedAt;

  const WebworkAggregateSyncStatus({
    required this.documentCount,
    required this.state,
    required this.dirtyDocuments,
    required this.conflictedDocuments,
    required this.conflictCount,
    required this.pendingCount,
    required this.offline,
    required this.rateLimitedUntil,
    required this.lastSyncedAt,
  });

  static const empty = WebworkAggregateSyncStatus(
    documentCount: 0,
    state: WebworkSyncState.clean,
    dirtyDocuments: 0,
    conflictedDocuments: 0,
    conflictCount: 0,
    pendingCount: 0,
    offline: false,
    rateLimitedUntil: null,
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
  /// [schedulerDeferredUntil] covers the one wait no engine can report: the
  /// batched head read was refused, so no document ever entered a cycle to
  /// record a wait of its own.
  factory WebworkAggregateSyncStatus.from(
    Iterable<WebworkSyncStatus> statuses, {
    DateTime? schedulerDeferredUntil,
  }) {
    var state = WebworkSyncState.clean;
    var documents = 0;
    var dirty = 0;
    var conflicted = 0;
    var conflictCount = 0;
    var pending = 0;
    var offline = false;
    DateTime? resumeAt = schedulerDeferredUntil;
    DateTime? oldestSync;
    var everySynced = true;

    for (final status in statuses) {
      documents++;
      if (_severity(status.state) > _severity(state)) state = status.state;
      if (status.state == WebworkSyncState.dirty) dirty++;
      if (status.conflicts.isNotEmpty) {
        conflicted++;
        conflictCount += status.conflicts.length;
      }
      pending += status.pendingCount;
      offline = offline || status.offline;

      final until = status.rateLimitedUntil;
      if (until != null && (resumeAt == null || until.isAfter(resumeAt))) {
        resumeAt = until;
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
      documentCount: documents,
      state: state,
      dirtyDocuments: dirty,
      conflictedDocuments: conflicted,
      conflictCount: conflictCount,
      pendingCount: pending,
      offline: offline,
      rateLimitedUntil: resumeAt,
      lastSyncedAt: everySynced ? oldestSync : null,
    );
  }

  bool get hasConflicts => conflictCount > 0;
  bool get isRateLimited => rateLimitedUntil != null;

  /// The rollup's precedence order.
  ///
  /// `conflicted` first because it is the only state that needs a person.
  /// `syncing` above `dirty` because it is the only one that is *moving*: in a
  /// workspace where something is always dirty, ranking dirty higher would mean
  /// the activity indicator never once appears.
  static int _severity(WebworkSyncState state) => switch (state) {
        WebworkSyncState.clean => 0,
        WebworkSyncState.dirty => 1,
        WebworkSyncState.syncing => 2,
        WebworkSyncState.conflicted => 3,
      };
}

/// Binds the D4 shell to the D28 loop.
///
/// Constructed **without** a scheduler for a purely local workspace, in which
/// case [isSyncing] is false and every status is null. That is a real
/// configuration, not a degenerate one: a bundle on the local filesystem has no
/// remote to converge with, and the shell must not show a sync indicator that
/// can never move.
class WebworkSyncController extends ChangeNotifier {
  final WebworkSyncScheduler? scheduler;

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

  final Map<String, WebworkSyncStatus> _statuses = {};
  StreamSubscription<WebworkSyncStatus>? _feed;

  WebworkSyncController({this.scheduler, this.persistSettings}) {
    final source = scheduler;
    if (source == null) return;
    for (final engine in source.engines) {
      _statuses[engine.open.locator] = engine.status;
    }
    _feed = source.statuses.listen((status) {
      _statuses[status.locator] = status;
      notifyListeners();
    });
  }

  /// Whether this workspace has a sync loop at all.
  bool get isSyncing => scheduler != null;

  /// Whether the loop is currently armed — false when `sync.enabled` is off.
  bool get isPolling => scheduler?.isPolling ?? false;

  WebworkSyncSettings get settings =>
      scheduler?.settings ?? WebworkSyncSettings.defaults;

  WebworkSyncStatus? statusFor(String locator) => _statuses[locator];

  /// Every tracked document's status, by locator.
  Map<String, WebworkSyncStatus> get statuses => Map.unmodifiable(_statuses);

  /// Takes an engine's status straight off the engine.
  ///
  /// The stream feed is how the controller hears about state it did *not*
  /// cause — a timer tick, a cycle finishing. For a transition this controller
  /// just performed, waiting for the broadcast echo would leave the very next
  /// read stale, so an action that returns has already published its result.
  void _absorb(WebworkSyncEngine? engine) {
    if (engine == null) return;
    _statuses[engine.open.locator] = engine.status;
  }

  // ── Membership ──────────────────────────────────────────────────────────

  /// Puts an open document under the loop.
  ///
  /// The engine is built here rather than by the caller so that the direction
  /// and the journal come from one place; a caller that builds its own engine
  /// and hands it to the scheduler is also welcome to, since
  /// [WebworkSyncScheduler.add] applies the settings either way.
  WebworkSyncEngine? track(
    WebworkOpenDocument open, {
    WebworkCommitJournal? journal,
  }) {
    final source = scheduler;
    if (source == null) return null;
    final existing = source.engineFor(open.locator);
    if (existing != null) return existing;
    final engine = WebworkSyncEngine(
      store: source.store,
      open: open,
      journal: journal,
      pollInterval: source.pollInterval,
    );
    source.add(engine);
    _absorb(engine);
    notifyListeners();
    return engine;
  }

  /// Takes a closed document off the loop and drops its status.
  Future<void> untrack(String locator) async {
    final source = scheduler;
    if (source == null) return;
    final engine = source.engineFor(locator);
    await source.remove(locator);
    await engine?.dispose();
    _statuses.remove(locator);
    notifyListeners();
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
      final engine = source.engineFor(locator);
      await engine?.syncNow();
      _absorb(engine);
    }
    notifyListeners();
  }

  /// Flags conflicts a **save** produced, so they reach the same place a sync
  /// cycle's do.
  ///
  /// D1 §8.4 records come out of `WebworkSaveResult.conflicts` whenever a save
  /// lost a CAS race and had to converge — an event that happens on a purely
  /// local bundle exactly as it does under the loop. Routing both through here
  /// is what makes D28 §8's "adds no new conflict UI" structural rather than a
  /// convention: there is one flagged set, one count in the status line, and
  /// one D5 §5 view.
  void recordConflicts(String locator, Iterable<WebworkMergeConflict> found) {
    if (found.isEmpty) return;
    final engine = scheduler?.engineFor(locator);
    if (engine != null) {
      engine.recordConflicts(found);
      _absorb(engine);
    } else {
      // No engine — this workspace has no remote to converge with. The status
      // the engine *would* have published is synthesized instead, so every
      // reader downstream (aggregate, indicator, merge view) keeps working off
      // one shape and none of them needs a local-only branch.
      final prior = _statuses[locator];
      _statuses[locator] = WebworkSyncStatus(
        locator: locator,
        state: WebworkSyncState.conflicted,
        pendingCount: prior?.pendingCount ?? 0,
        conflicts: [...?prior?.conflicts, ...found],
        offline: false,
        lastSyncedAt: prior?.lastSyncedAt,
        lastError: null,
      );
    }
    notifyListeners();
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

  /// Clears flags from a status this controller synthesized in
  /// [recordConflicts] because no engine owns the document.
  void _retireSynthesized(String locator, String? sectionId) {
    final prior = _statuses[locator];
    if (prior == null) return;
    final remaining = sectionId == null
        ? const <WebworkMergeConflict>[]
        : [
            for (final conflict in prior.conflicts)
              if (conflict.sectionId != sectionId) conflict,
          ];
    if (remaining.isEmpty) {
      // Nothing left to say about a document with no loop: drop the row rather
      // than leave a permanent `clean` status implying a remote it never had.
      _statuses.remove(locator);
      return;
    }
    _statuses[locator] = WebworkSyncStatus(
      locator: locator,
      state: WebworkSyncState.conflicted,
      pendingCount: prior.pendingCount,
      conflicts: remaining,
      offline: prior.offline,
      lastSyncedAt: prior.lastSyncedAt,
      lastError: prior.lastError,
    );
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
    scheduler?.applySettings(settings);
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

  WebworkAggregateSyncStatus get aggregate =>
      WebworkAggregateSyncStatus.from(
        _statuses.values,
        schedulerDeferredUntil: scheduler?.deferredUntil,
      );

  @override
  void dispose() {
    _feed?.cancel();
    _feed = null;
    super.dispose();
  }
}
