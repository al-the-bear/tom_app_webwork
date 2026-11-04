/// The seam through which a composition root mounts D33 §3's analyzer-backed
/// script editor, without the shell naming it.
///
/// `tom_webwork_ui` may name neither `tom_dart_editor` nor an interpreter: the
/// editor is a Forge package whose dependency a root decides (D33 §3.6 — the
/// licence of its path, the platforms it builds for, whether its analyzer can
/// run in memory here), and the shell has to work in every build, including
/// one that decided against it. So the shell declares what it needs of an
/// editor and a root supplies one; where none is supplied, or one declines,
/// the §3.7 plain editor stays — "part of C9, not an outage".
///
/// **What the editor does not own.** Writing the source into the document,
/// taking it back when somebody else changed it, the §5.1 shortcut, the §5.4
/// panel and its frame jump all stay with the section body, so they hold
/// whichever surface is mounted. The editor is only the surface.
library;

import 'package:flutter/widgets.dart';

import '../content/history_commands.dart';

/// One analyzer finding in a script section — **advisory** (D33 §5.3).
///
/// Computed from the section's own source, so it is wrong by construction for
/// any name a spliced section supplies at run time (§3.4, §6.3). Nothing in
/// the run path reads it: a red squiggle never disables, delays or warns
/// before Run.
final class WebworkScriptDiagnostic {
  /// 1-based, in the section's own source.
  final int line;

  /// 1-based.
  final int column;

  final String message;

  /// The analyzer's own word — `ERROR`, `WARNING` or `INFO`.
  final String severity;

  const WebworkScriptDiagnostic({
    required this.line,
    required this.column,
    required this.message,
    required this.severity,
  });

  bool get isError => severity.toUpperCase() == 'ERROR';
}

/// What a root supplies: a way to open an editing session over one script
/// section's source.
abstract interface class WebworkScriptSourceEditor {
  /// Opens a session over [initialSource], or answers null when it cannot
  /// here — and the body falls back to §3.7 for this section.
  ///
  /// [onChanged] reports every edit, [onDiagnostics] each finished analysis,
  /// and [onUnavailable] a session that has failed after it opened (its
  /// summaries would not load, its analyzer threw): the body then drops the
  /// session and shows the §3.7 editor over the same source.
  ///
  /// [history] is the document's D2 §7 history, the only one: the editor keeps
  /// none of its own (D6 §4), its undo and redo are this sink's, and what an
  /// undo writes comes back through [WebworkScriptEditorSession.replaceSource].
  /// Null where the body has no history to reach (an embed, a merge pane):
  /// the editor then undoes nothing.
  WebworkScriptEditorSession? open({
    required String initialSource,
    required bool readOnly,
    required WebworkHistoryCommandSink? history,
    required ValueChanged<String> onChanged,
    required ValueChanged<List<WebworkScriptDiagnostic>> onDiagnostics,
    required VoidCallback onUnavailable,
  });
}

/// One open editor, owned by the section body that opened it.
abstract interface class WebworkScriptEditorSession {
  /// The editing surface.
  Widget build(BuildContext context);

  /// Replaces the source shown, when the document changed underneath — an
  /// undo, a merge, a script, an agent — with the caret at the change. Reports
  /// nothing through `onChanged` and records nothing.
  void replaceSource(String source);

  /// Moves the view and caret to [line] and [column], both 1-based — the
  /// §5.4 frame jump.
  void revealLine(int line, int column);

  void dispose();
}
