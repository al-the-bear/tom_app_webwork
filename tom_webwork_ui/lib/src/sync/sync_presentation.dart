/// How a sync state reads to a person (D28 §8, shell §2.3 "Storage state" and
/// "Merge state").
///
/// A pure value, computed by a pure function, deliberately separate from the
/// widget that shows it. Every line here is a claim the user will act on —
/// "offline", "3 pending changes", "2 conflicts" — and a claim that can be
/// wrong should be testable without pumping a frame.
library;

import 'package:flutter/material.dart';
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

  const WebworkSyncPresentation({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.tone,
    this.opensMergeView = false,
    this.opensKeyPrompt = false,
  });

  /// The presentation for one open document.
  factory WebworkSyncPresentation.forDocument(WebworkSyncStatus status) =>
      WebworkSyncPresentation._of(
        state: status.state,
        offline: status.offline,
        pendingCount: status.pendingCount,
        conflictCount: status.conflicts.length,
        keyRequiredCount: status.needsKey ? 1 : 0,
        rateLimitedUntil: status.rateLimitedUntil,
        lastSyncedAt: status.lastSyncedAt,
        scope: 'This document',
      );

  /// The presentation for the workspace rollup.
  factory WebworkSyncPresentation.forWorkspace(
    WebworkAggregateSyncStatus aggregate,
  ) =>
      WebworkSyncPresentation._of(
        state: aggregate.state,
        offline: aggregate.offline,
        pendingCount: aggregate.pendingCount,
        conflictCount: aggregate.conflictCount,
        keyRequiredCount: aggregate.keyRequiredDocuments,
        rateLimitedUntil: aggregate.rateLimitedUntil,
        lastSyncedAt: aggregate.lastSyncedAt,
        scope: aggregate.documentCount == 1
            ? '1 document'
            : '${aggregate.documentCount} documents',
      );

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
    required DateTime? rateLimitedUntil,
    required DateTime? lastSyncedAt,
    required String scope,
  }) {
    final since = lastSyncedAt == null
        ? 'never synced'
        : 'last synced ${_stamp(lastSyncedAt)}';
    final pending = pendingCount == 1
        ? '1 pending change'
        : '$pendingCount pending changes';

    if (keyRequiredCount > 0) {
      // Counted, not flagged: constraint 7 gives every KDBX file its own key,
      // so the workspace rollup has to say how many prompts the user is in for
      // rather than imply one will do.
      final files =
          keyRequiredCount == 1 ? '1 file' : '$keyRequiredCount files';
      return WebworkSyncPresentation(
        icon: Icons.key_off_outlined,
        label: keyRequiredCount == 1 ? 'Key required' : '$files need a key',
        tooltip: '$scope: $files cannot be opened with the configured keys, so '
            'syncing is paused before merge. Click to supply the key.',
        tone: WebworkSyncTone.problem,
        opensKeyPrompt: true,
      );
    }

    if (state == WebworkSyncState.conflicted) {
      final conflicts =
          conflictCount == 1 ? '1 conflict' : '$conflictCount conflicts';
      return WebworkSyncPresentation(
        icon: Icons.merge_type,
        label: conflicts,
        tooltip: '$scope: $conflicts to resolve. Click to open the merge view.',
        tone: WebworkSyncTone.problem,
        opensMergeView: true,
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
      return WebworkSyncPresentation(
        icon: Icons.cloud_off_outlined,
        label: pendingCount > 0 ? 'Offline — $pending' : 'Offline',
        tooltip: '$scope: the remote is unreachable. '
            '${pendingCount > 0 ? '$pending queued. ' : ''}$since.',
        tone: WebworkSyncTone.attention,
      );
    }

    if (rateLimitedUntil != null) {
      return WebworkSyncPresentation(
        icon: Icons.hourglass_bottom,
        label: 'Paused until ${_stamp(rateLimitedUntil)}',
        tooltip: '$scope: the remote is rate-limiting us; polling resumes at '
            '${_stamp(rateLimitedUntil)}. $since.',
        tone: WebworkSyncTone.attention,
      );
    }

    if (state == WebworkSyncState.dirty) {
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
