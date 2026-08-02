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

import '../merge/merge_view.dart';
import '../shell/app_state.dart';
import 'sync_presentation.dart';

/// Renders the sync state for one document, or for the workspace when
/// [locator] is null.
///
/// Renders **nothing** when the workspace has no sync loop *and* nothing is
/// conflicted. A local bundle has no remote to converge with, and an indicator
/// that can never move is worse than no indicator: it invites the user to wait
/// for something that will not happen. A conflict is the exception — a save
/// that had to merge produces D1 §8.4 records with or without a loop, and that
/// is precisely the state that will not clear itself.
class WebworkSyncIndicator extends StatelessWidget {
  /// The document to report on; null for the workspace aggregate.
  final String? locator;

  /// Drops the label and keeps the icon — the phone's compact strip.
  final bool iconOnly;

  const WebworkSyncIndicator({super.key, this.locator, this.iconOnly = false});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    if (!app.sync.isSyncing && !app.sync.hasConflicts) {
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
        key: Key('webwork-sync-indicator${locator == null ? '' : '-$locator'}'),
        onTap: presentation.opensMergeView
            ? () => showWebworkMergeView(context, locator: locator)
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: row,
        ),
      ),
    );
  }

  WebworkSyncPresentation? _presentationFor(WebworkAppState app) {
    final locator = this.locator;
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

/// The "Sync now" action (D28 §8), disabled when there is no loop to run.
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
    return IconButton(
      key: const Key('webwork-action-sync'),
      tooltip: locator == null ? 'Sync now' : 'Sync this document now',
      icon: const Icon(Icons.sync, size: 18),
      onPressed: () => app.sync.syncNow(locator: locator),
    );
  }
}
