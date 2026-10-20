/// woneqr24 item 5 — the `code` and `webwork_page_break` blocks in the editor.
///
/// D6 §2.2 lists both; until this the editor package drew neither (it ships
/// no component for them), so a stored one was its generic placeholder and
/// the formatting group's §4 table said "not offered". These cases stand the
/// real shell up over the real editor and press the two new controls, and
/// what is asserted is the SECTION: each writes through the D2 §2.3 mutation
/// API as one undo entry, like every other command.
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

const locator = 'qr24b.webwork';
const idRoot = 'c2400000-0000-4000-8000-0000000000b1';
const idText = 'c2400000-0000-4000-8000-0000000000b2';

Map<String, Object?> block(
  String type,
  String text, [
  Map<String, Object?> attributes = const {},
]) =>
    {
      'type': type,
      'data': {
        ...attributes,
        'delta': [
          {'insert': text},
        ],
      },
    };

Map<String, Object?> paragraph(String id, String text) => {
      'id': id,
      ...block('paragraph', text),
    };

WebworkDocument doc(List<Object?> blocks) {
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
      content: {'format': webworkDocFormat, 'blocks': blocks},
    ),
  ]);
  d.insertChild(idRoot, null, WebworkRef(sectionId: idText));
  d.markClean();
  return d;
}

typedef Rig = ({WebworkAppState state, WebworkDocument document});

Future<Rig> open(
  WidgetTester tester, {
  List<Object?>? blocks,
}) async {
  tester.view.physicalSize = const Size(1600, 900);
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
  final document = doc(blocks ??
      [
        paragraph('blk-one', 'Hello world'),
        paragraph('blk-two', 'Second line'),
      ]);
  state.workspace
      .openDocument(WebworkOpenDocument(locator: locator, document: document));
  state.workspace.openSection(locator: locator, sectionId: idText);
  await tester.pumpAndSettle();
  return (state: state, document: document);
}

EditorState editorOf(WidgetTester tester) =>
    tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;

