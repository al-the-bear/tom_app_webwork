/// The D28 §8 sync indicator, bound to Webwork's sync controller.
///
/// The presentation and the widget are `tom_reusable_ui`'s
/// ([TomSyncPresentation], [TomSyncIndicator]); what is Webwork's is which
/// statuses are summarised — one document, one storage location (D3 §4), the
/// workspace — and where activating the indicator goes: the W11 key prompt or
/// the D5 §5 merge view.
library;

import 'package:flutter/material.dart';
import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';

import '../keys/key_prompt.dart';
import '../merge/merge_view.dart';
import '../shell/app_state.dart';
import 'sync_controller.dart';

/// The application name a sync line asks the user to keep open.
const _application = 'Webwork';

/// The presentation for one open document.
TomSyncPresentation webworkSyncPresentationForDocument(TomSyncStatus status) =>
    TomSyncPresentation.of(
      TomSyncSummary.ofStatus(
        status,
        scope: 'This document',
        applicationName: _application,
      ),
    );

/// The presentation for the workspace rollup.
TomSyncPresentation webworkSyncPresentationForWorkspace(
  WebworkAggregateSyncStatus aggregate,
) => TomSyncPresentation.of(
  _summaryOf(
    aggregate,
    scope: aggregate.documentCount == 1
        ? '1 document'
        : '${aggregate.documentCount} documents',
    offlineLocations: [
      for (final location in aggregate.offlineLocations)
        TomOfflineLocation(
          label: webworkSyncLocationLabel(location.location),
          pendingCount: location.pendingCount,
        ),
    ],
  ),
);

/// The presentation for one storage location (D3 §4): the workspace's
/// reduction over the documents stored there, under the location's name.
TomSyncPresentation webworkSyncPresentationForLocation(
  WebworkSyncLocationStatus location,
) {
  final count = location.status.documentCount;
  return TomSyncPresentation.of(
    _summaryOf(
      location.status,
      scope:
          '${location.label} '
          '(${count == 1 ? '1 document' : '$count documents'})',
    ),
  );
}

TomSyncSummary _summaryOf(
  WebworkAggregateSyncStatus aggregate, {
  required String scope,
  List<TomOfflineLocation> offlineLocations = const [],
}) => TomSyncSummary(
  scope: scope,
  state: aggregate.state,
  offline: aggregate.offline,
  pendingCount: aggregate.pendingCount,
  conflictCount: aggregate.conflictCount,
  keyRequiredCount: aggregate.keyRequiredDocuments,
  unqueuedCount: aggregate.unqueuedDocuments,
  rateLimitedUntil: aggregate.rateLimitedUntil,
  rateLimitKind: aggregate.rateLimitKind,
  lastSyncedAt: aggregate.lastSyncedAt,
  commitProgress: aggregate.commitProgress,
  uploadingCount: aggregate.uploadingDocuments,
  offlineLocations: offlineLocations,
  unsyncedCount: aggregate.dirtyDocuments,
  applicationName: _application,
);

/// Renders the sync state for one document ([locator]), one storage location
/// ([location], D3 §4), or the workspace when both are null.
///
/// Renders **nothing** when the workspace has no sync loop *and* nothing is
/// conflicted, key-blocked or uploading: a local bundle has no remote to
/// converge with, and an indicator that can never move invites the user to
/// wait for something that will not happen. The exceptions are the states
/// that will not clear themselves — a conflict a save produced, a container
/// the configured keys do not open — and a commit on the wire, which a remote
/// document makes whether or not the poll loop is armed.
class WebworkSyncIndicator extends StatelessWidget {
  /// The document to report on; null for a location or the workspace.
  final String? locator;

  /// The storage location to report on (D3 §4, [webworkSyncLocationOf]);
  /// null for a document or the workspace. At most one of the two is given.
  final String? location;

  /// Drops the label and keeps the icon — the phone's compact strip.
  final bool iconOnly;

  const WebworkSyncIndicator({
    super.key,
    this.locator,
    this.location,
    this.iconOnly = false,
  }) : assert(
         locator == null || location == null,
         'An indicator reports on a document or a location, not both.',
       );

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    if (!app.sync.isSyncing &&
        !app.sync.hasConflicts &&
        !app.sync.needsKey &&
        !app.sync.hasCommitInFlight) {
      return const SizedBox.shrink();
    }
    final presentation = _presentationFor(app);
    if (presentation == null) return const SizedBox.shrink();

    return TomSyncIndicator(
      presentation: presentation,
      iconOnly: iconOnly,
      tapKey: Key(switch ((locator, location)) {
        (final locator?, _) => 'webwork-sync-indicator-$locator',
        (_, final location?) => 'webwork-sync-location-$location',
        _ => 'webwork-sync-indicator',
      }),
      progressKey: const Key('webwork-sync-progress'),
      // A location's prompt walks every blocked container in the workspace,
      // as the workspace's does: the walk is per file already.
      onOpenKeyPrompt: () => resolveWebworkKeyBlocks(context, locator: locator),
      onOpenMergeView: () => showWebworkMergeView(context, locator: locator),
    );
  }

  TomSyncPresentation? _presentationFor(WebworkAppState app) {
    final locator = this.locator;
    final location = this.location;
    if (location != null) {
      final status = app.sync.statusForLocation(location);
      if (status == null) return null;
      return webworkSyncPresentationForLocation(status);
    }
    if (locator == null) {
      final aggregate = app.sync.aggregate;
      if (aggregate.documentCount == 0) return null;
      return webworkSyncPresentationForWorkspace(aggregate);
    }
    final status = app.sync.statusFor(locator);
    if (status == null) return null;
    return webworkSyncPresentationForDocument(status);
  }
}

/// The "Sync now" action (D28 §8), absent when there is no loop to run and
/// **disabled, with the reason, while a wait it would not ask through
/// stands**: a quota or a block. Through a throttle it stays enabled — one
/// request, and an answer retires the wait.
class WebworkSyncNowButton extends StatelessWidget {
  /// Syncs one document, or the whole workspace when null.
  final String? locator;

  const WebworkSyncNowButton({super.key, this.locator});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    if (!app.sync.isSyncing) return const SizedBox.shrink();

    // Never disabled while a cycle runs: a concurrent call folds into the
    // cycle in flight, so pressing it again costs nothing.
    final verdict = app.sync.manualSync(locator: locator);
    return IconButton(
      key: const Key('webwork-action-sync'),
      tooltip:
          verdict.reason ??
          (locator == null ? 'Sync now' : 'Sync this document now'),
      icon: const Icon(Icons.sync, size: 18),
      onPressed: verdict.allowed
          ? () => app.sync.syncNow(locator: locator)
          : null,
    );
  }
}
