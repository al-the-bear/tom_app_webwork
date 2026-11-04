import 'package:tom_formula/tom_formula.dart';
import 'package:flutter/foundation.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart' show WebworkTextClipboard;

/// The grid's clipboard (D7 §5.4).
///
/// A copy puts two things in two places. The system clipboard gets the plain
/// text — the computed values a target that is not a spreadsheet receives
/// (§8). This holds the clip itself, with its formulas and section references,
/// so that a paste back into a grid pastes *sources*. The shell has no
/// clipboard of its own for cells: its one clipboard path is D5 §7's "copy
/// with formatting", which copies a whole section.
///
/// A paste reads the system clipboard first. While it still holds exactly the
/// text the last grid copy put there, the held clip is what is pasted; once
/// something else has been copied — in Webwork or anywhere — that text is, as
/// typed entries ([webworkSheetClipFromText]).
abstract final class WebworkSheetClipboard {
  static WebworkSheetClip? _held;

  /// Places [clip] on [clipboard] (the host's plain-text clipboard).
  static Future<void> put(
    WebworkSheetClip clip,
    WebworkTextClipboard clipboard,
  ) async {
    _held = clip;
    try {
      await clipboard.setText(clip.text);
    } on Object {
      // A host with no clipboard keeps the held clip: a paste in this window
      // still works, which is the case a grid-to-grid copy cares about.
    }
  }

  /// What a paste with its top-left at [at] pastes, or null when the
  /// clipboard holds nothing a grid can take.
  static Future<WebworkSheetClip?> take(
    CellAddress at,
    WebworkTextClipboard clipboard,
  ) async {
    String? text;
    try {
      text = await clipboard.getText();
    } on Object {
      text = null;
    }
    final held = _held;
    if (held != null && (text == null || text == held.text)) return held;
    if (text == null || text.isEmpty) return null;
    return webworkSheetClipFromText(text, at: at);
  }

  /// Forgets the held clip (test hook).
  @visibleForTesting
  static void reset() => _held = null;
}
