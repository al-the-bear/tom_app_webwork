/// woneprpd63 — on screen, a clamped heading is a bold paragraph.
///
/// D5 §6: a heading deeper than level 6 is not a level-6 heading. The frame
/// used to clamp before it called the widget, so a heading that landed on six
/// and one clamped from eight were the same widget with the same level.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idHost = 'd6310000-0000-4000-8000-000000000001';

WebworkSection host(String headline) => WebworkSection(
      id: idHost,
      headline: headline,
      type: WebworkSectionType.container,
    );

Future<WebworkHeadline> framed(WidgetTester tester, int depth) async {
  final section = host('Depth $depth');
  final doc = WebworkDocument.of(rootId: idHost, sections: [
    section,
  ]);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: WebworkSectionView(
          section: section,
          depth: depth,
          scope: WebworkRenderScope(
            document: doc,
            registry: WebworkContentViewRegistry()
              ..register(WebworkSectionType.container,
                  (context, data) => const Text('a paragraph of body text')),
            resolver: doc.resolveRef,
          ),
        ),
      ),
    ),
  ));
  return tester.widget<WebworkHeadline>(find.byType(WebworkHeadline));
}

double? sizeOf(WidgetTester tester, String text) =>
    tester.widget<Text>(find.text(text)).style?.fontSize;

void main() {
  testWidgets(
      'WONEPRPD63-W1: a headline at depth six is a level-six heading [0930]',
      (tester) async {
    final headline = await framed(tester, 6);
    expect(headline.level, 6);
    expect(headline.clamped, isFalse);
    expect(find.byKey(const Key('webwork-headline-clamped')), findsNothing);
    expect(sizeOf(tester, 'Depth 6'), 14);
  });

  testWidgets(
      'WONEPRPD63-W2: at depth seven and eight it is a bold paragraph — the '
      'same level, and not the same widget [0930]', (tester) async {
    for (final depth in [7, 8]) {
      final headline = await framed(tester, depth);
      expect(headline.level, 6);
      expect(headline.clamped, isTrue);
      expect(find.byKey(const Key('webwork-headline-clamped')),
          findsOneWidget);
      final drawn = tester.widget<Text>(find.text('Depth $depth'));
      expect(drawn.style?.fontWeight, FontWeight.bold);
      expect(drawn.style?.fontSize, isNull,
          reason: 'a paragraph takes the size of the text around it; a '
              'heading size would make it a heading again');
    }
  });

  testWidgets(
      'WONEPRPD63-W3: a clamped heading is drawn at the size of the body '
      'text beside it [0930]', (tester) async {
    await framed(tester, 7);
    final heading = tester.getSize(find.text('Depth 7'));
    final body = tester.getSize(find.text('a paragraph of body text'));
    expect(heading.height, body.height);
  });

  testWidgets('WONEPRPD63-W4: levels one to five are unchanged [0930]',
      (tester) async {
    const sizes = [28.0, 24.0, 20.0, 18.0, 16.0];
    for (var depth = 1; depth <= 5; depth++) {
      final headline = await framed(tester, depth);
      expect(headline.level, depth);
      expect(headline.clamped, isFalse);
      expect(sizeOf(tester, 'Depth $depth'), sizes[depth - 1]);
    }
  });
}
