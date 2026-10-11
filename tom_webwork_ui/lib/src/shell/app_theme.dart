/// The application's two themes, shared by every composition root.
///
/// One definition rather than a copy per root: the desktop and the browser
/// roots each spelled the same two `ThemeData` out inline, and the golden
/// harness has to draw with exactly what a user sees — a third copy there
/// would be a picture of a theme nobody ships.
library;

import 'package:flutter/material.dart';

/// The light theme.
ThemeData webworkLightTheme() =>
    ThemeData(useMaterial3: true, colorSchemeSeed: Colors.indigo);

/// The dark theme.
ThemeData webworkDarkTheme() => ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorSchemeSeed: Colors.indigo,
    );
