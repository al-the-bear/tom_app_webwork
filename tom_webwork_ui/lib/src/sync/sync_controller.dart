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

  bool get hasConflicts => conflictCount > 0;
  bool get isRateLimited => rateLimitedUntil != null;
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

  final Map<String, WebworkSyncStatus> _statuses = {};
  StreamSubscription<WebworkSyncStatus>? _feed;

  WebworkSyncController({this.scheduler}) {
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
    _statuses[open.locator] = engine.status;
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
    } else {
      await source.engineFor(locator)?.syncNow();
    }
    notifyListeners();
  }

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
    if (sectionId == null) {
      engine?.clearConflicts();
    } else {
      engine?.clearConflict(sectionId);
    }
    notifyListeners();
  }

  // ── Settings ────────────────────────────────────────────────────────────

  /// Adopts a new D3 §1.2 `sync` group, live.
  void applySettings(WebworkSyncSettings settings) {
    scheduler?.applySettings(settings);
    notifyListeners();
  }

  // ── Aggregate ───────────────────────────────────────────────────────────

  WebworkAggregateSyncStatus get aggregate {
    if (_statuses.isEmpty) return WebworkAggregateSyncStatus.empty;

    var state = WebworkSyncState.clean;
    var dirty = 0;
    var conflicted = 0;
    var conflictCount = 0;
    var pending = 0;
    var offline = false;
    DateTime? resumeAt;
    DateTime? oldestSync;
    var everySynced = true;

    for (final status in _statuses.values) {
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

    // The scheduler's own deferral covers the case no engine can report: the
    // batched head read was refused, so no document ever entered a cycle to
    // record a wait of its own.
    final schedulerDefer = scheduler?.deferredUntil;
    if (schedulerDefer != null &&
        (resumeAt == null || schedulerDefer.isAfter(resumeAt))) {
      resumeAt = schedulerDefer;
    }

    return WebworkAggregateSyncStatus(
      documentCount: _statuses.length,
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

  /// The aggregate's precedence order.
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

  @override
  void dispose() {
    _feed?.cancel();
    _feed = null;
    super.dispose();
  }
}
