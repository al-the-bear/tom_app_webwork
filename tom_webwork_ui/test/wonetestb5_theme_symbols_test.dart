/// wonetestb5 — both themes name the symbol faces text falls back to, so the
/// badges and bullets the body font lacks are drawn from a symbol face
/// wherever one exists.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

void main() {
  test('WONETESTB5-T1: every text style of both themes falls back to the '
      'platform symbol faces, Apple Symbols first [1013]', () {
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
        ], reason: '${theme.brightness}');
      }
    }
  });
}
