/// The D33 §5.4 result panel: the collapsible surface below a `script`
/// section's editor that reports what a run did.
///
/// It renders a [WebworkScriptResult] and nothing else. That is a deliberate
/// boundary: everything on this panel is a claim about a run that has a record,
/// so a reader can always ask "which run said that?" and the answer is the
/// `runId` in the D3 §7 log. It is also **device state** (§5.4) — the panel
/// holds a result, never writes one, and the document is not touched by
/// anything here.
///
/// ## What it does not show yet
///
/// §5.4 also asks for interleaved streaming `stdout`/`stderr` and a jump
/// affordance from an error frame to the offending line. Neither is rendered
/// here, because neither exists to render: [WebworkScriptResult] carries no
/// output stream and [WebworkScriptError] carries a line but no stack frame
/// list. Faking either would put a claim on the panel that no run produced.
/// The host capabilities are tracked as woneprpc110 and woneprpc111.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'script_result_presentation.dart';

/// Shows the state of scripting in one section frame.
///
/// Renders **nothing** in [WebworkScriptRunState.idle] with no [result]: a
/// section that has never been run has nothing to report, and an empty panel
/// that is always there is a panel the reader learns to skip.
class WebworkScriptResultPanel extends StatelessWidget {
  final WebworkScriptRunState state;

  /// The last finished run, when there is one. Kept across a subsequent
  /// `running` state so the panel does not blank while a re-run is in flight —
  /// but the verdict is hidden then, because the old verdict is not this run's.
  final WebworkScriptResult? result;

  /// Elapsed time of the run in flight, if the caller is ticking one.
  final Duration? runningFor;

  /// Cancels the run in flight (§5.4). Absent when the caller holds no
  /// cancellation token, in which case no Cancel control is offered — a button
  /// that cannot cancel is worse than none.
  final VoidCallback? onCancel;

  /// Whether the panel body is expanded. Device state, owned by the caller so
  /// that collapsing survives a rebuild.
  final bool expanded;
  final ValueChanged<bool>? onExpandedChanged;

  const WebworkScriptResultPanel({
    super.key,
    required this.state,
    this.result,
    this.runningFor,
    this.onCancel,
    this.expanded = true,
    this.onExpandedChanged,
  });

  @override
  Widget build(BuildContext context) {
    if (state == WebworkScriptRunState.idle && result == null) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final running = state == WebworkScriptRunState.running;
    final presentation =
        result == null ? null : WebworkScriptResultPresentation.of(result!);

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(context, running: running, presentation: presentation),
          if (expanded && !running && presentation != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (presentation.errorText != null)
                    _block(
                      context,
                      label: 'Error',
                      body: presentation.errorText!,
                      color: theme.colorScheme.error,
                      monospace: true,
                    ),
                  if (presentation.noChangesApplied != null)
                    _line(context, presentation.noChangesApplied!),
                  if (presentation.resultText != null)
                    _block(
                      context,
                      label: 'Result',
                      body: presentation.resultText!,
                      monospace: true,
                    ),
                  // §4.3.2: narrowing is visible, not silent — and only when
                  // there was some. `narrowingNotice` is null when the document
                  // withheld nothing, so this whole subtree is absent rather
                  // than empty.
                  if (presentation.narrowingNotice != null)
                    _narrowing(context, presentation.narrowingNotice!),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _header(
    BuildContext context, {
    required bool running,
    required WebworkScriptResultPresentation? presentation,
  }) {
    final theme = Theme.of(context);
    final color = running
        ? theme.colorScheme.primary
        : presentation?.color(context) ?? theme.colorScheme.onSurfaceVariant;
    final headline = running
        ? runningFor == null
            ? 'Running…'
            : 'Running… ${(runningFor!.inMilliseconds / 1000)
                .toStringAsFixed(1)} s'
        : presentation?.headline ?? 'Idle';

    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          if (running)
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2, color: color),
            )
          else
            Icon(
              presentation?.icon ?? Icons.play_circle_outline,
              size: 16,
              color: color,
            ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              headline,
              style: theme.textTheme.labelLarge?.copyWith(color: color),
            ),
          ),
          if (running && onCancel != null)
            TextButton(onPressed: onCancel, child: const Text('Cancel')),
          if (!running && presentation != null && onExpandedChanged != null)
            IconButton(
              tooltip: expanded ? 'Collapse' : 'Expand',
              icon: Icon(expanded ? Icons.expand_less : Icons.expand_more),
              onPressed: () => onExpandedChanged!(!expanded),
            ),
        ],
      ),
    );
  }

  /// The §4.3.2 notice.
  ///
  /// Styled as information, not as a warning: the document withholding a path
  /// is a choice its author made, and an alarm colour would tell the reader
  /// something went wrong when nothing did. The wording comes from core (see
  /// [WebworkScriptResultPresentation]) so that this widget cannot restate it.
  Widget _narrowing(BuildContext context, String notice) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline,
            size: 14,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              notice,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }

  Widget _line(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(text, style: Theme.of(context).textTheme.bodySmall),
      );

  Widget _block(
    BuildContext context, {
    required String label,
    required String body,
    Color? color,
    bool monospace = false,
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelSmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 2),
          SelectableText(
            body,
            style: (monospace
                    ? theme.textTheme.bodySmall
                        ?.copyWith(fontFamily: 'monospace')
                    : theme.textTheme.bodySmall)
                ?.copyWith(color: color),
          ),
        ],
      ),
    );
  }
}
