/// wonetestb5 — both themes name the symbol faces text falls back to, so the
/// badges and bullets the body font lacks are drawn from a symbol face
/// wherever one exists; then (wonetestb21) the emoji faces, so an emoji is
/// drawn from the platform's emoji face.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

void main() {
  test('WONETESTB5-T1: every text style of both themes falls back to the '
      'platform symbol faces, Apple Symbols first, then the emoji faces [1019]', () {
    for (final theme in [webworkLightTheme(), webworkDarkTheme()]) {
      final styles = [
        theme.textTheme.bodyLarge,
        theme.textTheme.bodyMedium,
        theme.textTheme.labelSmall,
        theme.textTheme.titleMedium,
      ];
      for (final style in styles) {
        expect(style?.fontFamilyFallback, [
          'Apple Symbols',
          'Noto Sans Symbols 2',
          'Segoe UI Symbol',
          // wonetestb21: then the emoji faces, for the AI trail's headings.
          'Apple Color Emoji',
          'Noto Color Emoji',
          'Segoe UI Emoji',
        ], reason: '${theme.brightness}');
      }
    }
  });
}
