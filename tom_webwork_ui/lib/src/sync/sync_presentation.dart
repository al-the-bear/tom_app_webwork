/// How a sync state reads to a person (D28 §8, shell §2.3 "Storage state" and
/// "Merge state").
///
/// A pure value, computed by a pure function, deliberately separate from the
/// widget that shows it. Every line here is a claim the user will act on —
/// "offline", "3 pending changes", "2 conflicts" — and a claim that can be
/// wrong should be testable without pumping a frame.
library;

import 'package:flutter/material.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'sync_controller.dart';

/// How much the state wants from the user, which is what the colour encodes.
enum WebworkSyncTone {
  /// Nothing to do.
  idle,

  /// Something is moving on its own.
  working,

  /// Not converged, and it will not converge unaided.
  attention,

  /// Needs a person.
  problem,
}

/// The icon, label and tooltip for one sync state.
class WebworkSyncPresentation {
  final IconData icon;

  /// The short form for the status line.
  final String label;

  /// The long form, with the detail the short form had to drop.
  final String tooltip;

  final WebworkSyncTone tone;

  /// Whether activating the indicator should open the D5 §5 merge view.
  final bool opensMergeView;

  /// Whether activating the indicator should open the W11 key prompt.
  ///
  /// Mutually exclusive with [opensMergeView] by construction — the branch
  /// order below picks exactly one — so the indicator never has to decide which
  /// of two offered actions it meant.
  final bool opensKeyPrompt;

  /// How far the in-flight commit has got, in `[0, 1]`, or null when nothing
  /// is on the wire.
  ///
  /// The indicator renders it as a determinate ring **in place of** [icon],
  /// which is why it is a proportion and not a widget: the status line is one
  /// fixed-height row, and the 14 px the icon already occupies is the space
  /// there is.
  final double? progress;

  const WebworkSyncPresentation({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.tone,
    this.opensMergeView = false,
    this.opensKeyPrompt = false,
    this.progress,
  });

  /// The presentation for one open document.
  factory WebworkSyncPresentation.forDocument(WebworkSyncStatus status) =>
      WebworkSyncPresentation._of(
        state: status.state,
        offline: status.offline,
        pendingCount: status.pendingCount,
        conflictCount: status.conflicts.length,
        keyRequiredCount: status.needsKey ? 1 : 0,
        unqueuedCount: status.isUnqueued ? 1 : 0,
        rateLimitedUntil: status.rateLimitedUntil,
        rateLimitKind: status.rateLimitKind,
        lastSyncedAt: status.lastSyncedAt,
        scope: 'This document',
        commitProgress: status.commitProgress,
        uploadingCount: status.commitProgress == null ? 0 : 1,
      );

  /// The presentation for the workspace rollup.
  factory WebworkSyncPresentation.forWorkspace(
    WebworkAggregateSyncStatus aggregate,
  ) => WebworkSyncPresentation._of(
    state: aggregate.state,
    offline: aggregate.offline,
    pendingCount: aggregate.pendingCount,
    conflictCount: aggregate.conflictCount,
    keyRequiredCount: aggregate.keyRequiredDocuments,
    unqueuedCount: aggregate.unqueuedDocuments,
    rateLimitedUntil: aggregate.rateLimitedUntil,
    rateLimitKind: aggregate.rateLimitKind,
    lastSyncedAt: aggregate.lastSyncedAt,
    scope: aggregate.documentCount == 1
        ? '1 document'
        : '${aggregate.documentCount} documents',
    commitProgress: aggregate.commitProgress,
    uploadingCount: aggregate.uploadingDocuments,
    offlineLocations: aggregate.offlineLocations,
    unsyncedDocuments: aggregate.dirtyDocuments,
  );

