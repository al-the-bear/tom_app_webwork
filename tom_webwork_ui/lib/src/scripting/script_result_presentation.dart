/// How a finished script run reads to a person (D33 §5.4, D32 §4.3.2/§7.6).
///
/// A pure value computed by a pure function, deliberately separate from the
/// widget that shows it — the same arrangement as `tom_reusable_ui`'s sync
/// presentation, for the same reason. Two of the lines here are claims the user acts on: "no
/// changes were applied" (§5.6) and the narrowing notice (§4.3.2). A claim that
/// can be wrong should be checkable without pumping a frame.
///
/// ## The framing rule
///
/// The narrowing notice states **which paths a document did not register**, and
/// never that a script was restricted, contained or sandboxed. That is not
/// tact: D-D32-5 says preferences are not a sandbox, and a script under any
/// resolved permission set still reaches `dart:io` — so the stronger words
/// would name a mechanism that does not exist. The sentence itself is not
/// written here at all; it comes from
/// [WebworkScriptResult.record]'s `documentNarrowingSummary`, so the panel and
/// the resolver say the same thing by construction rather than by review.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// What the panel is showing right now (D33 §5.4 "Run state").
enum WebworkScriptRunState {
  /// Nothing has been run in this section yet, or the last result was cleared.
  idle,

  /// A run is in flight. The panel offers Cancel and no verdict.
  running,

  /// A run finished, and [WebworkScriptResultPresentation] describes it.
  finished,
}

/// How much the outcome wants from the user, which is what the colour encodes.
enum WebworkScriptTone { neutral, working, success, problem }

/// The rendered form of one [WebworkScriptResult].
class WebworkScriptResultPresentation {
  final IconData icon;

  /// The verdict line: "Succeeded in 42 ms", "Timed out after 5.0 s".
  final String headline;

  /// Read only by [color]; the colour is what the panel draws.
  final WebworkScriptTone _tone;

  /// The §5.6 statement, present exactly when the run did not commit.
  ///
  /// Non-null rather than a bool because the sentence is the requirement —
  /// §5.6 says the panel MUST state *plainly* that no changes were applied, and
  /// a caller handed a bool would restate it in its own words at every site.
  final String? noChangesApplied;

  /// The returned value through `toString()`, when the run returned one.
  final String? resultText;

  /// The failure, as a sentence. **Without a position**: the positions are
  /// [frames], and putting one in the sentence too would be the second answer
  /// to one question that `WebworkScriptError.line` was made derived to avoid.
  final String? errorText;

  /// Where the failure is in the script, innermost first (D33 §5.4).
  ///
  /// A parse failure states the analyzer's positions; a runtime failure states
  /// the interpreter's call stack, one frame per interpreted call. Empty when
  /// the producer stated none — an undefined name, say — and a panel renders
  /// no frame list then, which is §5.4's "degrade to the message alone",
  /// reached by there being nothing to show rather than by a check.
  final List<WebworkScriptFrame> frames;

  /// The §4.3.2 narrowing notice, or **null** when the document withheld
  /// nothing.
  ///
  /// Null rather than an empty string so a caller renders no widget at all: a
  /// panel row reading "this document withholds nothing" is a sentence nobody
  /// needs, and a permanently-present empty section trains the reader to stop
  /// looking at that part of the panel — which is the one place §4.3.2 requires
  /// them to look.
  final String? narrowingNotice;

  const WebworkScriptResultPresentation({
    required this.icon,
    required this.headline,
    required WebworkScriptTone tone,
    this.noChangesApplied,
    this.resultText,
    this.errorText,
    this.narrowingNotice,
    this.frames = const [],
  }) : _tone = tone;

  /// The one mapping from a result to what the panel says.
  factory WebworkScriptResultPresentation.of(WebworkScriptResult result) {
    final record = result.record;
    final elapsed = _elapsed(record.elapsed);
    final narrowing = record.documentNarrowingSummary;
    final error = result.error;
    final errorText = error?.message;
    final frames = error?.frames ?? const <WebworkScriptFrame>[];

    // §5.6: every ending other than `ok` rolled the group back, so the
    // statement is a fact about the status and not about the mutation count —
    // a run that applied fifty writes and then threw applied none of them.
    const rolledBack = 'No changes were applied.';

    return switch (record.status) {
      ScriptRunStatus.ok => WebworkScriptResultPresentation(
          icon: Icons.check_circle_outline,
          headline: 'Succeeded in $elapsed',
          tone: WebworkScriptTone.success,
          resultText: result.value?.toString(),
          narrowingNotice: narrowing,
        ),
      ScriptRunStatus.failed => WebworkScriptResultPresentation(
          icon: Icons.error_outline,
          headline: 'Failed after $elapsed',
          tone: WebworkScriptTone.problem,
          noChangesApplied: rolledBack,
          errorText: errorText,
          frames: frames,
          narrowingNotice: narrowing,
        ),
      ScriptRunStatus.cancelled => WebworkScriptResultPresentation(
          icon: Icons.cancel_outlined,
          headline: 'Cancelled after $elapsed',
          tone: WebworkScriptTone.neutral,
          noChangesApplied: rolledBack,
          errorText: errorText,
          frames: frames,
          narrowingNotice: narrowing,
        ),
      ScriptRunStatus.timedOut => WebworkScriptResultPresentation(
          icon: Icons.timer_off_outlined,
          headline: 'Timed out after $elapsed',
          tone: WebworkScriptTone.problem,
          noChangesApplied: rolledBack,
          errorText: errorText,
          frames: frames,
          narrowingNotice: narrowing,
        ),
      // §1.2 hides the Run affordance when no host is linked, so this status
      // means the affordance was shown anyway. The panel says so in the
      // caller's terms — it is a wiring fault, not a fault of the script — and
      // deliberately carries **no** narrowing notice: nothing ran, so nothing
      // was resolved and there is nothing about this document to report.
      ScriptRunStatus.unavailable => const WebworkScriptResultPresentation(
          icon: Icons.extension_off_outlined,
          headline: 'Scripting is not available in this build',
          tone: WebworkScriptTone.problem,
          noChangesApplied: rolledBack,
        ),
    };
  }

  /// Resolves [tone] against a theme.
  Color color(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return switch (_tone) {
      WebworkScriptTone.neutral => scheme.onSurfaceVariant,
      WebworkScriptTone.working => scheme.primary,
      WebworkScriptTone.success => scheme.primary,
      WebworkScriptTone.problem => scheme.error,
    };
  }

  /// Sub-second runs in milliseconds, longer ones in seconds.
  ///
  /// A script that finishes in 8 ms and one that finishes in 480 ms are both
  /// "0.0 s", and the difference between them is the whole reason the elapsed
  /// time is shown.
  static String _elapsed(Duration elapsed) {
    final ms = elapsed.inMilliseconds;
    if (ms < 1000) return '$ms ms';
    return '${(ms / 1000).toStringAsFixed(1)} s';
  }
}
