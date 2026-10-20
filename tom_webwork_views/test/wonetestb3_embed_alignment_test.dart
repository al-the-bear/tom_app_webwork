/// wonetestb3 — an embedded section's frame starts at the host's text column
/// whatever its body's width. AppFlowy centres a block narrower than its
/// column, so a narrow body (a password's projection, an empty container)
/// used to start mid-pane while a wide one started at the text column.
///
/// Through the real registration and the real shell: the editor's block
/// layout is what is under test.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

const locator = 'b3.webwork';
const idRoot = 'b3000000-0000-4000-8000-000000000001';
const idHost = 'b3000000-0000-4000-8000-000000000002';
const idEmpty = 'b3000000-0000-4000-8000-000000000003';
const idNote = 'b3000000-0000-4000-8000-000000000004';

Map<String, Object?> embed(String id, String target) => {
      'id': id,
      'type': webworkEmbedBlockType,
      'data': {webworkEmbedRefKey: '#$target'},
    };

WebworkDocument document() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(id: idRoot, headline: 'Root',
        type: WebworkSectionType.container),
  ]);
  d
    ..attachSection(WebworkSection(
      id: idHost,
      headline: 'Host',
      type: WebworkSectionType.text,
      content: {
        'blocks': [
          {
            'id': 'blk-p',
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'Host paragraph'},
              ],
            },
          },
          embed('blk-e1', idEmpty),
          embed('blk-e2', idNote),
        ],
      },
    ))
    // Narrow body: an empty container says one short line.
    ..attachSection(WebworkSection(
        id: idEmpty, headline: 'Empty part',
        type: WebworkSectionType.container))
    // Wide body: text.
    ..attachSection(WebworkSection(
      id: idNote,
      headline: 'Wide part',
      type: WebworkSectionType.text,
      content: {
        'blocks': [
          {
            'id': 'blk-n',
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'A' * 300},
              ],
            },
          },
        ],
      },
    ))
    ..insertChild(idRoot, null, const WebworkRef(sectionId: idHost))
    ..insertChild(idHost, null, const WebworkRef(sectionId: idEmpty),
        embedded: true)
    ..insertChild(idHost, null, const WebworkRef(sectionId: idNote),
        embedded: true);
  d.markClean();
  return d;
}

void main() {
  testWidgets('WONETESTB3-A1: a narrow and a wide embedded frame both start '
      'at the host\'s text column [1013]', (tester) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final keys = WebworkKeyController(
      provider: WebworkKeyProvider(),
      store: TomInMemoryKeyStore(),
    );
    final state = WebworkAppState(
      workspace: WebworkWorkspaceController(),
      lifecycle: WebworkLifecycleController(
        keys: keys,
        backends: const [TomLocalFileSystemStorage()],
      ),
      keys: keys,
    );
    addTearDown(state.dispose);
    registerWebworkContentViews(state);
    await tester.pumpWidget(MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    ));
    state.workspace
      ..openDocument(
          WebworkOpenDocument(locator: locator, document: document()))
      ..openSection(locator: locator, sectionId: idHost);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    Finder inEditor(Finder f) =>
        find.descendant(of: find.byType(WebworkSectionEditor), matching: f);
    final column = tester
        .getTopLeft(inEditor(
            find.textContaining('Host paragraph', findRichText: true)).first)
        .dx;
    final narrow = tester.getTopLeft(inEditor(find.text('Empty part'))).dx;
    final wide = tester.getTopLeft(inEditor(find.text('Wide part'))).dx;
    expect(narrow, wide, reason: 'both frames start at the same x');
    expect((narrow - column).abs(), lessThan(1),
        reason: 'and that x is the host\'s text column');
  });
}