  /// The presentation for one storage location (D3 §4): the same reduction
  /// as the workspace's, over the documents stored there, under the
  /// location's name.
  factory WebworkSyncPresentation.forLocation(
    WebworkSyncLocationStatus location,
  ) {
    final aggregate = location.status;
    final count = aggregate.documentCount;
    return WebworkSyncPresentation._of(
      state: aggregate.state,
      offline: aggregate.offline,
      pendingCount: aggregate.pendingCount,
      conflictCount: aggregate.conflictCount,
      keyRequiredCount: aggregate.keyRequiredDocuments,
      unqueuedCount: aggregate.unqueuedDocuments,
      rateLimitedUntil: aggregate.rateLimitedUntil,
      rateLimitKind: aggregate.rateLimitKind,
      lastSyncedAt: aggregate.lastSyncedAt,
      scope: '${location.label} '
          '(${count == 1 ? '1 document' : '$count documents'})',
      commitProgress: aggregate.commitProgress,
      uploadingCount: aggregate.uploadingDocuments,
      unsyncedDocuments: aggregate.dirtyDocuments,
    );
  }

  /// `owner/repo: offline — 2 pending changes` — one storage location's line
  /// in a rollup's tooltip (D3 §4).
  static String _offlineLocationLine(WebworkOfflineLocation location) {
    final n = location.pendingCount;
    final pending = n == 0
        ? ''
        : ' — ${n == 1 ? '1 pending change' : '$n pending changes'}';
    return '${webworkSyncLocationLabel(location.location)}: offline$pending';
  }

