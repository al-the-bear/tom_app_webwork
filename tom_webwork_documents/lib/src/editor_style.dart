/// The D6 editor's style, taken from the theme it is drawn under.
///
/// `EditorStyle.desktop` with no `textStyleConfiguration` falls back to
/// appflowy_editor's own `TextStyle(fontSize: 16, color: Colors.black)` and a
/// fixed cyan caret: black on the dark theme's surface, so a text section with
/// content looked empty and could not visibly be typed into (the user's report
/// of 2026-10-11, wonetesta2). Every colour and the font family here come from
/// [ThemeData], so the editor follows the app's theme in both brightnesses and
/// whenever the theme changes.
library;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';

/// The editor style for [theme].
///
/// [padding] and [textScaleFactor] are the two values that depend on the
/// editor's layout and the platform's text scale rather than on the theme.
EditorStyle webworkEditorStyle(
  ThemeData theme, {
  required EdgeInsets padding,
  required double textScaleFactor,
}) {
  final scheme = theme.colorScheme;
  final body = theme.textTheme.bodyLarge!;
  return EditorStyle.desktop(
    padding: padding,
    textScaleFactor: textScaleFactor,
    cursorColor: scheme.primary,
    selectionColor: scheme.primary.withValues(alpha: 0.3),
    textStyleConfiguration: TextStyleConfiguration(
      // The size stays the editor's 16, which the body sizes its headings
      // against; everything else is the theme's body text.
      text: body.copyWith(fontSize: 16, color: scheme.onSurface),
      href: TextStyle(
        color: scheme.primary,
        decoration: TextDecoration.underline,
        decorationColor: scheme.primary,
      ),
      code: TextStyle(
        fontFamily: 'monospace',
        color: scheme.onSurface,
        backgroundColor: scheme.surfaceContainerHighest,
      ),
    ),
  );
}
