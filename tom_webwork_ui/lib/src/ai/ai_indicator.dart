/// The D4 §3 status-line surface for a shut D13 §8 gate (woneprpd106).
///
/// The reason AI is unavailable existed before this and was reachable only by
/// hovering a greyed-out button — or long-pressing one on a phone. The
/// ordinary way to meet the condition is to notice that AI is missing, which
/// never involves that hover, so the reason was retained and not read. It sits
/// beside the sync and annotation indicators because it is the same shape: a
/// background condition, summarised, with the fix one tap away.
///
/// It renders **nothing** while AI is available, while the user has switched
/// it off, and in a build that configured no provider — see
/// [WebworkAiController.statusReason] for why each of those says nothing.
///
/// **Selecting it retries** (D13 §8's explicit retry): an indicator that names
/// a fixable condition and offers nothing is the shape the annotation
/// indicator was corrected away from. A build with no retry bound shows the
/// reason and no action, and says so in the tooltip.
///
/// **Except when the server is not installed** (woneqr26): then selecting it
/// opens the install notice — what Install downloads, the link explaining it,
/// and the button — because retrying cannot fix an install nobody has run.
library;

import 'package:flutter/material.dart';

import 'ai_controller.dart';
import 'ai_install_dialog.dart';

/// Shows why AI is unavailable, and retries when selected.
class WebworkAiIndicator extends StatelessWidget {
  final WebworkAiController controller;

  /// Drops the label and keeps the icon — the phone's compact strip, where the
  /// tooltip (long-press) and the retry still work.
  final bool iconOnly;

  const WebworkAiIndicator({
    super.key,
    required this.controller,
    this.iconOnly = false,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final reason = controller.statusReason;
      if (reason == null) return const SizedBox.shrink();

      final color = Theme.of(context).colorScheme.tertiary;
      final canRetry = controller.retryAvailability != null;
      final retrying = controller.isRetrying;
      final installing = controller.isInstalling;
      final canInstall = controller.needsServerInstall || installing;
      return Tooltip(
        message: canInstall
            ? '$reason\nSelect to install the AI server.'
            : canRetry
            ? '$reason\nSelect to try again.'
            : '$reason\nThis build cannot retry on its own.',
        child: InkWell(
          key: const Key('webwork-ai-indicator'),
          onTap: canInstall
              ? () => showWebworkAiInstallDialog(context, controller)
              : canRetry && !retrying
              ? controller.retry
              : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.auto_awesome_outlined, size: 14, color: color),
                if (!iconOnly) ...[
                  const SizedBox(width: 4),
                  Flexible(
                    // The reason itself, not a label pointing at it: the
                    // whole defect was a reason reachable only by hovering.
                    // Ellipsised here, whole in the tooltip.
                    child: Text(
                      installing
                          ? 'AI: installing the AI server…'
                          : retrying
                          ? 'AI: trying again…'
                          // A reason that names AI already needs no
                          // prefix: "AI: AI features are unavailable…".
                          : reason.startsWith('AI')
                          ? reason
                          : 'AI: $reason',
                      key: const Key('webwork-ai-indicator-label'),
                      style: Theme.of(
                        context,
                      ).textTheme.labelSmall?.copyWith(color: color),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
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
