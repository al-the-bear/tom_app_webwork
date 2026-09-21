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

import 'annotation_controller.dart';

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

      return Tooltip(
        message:
            'Annotation changes are saved locally and have not '
            'reached the backend yet. Select to try again.'
            '\n${folders.join('\n')}',
        child: InkWell(
          // Tappable, because until it was the tooltip promised a delivery
          // nothing performed: §7.3 journals the write and `flush()`
          // returns early when nothing is dirty, so a user with a queue and
          // no further edits to make had no way to send it at all. This is
          // that way — and it is on the indicator because the indicator is
          // where the fact is reported.
          key: const Key('webwork-annotation-indicator'),
          onTap: controller.retryUndelivered,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.cloud_off_outlined, size: 14, color: color),
                if (!iconOnly) ...[
                  const SizedBox(width: 4),
                  Text(
                    '$count undelivered',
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
          'opened.\n\n${error.error}\n\n'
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