  /// The one mapping, shared by both scopes.
  ///
  /// The order of the branches *is* the design. A key-blocked container comes
  /// first because it is the only state in which the loop has *stopped*: D28 §9
  /// suspends the cycle before merge, so nothing else the indicator could say
  /// about that container is still being updated, and every other claim would
  /// be a stale one. `conflicted` comes next because it is the only remaining
  /// state that will not resolve itself. `syncing` comes before `offline`
  /// because a cycle in flight has not yet reported, and the `offline` flag on
  /// it is the *previous* cycle's verdict — showing it would be telling the
  /// user about a failure that may already be over.
  ///
  /// `offline` then precedes `rateLimitedUntil`, and that is safe for opposite
  /// reasons at the two scopes. For **one document** they cannot co-occur: a
  /// transport verdict is assigned totally (`WebworkSyncEngine._verdict`), so
  /// a wait always retracts the outage that preceded it, and the branch order
  /// is never reached with both set. For the **workspace rollup** they can
  /// co-occur, across different documents — and there the order is the right
  /// one: an outage on one backend is a problem the user can act on, whereas a
  /// wait on another is a delay they cannot, so the actionable half wins the
  /// one line the status bar has.
  factory WebworkSyncPresentation._of({
    required WebworkSyncState state,
    required bool offline,
    required int pendingCount,
    required int conflictCount,
    required int keyRequiredCount,
    int unqueuedCount = 0,
    required DateTime? rateLimitedUntil,
    required TomRateLimitKind? rateLimitKind,
    required DateTime? lastSyncedAt,
    required String scope,
    TomCommitProgress? commitProgress,
    int uploadingCount = 0,
    List<WebworkOfflineLocation> offlineLocations = const [],
    int? unsyncedDocuments,
  }) {
    final since = lastSyncedAt == null
        ? 'Never synced'
        : 'Last synced ${_stamp(lastSyncedAt)}';
    final pending = pendingCount == 1
        ? '1 pending change'
        : '$pendingCount pending changes';

    if (keyRequiredCount > 0) {
      // Counted, not flagged: constraint 7 gives every KDBX file its own key,
      // so the workspace rollup has to say how many prompts the user is in for
      // rather than imply one will do.
      final files = keyRequiredCount == 1
          ? '1 file'
          : '$keyRequiredCount files';
      return WebworkSyncPresentation(
        icon: Icons.key_off_outlined,
        label: keyRequiredCount == 1 ? 'Key required' : '$files need a key',
        tooltip:
            '$scope: $files cannot be opened with the configured keys, so '
            'syncing is paused before merge. Click to supply the key.',
        tone: WebworkSyncTone.problem,
        opensKeyPrompt: true,
      );
    }

    // Second, because it is the one state in which work exists in a single
    // place and that place is this window: the commit reached neither the
    // remote nor the device's queue (D3 §4). Nothing is lost while the app
    // stays open, and closing it is what would lose it — so it outranks a
    // conflict, which loses nothing by waiting.
    if (unqueuedCount > 0) {
      final documents = unqueuedCount == 1
          ? 'This document has'
          : '$unqueuedCount documents have';
      return WebworkSyncPresentation(
        icon: Icons.save_as_outlined,
        label: 'Changes not saved on this device',
        tooltip:
            '$scope: offline, and this device could not store the changes '
            'for later. $documents changes that exist only in the open window; '
            'they are sent when the remote can be reached. Keep Webwork open '
            'until then.',
        tone: WebworkSyncTone.problem,
      );
    }

    if (state == WebworkSyncState.conflicted) {
      final conflicts = conflictCount == 1
          ? '1 conflict'
          : '$conflictCount conflicts';
      return WebworkSyncPresentation(
        icon: Icons.merge_type,
        label: conflicts,
        tooltip: '$scope: $conflicts to resolve. Click to open the merge view.',
        tone: WebworkSyncTone.problem,
        opensMergeView: true,
      );
    }

    // Above `syncing`, because an upload in flight is a *more specific* form
    // of it and the more specific claim is the one worth the single line.
    // Below the two stopped states for the reason they lead: a person is
    // needed there, and nobody is needed here.
    if (uploadingCount > 1) {
      return WebworkSyncPresentation(
        icon: Icons.cloud_upload,
        label: 'Saving $uploadingCount documents',
        tooltip: '$scope: $uploadingCount documents are uploading. $since.',
        tone: WebworkSyncTone.working,
      );
    }

    if (commitProgress != null) {
      final detail = _uploadDetail(commitProgress);
      return WebworkSyncPresentation(
        icon: Icons.cloud_upload,
        label: 'Saving — $detail',
        tooltip:
            '$scope: uploading $detail. Nothing is visible to anyone '
            'else until the whole save lands.',
        tone: WebworkSyncTone.working,
        progress: commitProgress.fraction,
      );
    }

    if (state == WebworkSyncState.syncing) {
      return WebworkSyncPresentation(
        icon: Icons.sync,
        label: 'Syncing…',
        tooltip: '$scope: sync in progress. $since.',
        tone: WebworkSyncTone.working,
      );
    }

    if (offline) {
      // D3 §4: per storage location. A rollup over several names each one
      // and what waits for it, so the line says *which* remote holds the work
      // back; the label stays the total, because the status bar has one line.
      final where = offlineLocations.length < 2
          ? ''
          : '${offlineLocations.map(_offlineLocationLine).join('; ')}. ';
      final unreachable = offlineLocations.length < 2
          ? 'the remote is unreachable'
          : '${offlineLocations.length} storage locations are unreachable';
      return WebworkSyncPresentation(
        icon: Icons.cloud_off_outlined,
        label: pendingCount > 0 ? 'Offline — $pending' : 'Offline',
        tooltip:
            '$scope: $unreachable. $where'
            '${pendingCount > 0 ? '$pending queued. ' : ''}$since.',
        tone: WebworkSyncTone.attention,
      );
    }

    if (rateLimitedUntil != null) {
      return _rateLimited(
        until: rateLimitedUntil,
        kind: rateLimitKind,
        scope: scope,
        since: since,
      );
    }

    if (state == WebworkSyncState.dirty) {
      // A rollup ([unsyncedDocuments] given) counts documents, not changes:
      // the status line shows it beside the active document's own indicator,
      // and the document's "Unsynced changes" or "N pending changes" repeated
      // there word for word would say nothing the reader did not already see.
      if (unsyncedDocuments != null) {
        final documents = unsyncedDocuments == 1
            ? '1 document'
            : '$unsyncedDocuments documents';
        final queued = pendingCount > 0 ? ' $pending in all.' : '';
        return WebworkSyncPresentation(
          icon: Icons.cloud_upload_outlined,
          label: '$documents unsynced',
          tooltip: '$scope: $documents with changes waiting for the next '
              'cycle.$queued $since.',
          tone: WebworkSyncTone.idle,
        );
      }
      return WebworkSyncPresentation(
        icon: Icons.cloud_upload_outlined,
        label: pendingCount > 0 ? pending : 'Unsynced changes',
        tooltip: '$scope: changes are waiting for the next cycle. $since.',
        tone: WebworkSyncTone.idle,
      );
    }

    return WebworkSyncPresentation(
      icon: Icons.cloud_done_outlined,
      label: 'Synced',
      tooltip: '$scope: up to date. $since.',
      tone: WebworkSyncTone.idle,
    );
  }

