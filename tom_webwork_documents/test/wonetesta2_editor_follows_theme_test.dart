/// wonetesta2 — the D6 editor draws in the app's theme, not in
/// appflowy_editor's own black.
///
/// The user's report of 2026-10-11 — "text sections render nothing, and I
/// cannot type into them" — was a body drawn invisibly: `EditorStyle.desktop`
/// with no `textStyleConfiguration` falls back to the package's own
/// `TextStyle(fontSize: 16, color: Colors.black)`, which on the dark theme's
/// surface is black on black, caret included. The content was there all
/// along, which is why every test that looked for the text passed.
///
/// So the property is stated on colours rather than on finding text: every
/// colour the editor draws text, links, code, the caret and the selection
/// with comes from the theme it is built under, in both brightnesses.
library;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idText = '7f3c9e21-2222-4a5b-8c6d-000000000002';

WebworkContentViewContext _context() {
  final section = WebworkSection(
    id: _idText,
    headline: 'A note',
    type: WebworkSectionType.text,
    content: {
      'format': webworkDocFormat,
      'blocks': [
        {
          'type': 'paragraph',
          'data': {
            'delta': [
              {'insert': 'Visible in both themes'},
            ],
          },
        },
      ],
    },
  );
  final doc = WebworkDocument.of(rootId: _idText, sections: [section]);
  return WebworkContentViewContext(
    scope: WebworkRenderScope(
      document: doc,
      registry: WebworkContentViewRegistry(),
      resolver: (ref) => doc.resolveRef(ref),
    ),
    section: doc.sections[_idText]!,
  );
}

Future<EditorStyle> _styleUnder(WidgetTester tester, ThemeData theme) async {
  await tester.pumpWidget(MaterialApp(
    theme: theme,
    localizationsDelegates: const [AppFlowyEditorLocalizations.delegate],
    home: Scaffold(body: WebworkDocumentEditor(data: _context())),
  ));
  await tester.pumpAndSettle();
  return tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorStyle;
}

void main() {
  for (final (name, theme) in [
    ('light', webworkLightTheme()),
    ('dark', webworkDarkTheme()),
  ]) {
    testWidgets('WONETESTA2-1/$name: the editor text is the theme\'s body text '
        '[1011]', (tester) async {
      final style = await _styleUnder(tester, theme);
      final text = style.textStyleConfiguration.text;
      expect(text.color, theme.colorScheme.onSurface,
          reason: 'black on the dark surface is the user\'s report');
      expect(text.fontFamily, theme.textTheme.bodyLarge!.fontFamily,
          reason: 'the editor draws in the app\'s font');
    });

    testWidgets('WONETESTA2-2/$name: caret, selection, links and code come '
        'from the colour scheme [1011]', (tester) async {
      final style = await _styleUnder(tester, theme);
      final scheme = theme.colorScheme;
      expect(style.cursorColor, scheme.primary);
      expect(style.selectionColor.a, lessThan(1),
          reason: 'the selection must not hide the text under it');
      expect(style.selectionColor.withValues(alpha: 1),
          scheme.primary.withValues(alpha: 1));
      expect(style.textStyleConfiguration.href.color, scheme.primary);
      expect(style.textStyleConfiguration.code.color, scheme.onSurface);
      expect(style.textStyleConfiguration.code.backgroundColor,
          scheme.surfaceContainerHighest);
    });
  }
}
