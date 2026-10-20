/// The D4 status-line surface for D11 §7.3 undelivered annotation writes.
///
/// A separate indicator from `WebworkSyncIndicator` rather than a new branch
/// inside it, because it reports a different fact. Document sync being offline
/// says the *document* has not reached its remote; this says an *annotation*
/// reached the offline journal instead of the backend — which can happen while
/// the document itself is perfectly in sync (a local bundle in a GitHub-hosted
/// folder is exactly that case). Folding them into one status would force a
/// choice between two true statements.
///
/// It renders nothing at zero. §7.3 makes `flush()` succeed once a write is
/// journalled, so the normal state is "no failures", and an indicator that is
/// always present but usually blank trains the eye to ignore it.
library;

import 'package:flutter/material.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'annotation_controller.dart';
import 'backend_prose.dart';

/// What the indicator says: the label, the tooltip's first paragraph, whether
/// it is a wait rather than a failure, and whether selecting it would send
/// anything.
typedef WebworkAnnotationIndicatorText = ({
  String label,
  String tooltip,
  bool waiting,
  bool canRetry,
});

/// The indicator's words for [count] held sections, given the [pause] the
/// folders are waiting out (D11 §7.3).
///
/// A rate limit is said as a wait, in the three ways the D28 §8 line says one:
/// a quota's reset is GitHub's own instant and is named; a throttle clears in
/// about a minute and the line says it is retrying; a block's instant is our
/// estimate and is said with a `~`. Anything else is the undelivered write it
/// always was.
///
/// Selecting it retries only where a retry can send: through a throttle, not
/// through a quota or a block, which the store waits out — the line the D28 §8
/// "Sync now" draws. A control that does nothing when pressed teaches nothing
/// about when it would work.
WebworkAnnotationIndicatorText webworkAnnotationIndicatorText({
  required int count,
  required WebworkAnnotationPause? pause,
}) {
  if (pause == null) {
    return (
      label: '$count undelivered',
      tooltip:
          'Annotation changes are saved locally and have not reached '
          'the backend yet. Select to try again.',
      waiting: false,
      canRetry: true,
    );
  }
  final at = _clock(pause.until);
  return switch (pause.kind) {
    TomRateLimitKind.throttle => (
      label: '$count waiting — retrying',
      tooltip:
          'GitHub is throttling our request rate. The annotation '
          'changes are saved locally and are sent on their own, shortly. '
          'Select to try now.',
      waiting: true,
      canRetry: true,
    ),
    TomRateLimitKind.blocked => (
      label: '$count waiting until ~$at',
      tooltip:
          'GitHub has paused new comments and issues from this '
          'account for a while. The annotation changes are saved locally and '
          'are sent on their own around $at — the time is our estimate, not '
          "GitHub's.",
      waiting: true,
      canRetry: false,
    ),
    TomRateLimitKind.quota => (
      label: '$count waiting until $at',
      tooltip:
          "GitHub's request quota is used up until $at. The "
          'annotation changes are saved locally and are sent on their own '
          'then.',
      waiting: true,
      canRetry: false,
    ),
  };
}

String _clock(DateTime at) {
  final local = at.toLocal();
  return '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}

/// Shows how many sections have annotation writes still waiting for delivery.
class WebworkAnnotationIndicator extends StatelessWidget {
  final WebworkAnnotationController controller;

  /// Drops the label and keeps the icon — the phone's compact strip.
  final bool iconOnly;

  const WebworkAnnotationIndicator({
    super.key,
    required this.controller,
    this.iconOnly = false,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final count = controller.offlineFailureCount;
      if (count == 0) return const SizedBox.shrink();

      final color = Theme.of(context).colorScheme.tertiary;
      final folders =
          controller.offlineFailures.keys.map((scope) => scope.folder).toList()
            ..sort();
      final text = webworkAnnotationIndicatorText(
        count: count,
        pause: controller.pause,
      );

      return Tooltip(
        message: '${text.tooltip}\n${folders.join('\n')}',
        child: InkWell(
          // Tappable, because until it was the tooltip promised a delivery
          // nothing performed: §7.3 journals the write and `flush()`
          // returns early when nothing is dirty, so a user with a queue and
          // no further edits to make had no way to send it at all. This is
          // that way — and it is on the indicator because the indicator is
          // where the fact is reported.
          key: const Key('webwork-annotation-indicator'),
          onTap: text.canRetry ? controller.retryUndelivered : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  text.waiting
                      ? Icons.hourglass_bottom
                      : Icons.cloud_off_outlined,
                  size: 14,
                  color: color,
                ),
                if (!iconOnly) ...[
                  const SizedBox(width: 4),
                  Text(
                    text.label,
                    style: Theme.of(
                      context,
                    ).textTheme.labelSmall?.copyWith(color: color),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Raises one dialog per unopened folder (D11 §5: an error, never a fallback).
///
/// Called by the shell after a document opens. Each error is dismissed as it is
/// shown, so a folder that could not be opened is reported once rather than on
/// every rebuild — and a second failure on the same folder is a second report,
/// because it is a second attempt that failed.
Future<void> reportWebworkAnnotationErrors(
  BuildContext context,
  WebworkAnnotationController controller,
) async {
  for (final error in controller.errors) {
    if (!context.mounted) return;
    controller.dismiss(error);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('webwork-annotation-error'),
        title: const Text('Annotations are unavailable'),
        content: Text(
          'The collaboration store for ${error.scope.folder} could not be '
          'opened.\n\n${webworkAnnotationOpenFailureMessage(error.error)}\n\n'
          'The document is open and editable; its comments, anchored todos and '
          'sidecar appointments are not shown.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }
}
