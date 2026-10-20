/// wonetestb1 — a container section shows its children (D4 §3.7, D5 §6), in a
/// tab and embedded, instead of the registry's "(empty section)" fallback.
///
/// Through the real registration and the real shell, because what is asserted
/// is what both roots draw.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

const locator = 'b1.webwork';
const idRoot = 'b1000000-0000-4000-8000-000000000001';
const idChapter = 'b1000000-0000-4000-8000-000000000002';
const idNote = 'b1000000-0000-4000-8000-000000000003';
const idEmbedded = 'b1000000-0000-4000-8000-000000000004';
const idHost = 'b1000000-0000-4000-8000-000000000005';
const idEmpty = 'b1000000-0000-4000-8000-000000000006';
const idInner = 'b1000000-0000-4000-8000-000000000007';

WebworkSection textSection(String id, String headline, String text) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      content: {
        'blocks': [
          {
            'id': 'blk-$id',
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': text},
              ],
            },
          },
        ],
      },
    );

/// Root ⟶ Chapter (container: Note as a sub-section, Quoted embedded, Inner
/// container holding a back-reference to Chapter) and Host (text, embedding
/// Chapter), and an Empty container.
WebworkDocument document() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(id: idRoot, headline: 'Root',
        type: WebworkSectionType.container),
  ]);
  d
    ..attachSection(WebworkSection(
        id: idChapter, headline: 'Chapter',
        type: WebworkSectionType.container))
    ..attachSection(textSection(idNote, 'Chapter note', 'Note text'))
    ..attachSection(textSection(idEmbedded, 'Quoted', 'Quoted text'))
    ..attachSection(WebworkSection(
        id: idInner, headline: 'Inner',
        type: WebworkSectionType.container))
    ..attachSection(WebworkSection(
        id: idEmpty, headline: 'Empty',
        type: WebworkSectionType.container))
    ..attachSection(WebworkSection(
      id: idHost,
      headline: 'Host',
      type: WebworkSectionType.text,
      content: {
        'blocks': [
          {
            'id': 'blk-embed',
            'type': webworkEmbedBlockType,
            'data': {webworkEmbedRefKey: '#$idChapter'},
          },
        ],
      },
    ))
    ..insertChild(idRoot, null, const WebworkRef(sectionId: idChapter))
    ..insertChild(idRoot, null, const WebworkRef(sectionId: idHost))
    ..insertChild(idRoot, null, const WebworkRef(sectionId: idEmpty))
    // Stored order: the sub-section first, then the embedded one.
    ..insertChild(idChapter, null, const WebworkRef(sectionId: idNote))
    ..insertChild(idChapter, null, const WebworkRef(sectionId: idEmbedded),
        embedded: true)
    ..insertChild(idChapter, null, const WebworkRef(sectionId: idInner))
    ..insertChild(idInner, null, const WebworkRef(sectionId: idChapter));
  d.insertChild(idHost, null, const WebworkRef(sectionId: idChapter),
      embedded: true);
  d.markClean();
  return d;
}

Future<WebworkAppState> open(WidgetTester tester, String sectionId) async {
  tester.view.physicalSize = const Size(1600, 1200);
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
    ..openDocument(WebworkOpenDocument(locator: locator, document: document()))
    ..openSection(locator: locator, sectionId: sectionId);
  await tester.pumpAndSettle();
  return state;
}

Finder frameOf(String id) => find.byKey(Key('webwork-embed-edit-$id'));

Finder inBody(Finder f) => find.descendant(
    of: find.byType(WebworkSectionEditor), matching: f);

void main() {
  testWidgets('WONETESTB1-C1: a container in a tab draws its children, the '
      'embedded one first, then the sub-sections; no fallback [1013]',
      (tester) async {
    await open(tester, idChapter);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('No editor registered'), findsNothing);
    expect(inBody(find.text('Note text')), findsOneWidget);
    expect(inBody(find.text('Quoted text')), findsOneWidget,
        reason: 'drawn once: the body places it, no slot list repeats it');
    expect(find.byKey(const Key('webwork-embed-slots')), findsNothing);
    final quoted = tester.getTopLeft(inBody(find.text('Quoted text')));
    final note = tester.getTopLeft(inBody(find.text('Note text')));
    expect(quoted.dy, lessThan(note.dy),
        reason: 'D5 §7 walk order: embedded children, then sub-sections');
    for (final id in [idNote, idEmbedded, idInner]) {
      expect(frameOf(id), findsOneWidget, reason: '$id opens in its own tab');
    }
  });

  testWidgets('WONETESTB1-C2: a child is drawn one level down — its headline '
      'rebased to level 1 under a tab [1013]', (tester) async {
    await open(tester, idChapter);
    final headline = tester.widget<WebworkHeadline>(find.ancestor(
        of: inBody(find.text('Chapter note')),
        matching: find.byType(WebworkHeadline)));
    expect(headline.level, 1);
  });

  testWidgets('WONETESTB1-C3: a back-reference to the container is a cycle '
      'marker, not a recursion [1013]', (tester) async {
    await open(tester, idChapter);
    expect(tester.takeException(), isNull);
    expect(inBody(find.byKey(const Key('webwork-embed-cycle'))),
        findsOneWidget);
  });

  testWidgets('WONETESTB1-C4: a child collapses to its headline and expands '
      'again [1013]', (tester) async {
    await open(tester, idChapter);
    await tester.tap(find.byKey(const Key('webwork-container-toggle-$idNote')));
    await tester.pumpAndSettle();
    expect(inBody(find.text('Note text')), findsNothing);
    expect(find.byKey(const Key('webwork-container-collapsed-$idNote')),
        findsOneWidget);
    expect(inBody(find.text('Quoted text')), findsOneWidget);
    await tester.tap(find.byKey(const Key('webwork-container-toggle-$idNote')));
    await tester.pumpAndSettle();
    expect(inBody(find.text('Note text')), findsOneWidget);
  });

  testWidgets('WONETESTB1-C5: an embedded container draws its children inside '
      'its frame, one level deeper [1013]', (tester) async {
    await open(tester, idHost);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('No editor registered'), findsNothing);
    expect(frameOf(idChapter), findsOneWidget);
    expect(inBody(find.text('Note text')), findsOneWidget);
    final note = tester.widget<WebworkHeadline>(find.ancestor(
        of: inBody(find.text('Chapter note')),
        matching: find.byType(WebworkHeadline)));
    expect(note.level, 2, reason: 'Host tab → Chapter at 1 → its child at 2');
  });

  testWidgets('WONETESTB1-C6: an empty container says so [1013]',
      (tester) async {
    await open(tester, idEmpty);
    expect(find.byKey(const Key('webwork-container-empty')), findsOneWidget);
    expect(find.text(WebworkContainerBody.emptyText), findsOneWidget);
  });

  testWidgets('WONETESTB1-C7: a child\'s open control opens it in a tab '
      '[1013]', (tester) async {
    final state = await open(tester, idChapter);
    await tester.tap(frameOf(idNote));
    await tester.pumpAndSettle();
    expect(state.workspace.activeTab!.sectionId, idNote);
  });
}
