/// woneprpd66 — "Embed section…" in the editor's selection menu (D6 §3.2).
///
/// The real shell over the real editor. The menu is opened the way a typed
/// `/` opens it, the entry is chosen, and the shell's section picker answers.
/// What is asserted is the SECTION: the embed is a child slot and a block of
/// the body, written as one undo entry, in the form the workspace resolves.
library;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const locator = 'd66.webwork';
const otherLocator = 'd66-other.webwork';
const idRoot = 'd6600000-0000-4000-8000-000000000001';
const idNote = 'd6600000-0000-4000-8000-000000000002';
const idTarget = 'd6600000-0000-4000-8000-000000000003';
const idHolder = 'd6600000-0000-4000-8000-000000000004';
const idFarRoot = 'd6600000-0000-4000-8000-000000000011';
const idFar = 'd6600000-0000-4000-8000-000000000012';

Map<String, Object?> paragraph(String id, String text) => {
      'id': id,
      'type': 'paragraph',
      'data': {
        'delta': [
          {'insert': text},
        ],
      },
    };

WebworkSection text(String id, String headline, List<Object?> blocks) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      content: {'format': webworkDocFormat, 'blocks': blocks},
    );

/// `Holder` embeds `A note`, so embedding `Holder` into `A note` is a cycle.
WebworkDocument doc() {
  final d = WebworkDocument(rootId: idRoot)
    ..adoptSection(WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ))
    ..adoptSection(text(idNote, 'A note', [
      paragraph('blk-one', 'First'),
      paragraph('blk-two', 'Second'),
      paragraph('blk-three', 'Third'),
    ]))
    ..adoptSection(text(idTarget, 'Target', [paragraph('blk-t', 'Shown')]))
    ..adoptSection(text(idHolder, 'Holder', [paragraph('blk-h', 'Holds')]));
  for (final id in [idNote, idTarget, idHolder]) {
    d.insertChild(idRoot, null, WebworkRef(sectionId: id));
  }
  webworkInsertReference(
    host: d.sections[idHolder]!,
    ref: WebworkRef.section(idNote),
    newId: () => 'blk-holder-embed',
  );
  d.markClean();
  return d;
}

WebworkDocument farDoc() {
  final d = WebworkDocument(rootId: idFarRoot)
    ..adoptSection(WebworkSection(
      id: idFarRoot,
      headline: 'Far root',
      type: WebworkSectionType.container,
    ))
    ..adoptSection(text(idFar, 'Far away', [paragraph('blk-f', 'Distant')]));
  d.insertChild(idFarRoot, null, WebworkRef(sectionId: idFar));
  d.markClean();
  return d;
}

typedef Rig = ({WebworkAppState state, WebworkDocument document});

Future<Rig> open(WidgetTester tester, {bool withFar = false}) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: InMemoryWebworkKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [LocalFileSystemStorage()],
    ),
    keys: keys,
  );
  addTearDown(state.dispose);
  state.registry.register(
    WebworkSectionType.text,
    (context, data) => data.depth == 0
        ? WebworkDocumentEditor(data: data)
        : WebworkTextSectionBody(data: data),
  );
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: state,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    ),
  ));
  final document = doc();
  if (withFar) {
    state.workspace.openDocument(
        WebworkOpenDocument(locator: otherLocator, document: farDoc()));
  }
  state.workspace
      .openDocument(WebworkOpenDocument(locator: locator, document: document));
  state.workspace.openSection(locator: locator, sectionId: idNote);
  await tester.pumpAndSettle();
  return (state: state, document: document);
}

AppFlowyEditor editorWidget(WidgetTester tester) =>
    tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor).first);

