/// The application's two themes, shared by every composition root.
///
/// One definition rather than a copy per root: the desktop and the browser
/// roots each spelled the same two `ThemeData` out inline, and the golden
/// harness has to draw with exactly what a user sees — a third copy there
/// would be a picture of a theme nobody ships.
library;

import 'package:flutter/material.dart';

/// The faces text falls back to, in order, for the glyphs the body font
/// lacks — the Explorer's `⧉` `↗` `↻` badges and the editor's `●` `◯` `□`
/// bullets, then emoji such as the AI trail's headings (`🚀` `🧠` `🔧`).
///
/// One symbol and one emoji family per platform that ships one: Apple Symbols
/// and Apple Color Emoji on macOS and iOS, Noto Sans Symbols 2 and Noto Color
/// Emoji on Linux and Android, Segoe UI Symbol and Segoe UI Emoji on Windows.
/// A family the platform does not have is skipped, and the platform's own
/// fallback still applies after the list; naming them makes the choice the
/// same wherever the family exists, including under `flutter test`, where
/// there is no platform fallback at all.
const List<String> _symbolFontFallback = [
  'Apple Symbols',
  'Noto Sans Symbols 2',
  'Segoe UI Symbol',
  'Apple Color Emoji',
  'Noto Color Emoji',
  'Segoe UI Emoji',
];

/// The light theme.
ThemeData webworkLightTheme() => ThemeData(
      useMaterial3: true,
      colorSchemeSeed: Colors.indigo,
      fontFamilyFallback: _symbolFontFallback,
    );

/// The dark theme.
ThemeData webworkDarkTheme() => ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorSchemeSeed: Colors.indigo,
      fontFamilyFallback: _symbolFontFallback,
    );
