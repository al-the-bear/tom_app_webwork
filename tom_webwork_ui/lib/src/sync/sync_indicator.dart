/// The D28 §8 sync indicator: one per open document plus a workspace
/// aggregate, and the click that routes a `conflicted` state to the D5 §5
/// merge view.
///
/// Both scopes are the same widget over the same
/// [WebworkSyncPresentation] — the difference between "this document is
/// offline" and "the workspace is offline" is which status was rolled up, not
/// how it looks or what clicking it does.
library;

import 'package:flutter/material.dart';

import '../keys/key_prompt.dart';
import '../merge/merge_view.dart';
import '../shell/app_state.dart';
import 'sync_controller.dart';
import 'sync_presentation.dart';

/// Renders the sync state for one document ([locator]), one storage location
/// ([location], D3 §4), or the workspace when both are null.
///
/// Renders **nothing** when the workspace has no sync loop *and* nothing is
/// conflicted, key-blocked, or uploading. A local bundle has no remote to converge with,
/// and an indicator that can never move is worse than no indicator: it invites
/// the user to wait for something that will not happen. The two exceptions are
/// the two states that will not clear themselves — a conflict, which a save
/// produces as D1 §8.4 records with or without a loop, and a container the
/// configured keys do not open (D28 §9), whose loop has stopped and will not
/// restart until a person supplies the key. The third is a commit on the wire
/// (D28 §8): a document on a remote backend saves in seconds whether or not
/// the poll loop is armed, so gating this on the loop would hide the only sign
/// of a 27-second upload from anyone who had turned sync off.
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
  }) : assert(locator == null || location == null,
            'An indicator reports on a document or a location, not both.');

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

    final color = presentation.color(context);
    final style = Theme.of(context)
        .textTheme
        .labelSmall
        ?.copyWith(color: color);

    // The label ellipsizes when — and only when — the caller has bounded us.
    // "Offline — 12 pending changes" is a legitimate label and the status line
    // is one fixed-height row, so the text has to be able to give way; but the
    // same widget also sits in unbounded rows (the phone strip), where a
    // `Flexible` would assert instead of laying out. Asking the incoming
    // constraints is the difference between the two, and it is the only thing
    // that distinguishes them.
    final row = LayoutBuilder(
      builder: (context, constraints) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (presentation.progress case final fraction?)
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                key: const Key('webwork-sync-progress'),
                value: fraction,
                strokeWidth: 2,
                color: color,
              ),
            )
          else
            Icon(presentation.icon, size: 14, color: color),
          if (!iconOnly) ...[
            const SizedBox(width: 4),
            if (constraints.maxWidth.isFinite)
              Flexible(
                child: Text(
                  presentation.label,
                  style: style,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              )
            else
              Text(presentation.label, style: style),
          ],
        ],
      ),
    );

    return Tooltip(
      message: presentation.tooltip,
      child: InkWell(
        key: Key(switch ((locator, location)) {
          (final locator?, _) => 'webwork-sync-indicator-$locator',
          (_, final location?) => 'webwork-sync-location-$location',
          _ => 'webwork-sync-indicator',
        }),
        onTap: switch (presentation) {
          // The key prompt before the merge view, in the same order and for the
          // same reason as D28 §9 puts them: a container that will not open has
          // no plaintext sections to merge, so offering the merge view first
          // would offer the step that cannot run.
          // A location's prompt walks every blocked container in the
          // workspace, as the workspace's does: the walk is per file already.
          WebworkSyncPresentation(opensKeyPrompt: true) => () =>
              resolveWebworkKeyBlocks(context, locator: locator),
          WebworkSyncPresentation(opensMergeView: true) => () =>
              showWebworkMergeView(context, locator: locator),
          _ => null,
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: row,
        ),
      ),
    );
  }

  WebworkSyncPresentation? _presentationFor(WebworkAppState app) {
    final locator = this.locator;
    final location = this.location;
    if (location != null) {
      final status = app.sync.statusForLocation(location);
      if (status == null) return null;
      return WebworkSyncPresentation.forLocation(status);
    }
    if (locator == null) {
      final aggregate = app.sync.aggregate;
      if (aggregate.documentCount == 0) return null;
      return WebworkSyncPresentation.forWorkspace(aggregate);
    }
    final status = app.sync.statusFor(locator);
    if (status == null) return null;
    return WebworkSyncPresentation.forDocument(status);
  }
}

/// The "Sync now" action (D28 §8), absent when there is no loop to run and
/// **disabled, with the reason, while a wait it would not ask through
/// stands** (D28 §4 as amended, woneprpd86): a quota or a block. Through a
/// throttle it stays enabled — one request, and an answer retires the wait.
class WebworkSyncNowButton extends StatelessWidget {
  /// Syncs one document, or the whole workspace when null.
  final String? locator;

  const WebworkSyncNowButton({super.key, this.locator});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    if (!app.sync.isSyncing) return const SizedBox.shrink();

    // Never disabled while a cycle runs: `WebworkSyncEngine.syncNow` folds a
    // concurrent call into the in-flight cycle, so pressing it again costs
    // nothing — whereas greying it out because *one* document is busy would
    // deny the action for every other document in the workspace.
    final verdict = app.sync.manualSync(locator: locator);
    return IconButton(
      key: const Key('webwork-action-sync'),
      tooltip: verdict.reason ??
          (locator == null ? 'Sync now' : 'Sync this document now'),
      icon: const Icon(Icons.sync, size: 18),
      onPressed:
          verdict.allowed ? () => app.sync.syncNow(locator: locator) : null,
    );
  }
}