/// Puts the caret at the end of top-level block [block] and opens the
/// selection menu as a typed `/` does.
Future<void> openMenu(WidgetTester tester, int block) async {
  final editor = editorWidget(tester);
  final state = editor.editorState;
  final node = state.document.nodeAtPath([block])!;
  state.selection = Selection.collapsed(
    Position(path: [block], offset: node.delta!.length),
  );
  await tester.pumpAndSettle();
  final slash = editor.characterShortcutEvents
      .singleWhere((event) => event.character == '/');
  expect(await slash.handler(state), isTrue);
  await tester.pumpAndSettle();
}

Future<void> chooseEmbed(WidgetTester tester) async {
  // The menu builds its rows as they scroll into view, and the entry is the
  // last of them.
  final entry = find.text(webworkEmbedMenuName);
  await tester.scrollUntilVisible(
    entry,
    60,
    scrollable: find
        .descendant(
          of: find.byType(SelectionMenuWidget),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
  await tester.tap(entry);
  await tester.pumpAndSettle();
}

List<Map> blocksOf(WebworkDocument document) =>
    (document.sections[idNote]!.content['blocks'] as List).cast<Map>();

String textOf(Map block) => [
      for (final run in ((block['data'] as Map)['delta'] as List? ?? const []))
        (run as Map)['insert'],
    ].join();

List<String> embedsIn(WebworkDocument document) => [
      for (final block in blocksOf(document))
        if (block['type'] == webworkEmbedBlockType)
          (block['data'] as Map)[webworkEmbedRefKey] as String,
    ];

void main() {
  testWidgets(
      'WONEPRPD66-1: the entry opens the picker, and the pick is embedded '
      'after the caret\'s block as a bare #<uuid> [0930]', (tester) async {
    final rig = await open(tester);

    await openMenu(tester, 1);
    await chooseEmbed(tester);

    expect(find.byKey(const Key('webwork-section-picker')), findsOneWidget);
    expect(find.text('Embed section'), findsOneWidget);
    // The question has one answer here, so it is not put.
    expect(find.byKey(const Key('webwork-pick-embedded')), findsNothing);

    await tester.tap(find.byKey(const Key('webwork-pick-$idTarget')));
    await tester.pumpAndSettle();

    final blocks = blocksOf(rig.document);
    expect([for (final b in blocks) b['type']],
        ['paragraph', 'paragraph', webworkEmbedBlockType, 'paragraph']);
    expect((blocks[2]['data'] as Map)[webworkEmbedRefKey], '#$idTarget');
    // The slash that opened the menu is not left in the text.
    expect(textOf(blocks[1]), 'Second');
    // The slot and its place are one reference.
    final slots = rig.document.sections[idNote]!.children;
    expect(slots.single.ref.sectionId, idTarget);
    expect(slots.single.embedded, isTrue);
    // And the editor draws it.
    expect(find.text('Shown'), findsOneWidget);
  });

  testWidgets(
      'WONEPRPD66-2: one undo takes the slot and the block away together '
      '[0930]', (tester) async {
    final rig = await open(tester);
    await openMenu(tester, 0);
    await chooseEmbed(tester);
    final history = rig.state.undoFor(locator)!;
    final before = history.undoCount;
    await tester.tap(find.byKey(const Key('webwork-pick-$idTarget')));
    await tester.pumpAndSettle();
    expect(embedsIn(rig.document), ['#$idTarget']);

    expect(history.undoCount, before + 1);
    expect(history.hasUnsaved('Insert reference'), isTrue);
    await history.undo();
    await tester.pumpAndSettle();

    expect(embedsIn(rig.document), isEmpty);
    expect(rig.document.sections[idNote]!.children, isEmpty);
    expect(find.text('Shown'), findsNothing);
  });

  testWidgets(
      'WONEPRPD66-3: a pick that would make the section embed itself is '
      'refused, with the cycle named [0930]', (tester) async {
    final rig = await open(tester);
    await openMenu(tester, 0);
    await chooseEmbed(tester);

    final row = tester.widget<ListTile>(
        find.byKey(const Key('webwork-pick-$idHolder')));
    expect(row.enabled, isFalse);
    expect(find.textContaining('Would embed itself: A note → Holder → A note'),
        findsOneWidget);

    await tester.tap(find.byKey(const Key('webwork-pick-$idHolder')),
        warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('webwork-section-picker')), findsOneWidget);
    expect(embedsIn(rig.document), isEmpty);
    expect(rig.document.sections[idNote]!.children, isEmpty);
  });

  testWidgets(
      'WONEPRPD66-4: a section of another open document is embedded with '
      'that document\'s locator [0930]', (tester) async {
    final rig = await open(tester, withFar: true);
    await openMenu(tester, 2);
    await chooseEmbed(tester);
    await tester.tap(find.byKey(const Key('webwork-pick-$idFar')));
    await tester.pumpAndSettle();

    expect(embedsIn(rig.document), ['$otherLocator#$idFar']);
    expect(find.text('Distant'), findsOneWidget);
  });

  testWidgets(
      'WONEPRPD66-5: cancelling the picker changes nothing but the slash '
      '[0930]', (tester) async {
    final rig = await open(tester);
    await openMenu(tester, 1);
    await chooseEmbed(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect([for (final b in blocksOf(rig.document)) textOf(b)],
        ['First', 'Second', 'Third']);
    expect(rig.document.sections[idNote]!.children, isEmpty);
  });

  testWidgets(
      'WONEPRPD66-7: from inside a nested list item the embed goes after '
      'the outermost block, not to the end [0930]', (tester) async {
    final rig = await open(tester);
    rig.document.updateContent(idNote, {
      'format': webworkDocFormat,
      'blocks': [
        paragraph('blk-one', 'First'),
        {
          'id': 'blk-list',
          'type': 'bulleted_list',
          'data': {
            'delta': [
              {'insert': 'Outer'},
            ],
          },
          'children': [
            {
              'id': 'blk-inner',
              'type': 'bulleted_list',
              'data': {
                'delta': [
                  {'insert': 'Inner'},
                ],
              },
            },
          ],
        },
        paragraph('blk-three', 'Third'),
      ],
    });
    await tester.pumpAndSettle();

    final editor = editorWidget(tester);
    editor.editorState.selection =
        Selection.collapsed(Position(path: [1, 0], offset: 5));
    await tester.pumpAndSettle();
    final slash = editor.characterShortcutEvents
        .singleWhere((event) => event.character == '/');
    expect(await slash.handler(editor.editorState), isTrue);
    await tester.pumpAndSettle();
    await chooseEmbed(tester);
    await tester.tap(find.byKey(const Key('webwork-pick-$idTarget')));
    await tester.pumpAndSettle();

    expect([for (final b in blocksOf(rig.document)) b['type']],
        ['paragraph', 'bulleted_list', webworkEmbedBlockType, 'paragraph']);
  });

  testWidgets(
      'WONEPRPD66-6: a read-only body, and one with no shell, offer no entry '
      '[0930]', (tester) async {
    final rig = await open(tester);
    final section = rig.document.sections[idNote]!;
    final scope = rig.state.renderScopeFor(rig.document);

    final offered = WebworkDocumentEditor.menuItemsFor(
      WebworkContentViewContext(
        scope: scope,
        section: section,
        mode: WebworkViewMode.rendered,
        onEmbedSection: (_) async {},
      ),
    );
    expect(offered.map((item) => item.name), contains(webworkEmbedMenuName));

    for (final data in [
      WebworkContentViewContext(
        scope: scope,
        section: section,
        mode: WebworkViewMode.rendered,
        readOnly: true,
        onEmbedSection: (_) async {},
      ),
      // No shell to ask.
      WebworkContentViewContext(
        scope: scope,
        section: section,
        mode: WebworkViewMode.rendered,
      ),
    ]) {
      expect(
        WebworkDocumentEditor.menuItemsFor(data).map((item) => item.name),
        isNot(contains(webworkEmbedMenuName)),
      );
    }
  });
}