Future<void> select(WidgetTester tester, int block, int from, int to) async {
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

List<Map> blocksOf(WebworkDocument document) =>
    (document.sections[idText]!.content['blocks'] as List).cast<Map>();

List<String> typesOf(WebworkDocument document) =>
    [for (final b in blocksOf(document)) b['type'] as String];

Map dataOf(Map block) => block['data'] as Map;

String textOf(Map block) =>
    ((dataOf(block)['delta'] as List).cast<Map>()).map((r) => r['insert']).join();

int undoCount(Rig r) => r.state.undoFor(locator)!.undoCount;

void main() {
  testWidgets(
      'WONEQR24-B1: the code-block control makes the block a `code` block in '
      'the SECTION, plain, as one undo entry; it shows on; pressing it again '
      'makes it a paragraph [1005]', (tester) async {
    final r = await open(tester);
    await select(tester, 0, 0, 0);
    expect(control(tester, 'code-block').isSelected, isFalse);
    final before = undoCount(r);

    await press(tester, 'code-block');

    expect(typesOf(r.document), ['code', 'paragraph']);
    expect(dataOf(blocksOf(r.document).first)['language'], '');
    expect(textOf(blocksOf(r.document).first), 'Hello world');
    expect(undoCount(r), before + 1);
    expect(r.document.dirty, isTrue);
    expect(control(tester, 'code-block').isSelected, isTrue);
    // The editor draws it as the code component, not a placeholder.
    expect(find.byKey(const Key('webwork-code-block-language-label')),
        findsOneWidget);

    await press(tester, 'code-block');
    expect(typesOf(r.document), ['paragraph', 'paragraph']);
    expect(textOf(blocksOf(r.document).first), 'Hello world');
    expect(control(tester, 'code-block').isSelected, isFalse);

    await r.state.undo(locator);
    await tester.pumpAndSettle();
    expect(typesOf(r.document), ['code', 'paragraph']);
  });

  testWidgets(
      'WONEQR24-B2: the page-break control puts a `webwork_page_break` after '
      'the block, as one undo entry, and undo takes it out [1005]',
      (tester) async {
    final r = await open(tester);
    await select(tester, 0, 0, 0);
    final before = undoCount(r);

    await press(tester, 'page-break');

    expect(typesOf(r.document), ['paragraph', 'webwork_page_break', 'paragraph']);
    expect(undoCount(r), before + 1);
    expect(find.byKey(const Key('webwork-editor-page-break')), findsOneWidget);
    expect(find.text(webworkPageBreakLabel), findsOneWidget);

    await r.state.undo(locator);
    await tester.pumpAndSettle();
    expect(typesOf(r.document), ['paragraph', 'paragraph']);
    expect(find.byKey(const Key('webwork-editor-page-break')), findsNothing);
  });

  testWidgets(
      'WONEQR24-B3: the language is chosen on the block and stored as one '
      'undo entry; the sink keeps it when the block is re-set [1005]',
      (tester) async {
    final r = await open(tester, blocks: [
      block('code', 'print(1);'),
      paragraph('blk-two', 'After'),
    ]);
    await select(tester, 0, 0, 0);
    expect(find.text('plain'), findsOneWidget);
    final before = undoCount(r);

    await tester.tap(find.byKey(const Key('webwork-code-block-language')));
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const Key('webwork-code-block-language-dart')));
    await tester.pumpAndSettle();

    expect(dataOf(blocksOf(r.document).first)['language'], 'dart');
    expect(textOf(blocksOf(r.document).first), 'print(1);');
    expect(undoCount(r), before + 1);
    expect(find.text('dart'), findsOneWidget);

    // Setting a code block to code again — a multi-block selection does
    // this to every block in it — keeps the language it has; a block that
    // was not one starts plain. (The toolbar control would toggle a
    // selection that starts in a code block back to paragraphs, so the
    // command is sent to the sink as the control sends it.)
    editorOf(tester).selection = Selection(
      start: Position(path: [0], offset: 0),
      end: Position(path: [1], offset: 2),
    );
    await tester.pumpAndSettle();
    await r.state.richText.sink!
        .apply(const WebworkSetBlock(WebworkRichTextBlock.code));
    await tester.pumpAndSettle();
    expect(typesOf(r.document), ['code', 'code']);
    expect(dataOf(blocksOf(r.document)[0])['language'], 'dart');
    expect(dataOf(blocksOf(r.document)[1])['language'], '');

    await r.state.undo(locator);
    await r.state.undo(locator);
    await tester.pumpAndSettle();
    // Back to the stored block, which carried no language key at all.
    expect(typesOf(r.document), ['code', 'paragraph']);
    expect(dataOf(blocksOf(r.document).first).containsKey('language'), isFalse);
  });

  testWidgets(
      'WONEQR24-B4: Enter inside a code block puts a newline in the block, '
      'not a new block; in a paragraph it declines [1005]', (tester) async {
    final r = await open(tester, blocks: [
      block('code', 'print(1);', {'language': 'dart'}),
      paragraph('blk-two', 'After'),
    ]);
    // Registered ahead of the package's Enter, or it never runs.
    final editor = tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor));
    expect(editor.characterShortcutEvents.first,
        same(webworkInsertNewLineInCodeBlock));

    await select(tester, 0, 9, 9);
    expect(await webworkInsertNewLineInCodeBlock.handler(editorOf(tester)),
        isTrue);
    await tester.pumpAndSettle();
    expect(typesOf(r.document), ['code', 'paragraph']);
    expect(textOf(blocksOf(r.document).first), 'print(1);\n');

    await select(tester, 1, 0, 0);
    expect(await webworkInsertNewLineInCodeBlock.handler(editorOf(tester)),
        isFalse);
  });

  test(
      'WONEQR24-B5: both blocks round-trip through WebworkBlocksCodec, the '
      'language with them [1005]', () {
    const codec = WebworkBlocksCodec();
    final content = <String, Object?>{
      'format': webworkDocFormat,
      'blocks': [
        {'id': 'c1', ...block('code', 'a = 1\nb = 2', {'language': 'python'})},
        {'id': 'p1', 'type': 'webwork_page_break', 'data': <String, Object?>{}},
        {'id': 'c2', ...block('code', 'plain')},
      ],
    };
    final document = codec.documentFromContent(content);
    expect(document.root.children.map((n) => n.type),
        ['code', 'webwork_page_break', 'code']);
    expect(webworkCodeBlockLanguageOf(document.root.children[0]), 'python');
    expect(webworkCodeBlockLanguageOf(document.root.children[2]), '');

    final back = codec.contentFromDocument(document);
    final blocks = (back['blocks'] as List).cast<Map>();
    expect([for (final b in blocks) b['type']],
        ['code', 'webwork_page_break', 'code']);
    expect([for (final b in blocks) b['id']], ['c1', 'p1', 'c2']);
    expect(dataOf(blocks[0])['language'], 'python');
    expect(textOf(blocks[0]), 'a = 1\nb = 2');
    // Stored without one, written back without one (D6 §2.2: as read).
    expect(dataOf(blocks[2]).containsKey('language'), isFalse);
    // What the nodes this package makes store.
    final made = codec.contentFromDocument(Document(
      root: pageNode(children: [
        Node(
          type: webworkCodeBlockNodeType,
          attributes: {
            blockComponentDelta: (Delta()..insert('x')).toJson(),
            webworkCodeBlockLanguageKey: 'yaml',
          },
        ),
        webworkPageBreakNode(),
      ]),
    ));
    final madeBlocks = (made['blocks'] as List).cast<Map>();
    expect(madeBlocks[0]['type'], 'code');
    expect(dataOf(madeBlocks[0])['language'], 'yaml');
    expect(madeBlocks[1]['type'], 'webwork_page_break');
    expect(const WebworkRichTextCodec().project(made).map((b) => b.runtimeType),
        [WebworkCodeBlock, WebworkPageBreakBlock]);
  });

  testWidgets(
      'WONEQR24-B6: the read-only body draws a code block with its language '
      'and a page break with its label [1005]', (tester) async {
    final document = doc([
      block('code', 'print(1);', {'language': 'dart'}),
      {'type': 'webwork_page_break', 'data': <String, Object?>{}},
      block('code', 'no language'),
    ]);
    final data = WebworkContentViewContext(
      scope: WebworkRenderScope(
        document: document,
        registry: WebworkContentViewRegistry(),
        resolver: (ref) => document.sections[ref.sectionId],
      ),
      section: document.sections[idText]!,
      depth: 1,
      readOnly: true,
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: WebworkTextSectionBody(data: data)),
      ),
    ));
    expect(find.byKey(const Key('webwork-block-code')), findsNWidgets(2));
    expect(find.byKey(const Key('webwork-block-code-language')),
        findsOneWidget);
    expect(find.text('dart'), findsOneWidget);
    expect(find.text('print(1);'), findsOneWidget);
    expect(find.text('no language'), findsOneWidget);
    expect(find.byKey(const Key('webwork-block-page-break')), findsOneWidget);
    expect(find.text(webworkPageBreakLabel), findsOneWidget);
  });

  testWidgets(
      'WONEQR24-B8: an editor opened over a stored body draws both blocks as '
      'their components, and writes nothing on open [1005]', (tester) async {
    final r = await open(tester, blocks: [
      paragraph('blk-one', 'Before'),
      block('code', 'print(1);', {'language': 'dart'}),
      {'type': 'webwork_page_break', 'data': <String, Object?>{}},
      paragraph('blk-two', 'After'),
    ]);
    expect(find.byKey(const Key('webwork-code-block-language-label')),
        findsOneWidget);
    expect(find.text('dart'), findsOneWidget);
    expect(find.byKey(const Key('webwork-editor-page-break')), findsOneWidget);
    expect(r.document.dirty, isFalse);
    expect(typesOf(r.document),
        ['paragraph', 'code', 'webwork_page_break', 'paragraph']);
  });

  testWidgets(
      'WONEQR24-B9: with no body the two controls are disabled, not absent '
      '[1005]', (tester) async {
    await open(tester);
    expect(control(tester, 'code-block').onPressed, isNull);
    expect(control(tester, 'page-break').onPressed, isNull);
    await select(tester, 0, 0, 0);
    expect(control(tester, 'code-block').onPressed, isNotNull);
    expect(control(tester, 'page-break').onPressed, isNotNull);
  });
}
