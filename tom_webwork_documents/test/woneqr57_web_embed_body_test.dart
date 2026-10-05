/// woneqr57 — the app is not an HTML target: a D29 `web_embed` in a read-only
/// body is drawn in its §9.4 degrade form, and an invalid one as its marker.
/// Wave 1 has no live embed anywhere in the app.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = 'e5700000-0000-4000-8000-0000000000a1';
const idText = 'e5700000-0000-4000-8000-0000000000a2';
const youtube = 'https://www.youtube.com/embed/abc';

WebworkContentViewContext contextFor(List<Object?> blocks) {
  final document = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ),
    WebworkSection(
      id: idText,
      headline: 'Note',
      type: WebworkSectionType.text,
      content: {'format': webworkDocFormat, 'blocks': blocks},
    ),
  ]);
  return WebworkContentViewContext(
    scope: WebworkRenderScope(
      document: document,
      registry: WebworkContentViewRegistry(),
      resolver: (ref) => document.sections[ref.sectionId],
    ),
    section: document.sections[idText]!,
    depth: 1,
    readOnly: true,
  );
}

Future<void> pumpBody(WidgetTester tester, List<Object?> blocks) =>
    tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: WebworkTextSectionBody(data: contextFor(blocks)),
        ),
      ),
    ));

void main() {
  testWidgets(
      'WONEQR57-UI-1: an iframe embed is drawn as its caption, its link and '
      'the "view online" note [1005]', (tester) async {
    await pumpBody(tester, [
      {
        'type': WebworkBlockType.webEmbed.wire,
        'data': {'mode': 'iframe', 'src': youtube, 'caption': 'The talk'},
      },
    ]);
    expect(find.byKey(const Key('webwork-block-web-embed')), findsOneWidget);
    expect(find.text('The talk'), findsOneWidget);
    expect(find.text(youtube), findsOneWidget);
    expect(find.text(webworkWebEmbedOfflineNote), findsOneWidget);
  });

  testWidgets(
      'WONEQR57-UI-2: an invalid embed is the marker, never its stored html '
      '[1005]', (tester) async {
    await pumpBody(tester, [
      {
        'type': WebworkBlockType.webEmbed.wire,
        'data': {'mode': 'html', 'html': '<b>x</b>', 'src': youtube},
      },
    ]);
    expect(find.byKey(const Key('webwork-block-web-embed')), findsNothing);
    expect(find.textContaining('web embed not shown'), findsOneWidget);
    expect(find.textContaining('<b>'), findsNothing);
  });
}
