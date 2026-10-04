/// woneqr45 item 3 — D5 §6 indent composition, on screen.
///
/// "List/indent depth inside the section is rendered relative to the embed's
/// own indentation; host indent + local indent compose additively."
///
/// Two things broke that. The §3.7 frame padded itself by `depth - 1` steps
/// although it is drawn inside its host's frame, which had already applied
/// its own: every level was counted again at every level below it, so three
/// embeds down a section stood six steps in rather than two. And the text
/// body drew an embed at the left edge even when it sat under a list item, so
/// the host's list depth was dropped. The serialize visitor's half is
/// `WONEQR45-3` in `tom_webwork_core`.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idHost = '45300000-0000-4000-8000-000000000001';
const idB = '45300000-0000-4000-8000-000000000002';
const idC = '45300000-0000-4000-8000-000000000003';
const idD = '45300000-0000-4000-8000-000000000004';

Map<String, Object?> item(String id,
        {List<Map<String, Object?>> children = const []}) =>
    {
      'id': id,
      'type': 'bulleted_list',
      'data': {
        'delta': [
          {'insert': id},
        ],
      },
      if (children.isNotEmpty) 'children': children,
    };

Map<String, Object?> embed(String id, String sectionId) => {
      'id': id,
      'type': webworkEmbedBlockType,
      'data': {webworkEmbedRefKey: '#$sectionId'},
    };

WebworkSection text(String id, String headline, List<Map<String, Object?>> b,
        {String? embeds}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      content: {'format': webworkDocFormat, 'blocks': b},
      children: [
        if (embeds != null)
          WebworkChild(ref: WebworkRef.section(embeds), embedded: true),
      ],
    );

/// Host: `h0`, with an embed of B under it (list depth 1). B: `b0`, `b1`
/// under it, then C at depth 0. C: `c0`, then D. D: `d0`.
WebworkDocument nested() => WebworkDocument.of(rootId: idHost, sections: [
      text(idHost, 'Host', [
        item('h0', children: [embed('eb', idB)]),
      ], embeds: idB),
      text(idB, 'B', [
        item('b0', children: [item('b1')]),
        embed('ec', idC),
      ], embeds: idC),
      text(idC, 'C', [item('c0'), embed('ed', idD)], embeds: idD),
      text(idD, 'D', [item('d0')]),
    ]);

Future<void> frame(WidgetTester tester, WebworkDocument doc) async {
  tester.view.physicalSize = const Size(1200, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: WebworkSectionView(
          section: doc.sections[idHost]!,
          depth: 1,
          scope: WebworkRenderScope(
            document: doc,
            registry: WebworkContentViewRegistry()
              ..register(WebworkSectionType.text,
                  (context, data) => WebworkTextSectionBody(data: data)),
            resolver: doc.resolveRef,
          ),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

/// Where the list item [id] starts, relative to the host's first item.
double x(WidgetTester tester, String id) =>
    tester.getTopLeft(find.text('• $id', findRichText: true)).dx -
    tester.getTopLeft(find.text('• h0', findRichText: true)).dx;

const step = 16.0;

void main() {
  testWidgets('WONEQR45-3W1: each embed level adds one step to where its host '
      'stands, however deep [1004]', (tester) async {
    await frame(tester, nested());

    // B sits under h0 (one list step) and is a section of its own (one frame
    // step); C and D sit at their host's depth 0 and add their frame step.
    expect(x(tester, 'b0'), 2 * step);
    expect(x(tester, 'c0'), 3 * step);
    expect(x(tester, 'd0'), 4 * step);
    expect(x(tester, 'd0') - x(tester, 'c0'), x(tester, 'c0') - x(tester, 'b0'),
        reason: 'linear: no level is counted twice');
  });

  testWidgets('WONEQR45-3W2: a list inside an embed is indented from the '
      'embed, not from the page [1004]', (tester) async {
    await frame(tester, nested());
    expect(x(tester, 'b1') - x(tester, 'b0'), step);
    // The embedded headline stands where the embedded body does.
    final b = tester.getTopLeft(find.text('B')).dx -
        tester.getTopLeft(find.text('• h0', findRichText: true)).dx;
    expect(b, x(tester, 'b0'));
  });

  testWidgets('WONEQR45-3W3: a frame adds one step to its host and a depth-1 '
      'frame none [1004]', (tester) async {
    expect(WebworkSectionView.indentFor(1), 0);
    for (var depth = 2; depth <= 9; depth++) {
      expect(WebworkSectionView.indentFor(depth), step, reason: 'depth $depth');
    }
  });
}
