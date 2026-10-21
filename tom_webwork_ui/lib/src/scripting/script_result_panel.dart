/// The D33 §5.4 result panel: the collapsible surface below a `script`
/// section's editor that reports what a run did.
///
/// It renders a [WebworkScriptResult] and a [TomOutputTranscript], and
/// nothing else. That is a deliberate boundary: everything on this panel is a
/// claim about a run that has a record, so a reader can always ask "which run
/// said that?" and the answer is the `runId` in the D3 §7 log. It is also
/// **device state** (§5.4) — the panel holds a result, never writes one, and
/// the document is not touched by anything here.
///
/// ## The transcript is the part that arrives early
///
/// §5.4 asks for `stdout` and `stderr` **interleaved in arrival order,
/// streaming while the run is in flight**. So the output block is the one part
/// of the body that is not gated on there being a verdict: a running panel
/// hides the previous run's verdict and shows this run's lines, which is the
/// only arrangement in which watching a run is possible.
///
/// ## The frame list
///
/// §5.4's errors render with the frames [WebworkScriptError] carries, innermost
/// first — the analyzer's positions for a parse failure, the interpreter's call
/// stack for a runtime one — and each frame is the jump affordance to its line
/// when the body supplies one.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_basics/utilities.dart';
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

  /// The run in flight's elapsed time, **read on every tick** — a clock, not a
  /// value. Null when the caller has none, in which case the header says
  /// "Running…" with no time.
  ///
  /// A function because the number changes while nothing else does: the
  /// controller notifies when a run starts and ends, and deliberately not on a
  /// clock — a controller that ticked would rebuild every listener in the
  /// shell for one label. So the ticking is here, in the one label that shows
  /// it, and only while the run is in flight.
  final Duration Function()? elapsed;

  /// Cancels the run in flight (§5.4). Absent when the caller holds no
  /// cancellation token, in which case no Cancel control is offered — a button
  /// that cannot cancel is worse than none.
  final VoidCallback? onCancel;

  /// What the run has printed (D33 §5.4), live while it is in flight.
  ///
  /// A separate parameter from [result] rather than read off it, because the
  /// two have different lifetimes on purpose: the verdict is hidden during a
  /// re-run, and the transcript is the one thing that must keep arriving while
  /// there is no verdict to show.
  final TomOutputTranscript output;

  /// Moves the caret in the editor above to a frame's line (D33 §5.4).
  ///
  /// Null when the caller has no editor to move — a merge pane, a test — in
  /// which case the frames are shown and are **not** offered as buttons. A row
  /// that looked clickable and did nothing would be worse than a row that
  /// plainly is not.
  final ValueChanged<WebworkScriptFrame>? onFrameSelected;

  /// Whether the panel body is expanded. Device state, owned by the caller so
  /// that collapsing survives a rebuild.
  final bool expanded;
  final ValueChanged<bool>? onExpandedChanged;

  const WebworkScriptResultPanel({
    super.key,
    required this.state,
    this.result,
    this.elapsed,
    this.onCancel,
    this.output = TomOutputTranscript.empty,
    this.onFrameSelected,
    this.expanded = true,
    this.onExpandedChanged,
  });

  @override
  Widget build(BuildContext context) {
    if (state == WebworkScriptRunState.idle &&
        result == null &&
        output.isEmpty) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final running = state == WebworkScriptRunState.running;
    final presentation =
        result == null ? null : WebworkScriptResultPresentation.of(result!);

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        // As tall as what it holds: a panel offered the rest of a pane is
        // not a panel that should fill it.
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(context, running: running, presentation: presentation),
          // **Not gated on `running`.** §5.4 says the panel streams during the
          // run rather than buffering to completion, so the one part of the
          // body that must appear before there is a verdict is this one — and
          // it is also the only part a running panel *has*.
          if (expanded && output.isNotEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(12, 0, 12, running ? 12 : 0),
              child: _Transcript(output: output),
            ),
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
                  // §5.4's "stack", which is a list of positions in the
                  // *script's* source and never the interpreter's Dart frames
                  // — those belong to a different program. Absent when nothing
                  // stated a position, which is every runtime failure.
                  if (presentation.frames.isNotEmpty)
                    _Frames(
                      frames: presentation.frames,
                      onSelected: onFrameSelected,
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
    final style = theme.textTheme.labelLarge?.copyWith(color: color);
    final headline = running
        ? elapsed == null
            ? Text('Running…', style: style)
            : _RunningClock(elapsed: elapsed!, style: style)
        : Text(presentation?.headline ?? 'Idle', style: style);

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
          Expanded(child: headline),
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

/// The D33 §5.4 transcript: `stdout` and `stderr` interleaved in arrival order.
///
/// One list, not two columns, and that *is* the requirement — §5.4 asks for the
/// streams interleaved, and two panes side by side would show each stream's own
/// order while destroying the only order a debugging session cares about. The
/// stream is carried by colour and by a one-character gutter rather than by
/// position, so a line can be read without counting which side it is on.
///
/// **Bounded in height and scrolled.** The section frame lays a body out in a
/// `Column`, which hands every non-flex child an unbounded height — so a
/// transcript that grew with its content is not a panel that looks wrong, it is
/// a `RenderFlex overflowed` during layout, measured at 3534 pixels with two
/// hundred lines in it. A log pane scrolls; this one also **sticks to the
/// bottom while it is at the bottom**, which is what makes "watch a run" work:
/// a pane that stayed at the top while lines arrived below it would be
/// streaming to nobody. A reader who scrolls up to look at something is left
/// there.
///
/// Selectable, because the thing a person does with a transcript is paste it
/// into a bug report.
class _Transcript extends StatefulWidget {
  const _Transcript({required this.output});

  final TomOutputTranscript output;

  /// A ceiling on what is laid out at once.
  ///
  /// The transcript itself is already bounded at the worker; this is a second,
  /// smaller bound on the *widget*, because a `SelectableText` of two thousand
  /// lines is a layout cost paid on every frame of a running script. The
  /// **newest** are kept here, which is the opposite of the transcript's own
  /// rule and right for the opposite reason: the transcript is read forwards to
  /// find out what started something, and a panel is watched to see what is
  /// happening now.
  static const visibleLines = 200;

  /// How tall the pane may get. About fourteen lines — enough to watch a run
  /// without the transcript taking the section frame over.
  static const maxHeight = 220.0;

  @override
  State<_Transcript> createState() => _TranscriptState();
}

class _TranscriptState extends State<_Transcript> {
  final ScrollController _scroll = ScrollController();

  @override
  void didUpdateWidget(_Transcript oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.output.lines.length == oldWidget.output.lines.length) return;
    if (!_scroll.hasClients) return;
    // Stick only if the reader was already at the end. Somebody who scrolled up
    // to read a line is reading it, and yanking them back is the one thing a
    // streaming pane must not do.
    final position = _scroll.position;
    if (position.pixels < position.maxScrollExtent - 24) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final output = widget.output;
    final theme = Theme.of(context);
    final mono = theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace');
    final lines = output.lines.length <= _Transcript.visibleLines
        ? output.lines
        : output.lines
            .sublist(output.lines.length - _Transcript.visibleLines);
    final hiddenHere = output.lines.length - lines.length;

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Output',
            style: theme.textTheme.labelSmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 2),
          // Both ceilings are stated rather than silent (§5.4): a transcript
          // that quietly lost its beginning is one a reader draws the wrong
          // conclusion from.
          if (output.truncated || hiddenHere > 0)
            Padding(
              key: const Key('webwork-script-output-truncated'),
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                _truncationNotice(hiddenHere),
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          Container(
            width: double.infinity,
            constraints:
                const BoxConstraints(maxHeight: _Transcript.maxHeight),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(4),
            ),
            child: SingleChildScrollView(
              controller: _scroll,
              child: SelectableText.rich(
                key: const Key('webwork-script-output'),
                TextSpan(children: [
                  for (var i = 0; i < lines.length; i++) ...[
                    TextSpan(
                      text: '${lines[i].stream == TomOutputStream.stderr
                          ? '!'
                          : ' '} ${lines[i].text}',
                      style: lines[i].stream == TomOutputStream.stderr
                          ? mono?.copyWith(color: theme.colorScheme.error)
                          : mono,
                    ),
                    if (i < lines.length - 1) const TextSpan(text: '\n'),
                  ],
                ]),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _truncationNotice(int hiddenHere) {
    final output = widget.output;
    final parts = <String>[
      if (output.truncated)
        '${output.droppedLines} line${output.droppedLines == 1 ? '' : 's'} '
            'were produced after the transcript filled up and were not kept',
      if (hiddenHere > 0)
        '$hiddenHere earlier line${hiddenHere == 1 ? ' is' : 's are'} '
            'not shown here',
    ];
    return '${parts.join('; ')}.';
  }
}

/// The D33 §5.4 frame list: where in the script the failure is.
///
/// Rows rather than a run-on sentence, because each one is a place to go — and
/// only a place to go when somebody can take you there, which is why
/// [onSelected] being null renders the same positions as plain text. §5.4 asks
/// for a jump; it does not ask for the pretence of one.
class _Frames extends StatelessWidget {
  const _Frames({required this.frames, this.onSelected});

  final List<WebworkScriptFrame> frames;
  final ValueChanged<WebworkScriptFrame>? onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      fontFamily: 'monospace',
      color: onSelected == null ? null : theme.colorScheme.primary,
    );
    return Padding(
      key: const Key('webwork-script-frames'),
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            // Singular when there is one, because "1 frames" is the kind of
            // detail a reader stops trusting a panel over.
            frames.length == 1 ? 'Where' : 'Where (innermost first)',
            style: theme.textTheme.labelSmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 2),
          for (var i = 0; i < frames.length; i++)
            InkWell(
              key: Key('webwork-script-frame-$i'),
              onTap: onSelected == null ? null : () => onSelected!(frames[i]),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text('${frames[i]}', style: style),
              ),
            ),
        ],
      ),
    );
  }
}

/// "Running… 3.4 s", advancing while it is on screen.
///
/// **The timer lives exactly as long as this widget,** and this widget exists
/// only while the panel says a run is in flight: the header builds it for the
/// running state and something else for every other, so the run ending is the
/// widget being disposed, and disposal cancels the timer. A periodic rebuild
/// that outlived its run would be invisible until somebody profiled.
///
/// A tenth of a second, because that is the precision it shows.
class _RunningClock extends StatefulWidget {
  const _RunningClock({required this.elapsed, required this.style});

  final Duration Function() elapsed;
  final TextStyle? style;

  @override
  State<_RunningClock> createState() => _RunningClockState();
}

class _RunningClockState extends State<_RunningClock> {
  static const _tick = Duration(milliseconds: 100);

  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(_tick, (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final seconds = widget.elapsed().inMilliseconds / 1000;
    return Text(
      'Running… ${seconds.toStringAsFixed(1)} s',
      key: const Key('webwork-script-running-clock'),
      style: widget.style,
    );
  }
}
