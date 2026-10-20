/// woneprpd65 — the icon bar's formatting group commands the text editor.
///
/// D6 §4 makes the shell icon bar's formatting group the single rich-text
/// toolbar. These cases stand the real shell up over the real editor, put a
/// selection into the editor, and press the group's controls. What is asserted
/// is the SECTION: a control changes the stored body through the D2 §2.3
/// mutation API, as typing does.
library;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const locator = 'd65.webwork';
const idRoot = 'd6500000-0000-4000-8000-000000000001';
const idText = 'd6500000-0000-4000-8000-000000000002';
const idOther = 'd6500000-0000-4000-8000-000000000003';

Map<String, Object?> paragraph(String id, String text) => {
      'id': id,
      'type': 'paragraph',
      'data': {
        'delta': [
          {'insert': text},
        ],
      },
    };

WebworkDocument doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ),
    WebworkSection(
      id: idText,
      headline: 'A note',
      type: WebworkSectionType.text,
      content: {
        'blocks': [
          paragraph('blk-one', 'Hello world'),
          paragraph('blk-two', 'Second line'),
        ],
      },
    ),
    WebworkSection(
      id: idOther,
      headline: 'Another note',
      type: WebworkSectionType.text,
      content: {
        'blocks': [paragraph('blk-x', 'Elsewhere')],
      },
    ),
  ]);
  d.insertChild(idRoot, null, WebworkRef(sectionId: idText));
  d.insertChild(idRoot, null, WebworkRef(sectionId: idOther));
  d.markClean();
  return d;
}

typedef Rig = ({WebworkAppState state, WebworkDocument document});

Future<Rig> open(WidgetTester tester, {Size size = const Size(1600, 900)}) async {
  tester.view.physicalSize = size;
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
  state.registry.register(
    WebworkSectionType.text,
    (context, data) => WebworkDocumentEditor(data: data),
  );
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: state,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    ),
  ));
  final document = doc();
  state.workspace
      .openDocument(WebworkOpenDocument(locator: locator, document: document));
  state.workspace.openSection(locator: locator, sectionId: idText);
  await tester.pumpAndSettle();
  return (state: state, document: document);
}

EditorState editorOf(WidgetTester tester) =>
    tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;

/// Selects characters [from]..[to] of block [block].
Future<void> select(
  WidgetTester tester,
  int block,
  int from,
  int to,
) async {
  editorOf(tester).selection = Selection(
    start: Position(path: [block], offset: from),
    end: Position(path: [block], offset: to),
  );
  await tester.pumpAndSettle();
}

Future<void> press(WidgetTester tester, String id) async {
  await tester.tap(find.byKey(Key('webwork-format-$id')));
  await tester.pumpAndSettle();
}

IconButton control(WidgetTester tester, String id) =>
    tester.widget<IconButton>(find.byKey(Key('webwork-format-$id')));

List<Map> blocksOf(WebworkDocument document, [String id = idText]) =>
    (document.sections[id]!.content['blocks'] as List).cast<Map>();

List<Map> deltaOf(Map block) =>
    ((block['data'] as Map)['delta'] as List).cast<Map>();

