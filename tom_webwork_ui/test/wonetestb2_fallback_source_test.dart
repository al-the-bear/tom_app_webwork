/// wonetestb2 — the fallback body (a type with no registered editor: `dataset`
/// in wave 1) shows the section's YAML fragment, the same text the per-tab
/// Source view shows, not Dart's `Map.toString`.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const id = 'b2000000-0000-4000-8000-000000000001';

WebworkContentViewContext context(WebworkSection section) {
  final doc = WebworkDocument.of(rootId: id, sections: [section]);
  return WebworkContentViewContext(
    scope: WebworkRenderScope(
      document: doc,
      registry: WebworkContentViewRegistry(),
      resolver: doc.resolveRef,
    ),
    section: section,
    depth: 0,
  );
}

Future<void> pump(WidgetTester tester, WebworkSection section) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: WebworkFallbackSectionBody(data: context(section))),
  ));
  await tester.pumpAndSettle();
}

String shown(WidgetTester tester) => tester
    .widget<SelectableText>(find.byKey(const Key('webwork-fallback-source')))
    .data!;

void main() {
  WebworkSection dataset() => WebworkSection(
    id: id,
    headline: 'Clients',
    type: WebworkSectionType.dataset,
    content: const {
      'schema': [
        {'name': 'name', 'type': 'text'},
        {'name': 'since', 'type': 'date'},
      ],
      'records': [
        {'id': '00000000-0000-4000-8000-0000000000e1', 'name': 'Acme'},
        {'id': '00000000-0000-4000-8000-0000000000e2', 'name': 'Globex'},
      ],
    },
  );

  testWidgets('WONETESTB2-F1: the fallback shows the Source view\'s text — '
      'the section\'s YAML fragment, one record per entry [1013]',
      (tester) async {
    final section = dataset();
    await pump(tester, section);
    expect(tester.takeException(), isNull);
    expect(shown(tester), webworkSectionSourceText(section));
    expect(shown(tester), contains('records:\n'));
    expect(shown(tester), isNot(contains('{name: name')),
        reason: "no Dart Map.toString");
    expect(find.textContaining('No editor registered for "dataset"'),
        findsOneWidget);
  });

  testWidgets('WONETESTB2-F2: it is monospaced and read-only [1013]',
      (tester) async {
    await pump(tester, dataset());
    final text = tester.widget<SelectableText>(
        find.byKey(const Key('webwork-fallback-source')));
    expect(text.style?.fontFamily, 'monospace');
    expect(find.byType(EditableText), findsOneWidget);
    expect(tester.widget<EditableText>(find.byType(EditableText)).readOnly,
        isTrue);
  });

  testWidgets('WONETESTB2-F3: a password section shows no fragment and no '
      'field (S9) [1013]', (tester) async {
    final password = WebworkSection(
      id: id,
      headline: 'Bank login',
      type: WebworkSectionType.password,
      content: {
        WebworkPasswordFields.keyUsername: 'alice-b2',
      },
    );
    await pump(tester, password);
    expect(find.byKey(const Key('webwork-fallback-source')), findsNothing);
    expect(find.textContaining('alice-b2'), findsNothing);
    expect(find.text('This build cannot open encrypted documents.'),
        findsOneWidget);
  });
}
