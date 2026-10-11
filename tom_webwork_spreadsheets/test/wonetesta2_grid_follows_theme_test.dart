/// wonetesta2 — the grid draws in the app's theme, and its values are
/// readable in both brightnesses.
///
/// The user's report of 2026-10-11 — "spreadsheet sections render nothing" —
/// was a grid drawn invisibly: `PlutoGridConfiguration()` keeps PlutoGrid's
/// light style (white cells) whatever the app's theme, while the cell
/// renderers' `Text` inherits the dark theme's light body colour. Light grey on
/// white. The values were there, which is why every test that looked for them
/// passed.
///
/// So the property is stated on what the eye gets: the colour a value is
/// actually painted in, against the cell it is painted on, has at least the
/// WCAG AA contrast of 4.5:1 — and the grid's surfaces come from the colour
/// scheme, so the grid follows the theme rather than a second palette.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pluto_grid/pluto_grid.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idSheet = '7f3c9e21-3333-4a5b-8c6d-000000000003';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

Future<PlutoGridStyleConfig> _pump(WidgetTester tester, ThemeData theme) async {
  final section = WebworkSection(
    id: _idSheet,
    headline: 'Budget',
    type: WebworkSectionType.spreadsheet,
    content: {
      'columns': [
        {'key': 'A'},
        {'key': 'B'},
      ],
      'cells': {
        'A1': {'value': 'Hosting'},
        'B1': {'value': 1000},
        'B2': {'formula': '=B1+250'},
      },
    },
  );
  final doc = WebworkDocument.of(rootId: _idSheet, sections: [section]);
  await tester.pumpWidget(MaterialApp(
    theme: theme,
    home: Scaffold(
      body: WebworkSheetGrid(
        section: doc.sections[_idSheet]!,
        scope: WebworkRenderScope(
          document: doc,
          registry: WebworkContentViewRegistry(),
          resolver: (ref) => doc.resolveRef(ref),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return tester.widget<PlutoGrid>(find.byType(PlutoGrid)).configuration.style;
}

Color _paintedColour(WidgetTester tester, String text) {
  final paragraph = tester.renderObject<RenderParagraph>(find.text(text));
  return paragraph.text.style!.color!;
}

void main() {
  for (final (name, theme) in [
    ('light', webworkLightTheme()),
    ('dark', webworkDarkTheme()),
  ]) {
    testWidgets('WONETESTA2-3/$name: the grid\'s surfaces come from the colour '
        'scheme [1011]', (tester) async {
      final style = await _pump(tester, theme);
      final scheme = theme.colorScheme;
      expect(style.gridBackgroundColor, scheme.surface);
      expect(style.rowColor, scheme.surface);
      expect(style.cellTextStyle.color, scheme.onSurface);
      expect(style.columnTextStyle.color, scheme.onSurface);
      expect(style.activatedBorderColor, scheme.primary);
    });

    testWidgets('WONETESTA2-4/$name: a value and a computed formula are painted '
        'readably on their cells [1011]', (tester) async {
      final style = await _pump(tester, theme);
      for (final value in ['Hosting', '1000', '1250']) {
        final colour = _paintedColour(tester, value);
        expect(_contrast(colour, style.rowColor), greaterThanOrEqualTo(4.5),
            reason: '"$value" must be readable on its cell in the $name theme '
                '— light grey on white is the user\'s report');
      }
    });
  }
}