void main() {
  testWidgets(
      'WONEPRPD65-1: with nothing selected the group is there and every '
      'control is disabled [0930]', (tester) async {
    await open(tester);

    for (final id in [
      'bold', 'italic', 'underline', 'strikethrough', 'code', 'link', //
      'bulleted-list', 'numbered-list', 'todo-list', 'indent', 'outdent',
      'divider',
    ]) {
      expect(control(tester, id).onPressed, isNull, reason: id);
    }
    for (final id in ['block', 'text-color', 'background-color']) {
      expect(
        tester
            .widget<PopupMenuButton<Object?>>(find.byWidgetPredicate((w) =>
                w is PopupMenuButton && w.key == Key('webwork-format-$id')))
            .enabled,
        isFalse,
        reason: id,
      );
    }
  });

  testWidgets(
      'WONEPRPD65-2: Bold makes the selected text bold in the SECTION, as one '
      'undoable write, and pressing it again takes it off [0930]',
      (tester) async {
    final r = await open(tester);
    await select(tester, 0, 0, 5);
    expect(control(tester, 'bold').onPressed, isNotNull);
    expect(control(tester, 'bold').isSelected, isFalse);

    await press(tester, 'bold');

    expect(deltaOf(blocksOf(r.document).first), [
      {
        'insert': 'Hello',
        'attributes': {'bold': true},
      },
      {'insert': ' world'},
    ]);
    expect(r.document.dirty, isTrue);
    expect(r.state.undoFor(locator)!.canUndo, isTrue);
    expect(control(tester, 'bold').isSelected, isTrue);

    await r.state.undo(locator);
    await tester.pumpAndSettle();
    expect(deltaOf(blocksOf(r.document).first), [
      {'insert': 'Hello world'},
    ]);

    await select(tester, 0, 0, 5);
    await press(tester, 'bold');
    await press(tester, 'bold');
    expect(deltaOf(blocksOf(r.document).first).first['attributes'],
        anyOf(isNull, isNot(containsPair('bold', true))));
  });

  testWidgets('WONEPRPD65-3: italic, underline, strikethrough and code [0930]',
      (tester) async {
    final r = await open(tester);
    await select(tester, 0, 6, 11);
    for (final id in ['italic', 'underline', 'strikethrough', 'code']) {
      await press(tester, id);
    }
    final run = deltaOf(blocksOf(r.document).first)
        .singleWhere((run) => run['insert'] == 'world');
    expect(run['attributes'], {
      'italic': true,
      'underline': true,
      'strikethrough': true,
      'code': true,
    });
  });

  testWidgets(
      'WONEPRPD65-4: the paragraph-style menu makes a heading at the chosen '
      'level, and back [0930]', (tester) async {
    final r = await open(tester);
    await select(tester, 1, 0, 0);

    await press(tester, 'block');
    await tester.tap(find.byKey(const Key('webwork-format-block-heading-3')));
    await tester.pumpAndSettle();

    final second = blocksOf(r.document)[1];
    expect(second['type'], 'heading');
    expect((second['data'] as Map)['level'], 3);
    expect(deltaOf(second), [
      {'insert': 'Second line'},
    ]);
    expect(blocksOf(r.document).first['type'], 'paragraph',
        reason: 'only the selected block');

    await press(tester, 'block');
    await tester.tap(find.byKey(const Key('webwork-format-block-paragraph')));
    await tester.pumpAndSettle();
    expect(blocksOf(r.document)[1]['type'], 'paragraph');
  });

  testWidgets(
      'WONEPRPD65-5: the list controls turn a block into a list, and the '
      'same control turns it back [0930]', (tester) async {
    final r = await open(tester);
    for (final (id, type) in [
      ('bulleted-list', 'bulleted_list'),
      ('numbered-list', 'numbered_list'),
      ('todo-list', 'todo_list'),
    ]) {
      await select(tester, 0, 0, 0);
      await press(tester, id);
      expect(blocksOf(r.document).first['type'], type, reason: id);
      expect(control(tester, id).isSelected, isTrue, reason: id);
      await press(tester, id);
      expect(blocksOf(r.document).first['type'], 'paragraph', reason: id);
    }
  });

  testWidgets('WONEPRPD65-6: a divider goes in after the block [0930]',
      (tester) async {
    final r = await open(tester);
    await select(tester, 0, 0, 0);
    await press(tester, 'divider');
    expect([for (final b in blocksOf(r.document)) b['type']],
        ['paragraph', 'divider', 'paragraph']);
  });

  testWidgets(
      'WONEPRPD65-7: a colour is stored as the six-digit colour an export '
      'writes into a style, and None takes it off [0930]', (tester) async {
    final r = await open(tester);
    await select(tester, 0, 0, 5);

    await press(tester, 'text-color');
    await tester.tap(find.byKey(const Key('webwork-format-text-color-blue')));
    await tester.pumpAndSettle();
    expect(deltaOf(blocksOf(r.document).first).first['attributes'],
        {'font_color': '#1976D2'});

    final html = webworkRenderClipboard(document: r.document, rootId: idText)
        .html;
    expect(html, contains('color:#1976D2'));

    await select(tester, 0, 0, 5);
    await press(tester, 'text-color');
    await tester.tap(find.byKey(const Key('webwork-format-text-color-none')));
    await tester.pumpAndSettle();
    expect(deltaOf(blocksOf(r.document).first).first['attributes'],
        anyOf(isNull, isNot(contains('font_color'))));
  });

  testWidgets(
      'WONEPRPD65-8: a link needs selected text, and is stored as href '
      '[0930]', (tester) async {
    final r = await open(tester);
    await select(tester, 0, 0, 0);
    expect(control(tester, 'link').onPressed, isNull,
        reason: 'a caret holds no text to link');

    await select(tester, 0, 0, 5);
    await press(tester, 'link');
    await tester.enterText(
        find.byKey(const Key('webwork-format-link-address')),
        'https://example.org');
    await tester.tap(find.byKey(const Key('webwork-format-link-confirm')));
    await tester.pumpAndSettle();

    expect(deltaOf(blocksOf(r.document).first).first['attributes'],
        {'href': 'https://example.org'});
  });

  testWidgets(
      'WONEPRPD65-8b: indent puts a list item under the one before it, and '
      'outdent brings it back [0930]', (tester) async {
    final r = await open(tester);
    for (final block in [0, 1]) {
      await select(tester, block, 0, 0);
      await press(tester, 'bulleted-list');
    }
    await select(tester, 1, 0, 0);

    await press(tester, 'indent');
    expect(blocksOf(r.document), hasLength(1));
    final children = (blocksOf(r.document).single['children'] as List);
    expect(children, hasLength(1));
    expect(deltaOf(children.single as Map), [
      {'insert': 'Second line'},
    ]);

    await press(tester, 'outdent');
    expect(blocksOf(r.document), hasLength(2));
  });

  testWidgets(
      'WONEPRPD65-9: the body of a tab that is no longer in front is not '
      'commanded [0930]', (tester) async {
    final r = await open(tester);
    await select(tester, 0, 0, 5);
    expect(control(tester, 'bold').onPressed, isNotNull);

    r.state.workspace.openSection(locator: locator, sectionId: idRoot);
    await tester.pumpAndSettle();

    expect(control(tester, 'bold').onPressed, isNull);
    expect(deltaOf(blocksOf(r.document).first), [
      {'insert': 'Hello world'},
    ]);
  });

  testWidgets(
      'WONEPRPD65-9b: a body still on screen in another pane is not '
      'commanded while a different section is in front [0930]',
      (tester) async {
    final r = await open(tester);
    await select(tester, 0, 0, 5);

    // The note stays open in the first pane; the root opens beside it and is
    // the active tab.
    r.state.workspace
        .openSection(locator: locator, sectionId: idRoot, split: true);
    await tester.pumpAndSettle();
    expect(find.byType(AppFlowyEditor), findsOneWidget,
        reason: 'the editor is still there, and still registered');
    expect(r.state.workspace.activeTab!.sectionId, idRoot);

    expect(control(tester, 'bold').onPressed, isNull);
  });

  testWidgets(
      'WONEPRPD65-10: on a phone the row has one Formatting button, which '
      'opens the same group as a sheet [0930]', (tester) async {
    final r = await open(tester, size: const Size(390, 800));
    expect(find.byKey(const Key('webwork-format-bold')), findsNothing);
    final button = find.byKey(const Key('webwork-action-formatting'));
    expect(tester.widget<IconButton>(button).onPressed, isNull,
        reason: 'nothing selected yet');

    await select(tester, 0, 0, 5);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-format-sheet')), findsOneWidget);

    await press(tester, 'bold');
    expect(deltaOf(blocksOf(r.document).first).first['attributes'],
        {'bold': true});
  });
}