  /// The one line for a rate-limited remote (D28 §4, §8).
  ///
  /// Three renderings, because the three limits are three different situations
  /// for the person reading the line, and a single "Paused until T" was right
  /// for only one of them:
  ///
  ///  * **quota** — the backend stated the reset, so the clock time is a fact
  ///    and naming it is the most useful thing the line can do;
  ///  * **throttle** — clears on the scale of a minute, and the instant is one
  ///    the storage layer *chose* (woneprpb36). Printing it to the minute
  ///    claims a precision nobody has, about a wait that will be over before a
  ///    user has finished reading it, so the line says the loop is retrying
  ///    and leaves the time out;
  ///  * **blocked** — clears on the scale of minutes, and the
  ///    instant is chosen too. Here the time *is* worth saying, because the
  ///    honest answer to it is "come back later" rather than "wait" — so it is
  ///    said with a `~`, which is what distinguishes an estimate from the
  ///    quota's fact.
  ///
  /// A null kind renders as the quota case. That is the shape of a backend
  /// that reported a limit without saying which — the conservative reading,
  /// since it neither invents a block nor hides a time somebody stated.
  static WebworkSyncPresentation _rateLimited({
    required DateTime until,
    required TomRateLimitKind? kind,
    required String scope,
    required String since,
  }) {
    switch (kind) {
      case TomRateLimitKind.throttle:
        return WebworkSyncPresentation(
          icon: Icons.hourglass_top,
          label: 'Throttled — retrying',
          tooltip:
              '$scope: the remote is throttling our request rate. '
              'Polling backs off and resumes on its own, shortly. $since.',
          tone: WebworkSyncTone.attention,
        );
      case TomRateLimitKind.blocked:
        return WebworkSyncPresentation(
          icon: Icons.hourglass_bottom,
          label: 'Blocked until ~${_stamp(until)}',
          tooltip:
              '$scope: the remote has blocked us for issuing too many '
              'requests at once. Polling resumes around ${_stamp(until)} — '
              'the time is our estimate, not the remote\'s. $since.',
          tone: WebworkSyncTone.attention,
        );
      case TomRateLimitKind.quota:
      case null:
        return WebworkSyncPresentation(
          icon: Icons.hourglass_bottom,
          label: 'Paused until ${_stamp(until)}',
          tooltip:
              '$scope: the remote is rate-limiting us; polling resumes at '
              '${_stamp(until)}. $since.',
          tone: WebworkSyncTone.attention,
        );
    }
  }

  /// What the one line says about an upload.
  ///
  /// Names the object in flight when there is one, because for the case that
  /// motivated all of this — a single D21 asset near the blob ceiling — the
  /// proportion does not move for ~27 s and the name is the whole of the
  /// information. When nothing is in flight the blobs are up and the tree,
  /// commit and ref steps are running, which is "finishing" and not "done".
  static String _uploadDetail(TomCommitProgress progress) {
    final path = progress.currentPath;
    if (path == null) return 'finishing';
    final size = _megabytes(progress.currentBytes);
    if (progress.objectsTotal <= 1) return '$path ($size)';
    return '$path, '
        '${progress.objectsCompleted + 1} of ${progress.objectsTotal}';
  }

  static String _megabytes(int bytes) =>
      '${(bytes / 1000000).toStringAsFixed(1)} MB';

  /// Resolves [tone] against a theme.
  Color color(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return switch (tone) {
      WebworkSyncTone.idle => scheme.onSurfaceVariant,
      WebworkSyncTone.working => scheme.primary,
      WebworkSyncTone.attention => scheme.tertiary,
      WebworkSyncTone.problem => scheme.error,
    };
  }

  static String _stamp(DateTime at) {
    final local = at.toLocal();
    final h = local.hour.toString().padLeft(2, '0');
    final m = local.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }
}
