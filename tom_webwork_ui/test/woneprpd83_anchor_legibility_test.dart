/// woneprpd83 — the annotation panel says what an annotation anchors on.
///
/// woneprpc67 made block anchoring reachable, which made two outcomes
/// genuinely different — a comment on a paragraph and one on the section —
/// while leaving them indistinguishable on screen. Now the header says what
/// a new annotation will attach to, the draft restates it at the point of
/// writing, and a listed annotation carries a badge for a resolvable block
/// anchor and a different one for an orphaned anchor. The excerpt is the same
/// projection the quote inserts, so the two cannot disagree about what a
/// block is.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const idRoot = 'd8300000-0000-4000-8000-000000000001';
const idText = 'd8300000-0000-4000-8000-000000000002';
const idOther = 'd8300000-0000-4000-8000-000000000003';
const locator = '/docs/handbook.webwork.kdbx';

final class _MemoryStore extends WebworkAnnotationStoreBase {
  _MemoryStore(this.scope);

  @override
  final WebworkAnnotationScope scope;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}

Map<String, Object?> _block(String id, String text, {String type = 'paragraph'}) => {
  'id': id,
  'type': type,
  'data': {
    if (type == 'heading') 'level': 1,
    'delta': [
      if (text.isNotEmpty) {'insert': text},
    ],
  },
};

WebworkDocument _doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: idText)),
        WebworkChild(ref: WebworkRef(sectionId: idOther)),
      ],
    ),
    WebworkSection(
      id: idText,
      headline: 'Chapter 1',
      type: WebworkSectionType.text,
      content: {
        'blocks': [
          _block('blk-a', 'The first paragraph of the chapter'),
          _block('blk-b', 'A second one'),
          _block('blk-empty', '', type: 'heading'),
        ],
      },
    ),
    WebworkSection(
      id: idOther,
      headline: 'Chapter 2',
      type: WebworkSectionType.text,
      content: {
        'blocks': [_block('blk-z', 'Elsewhere')],
      },
    ),
  ]);
  return d;
}

({WebworkAppState app, _MemoryStore store}) _harness() {
  final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    annotations: WebworkAnnotationController(
      settings: WebworkCollaborationSettings(),
      createStore: (scope, backend, form) => WebworkAnnotationStoreResult(store),
    ),
  );
  app.annotationEditors.todoBuilder = (context, data) =>
      Text(data.todo.title, key: Key('todo-row-${data.todo.id}'));
  app.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: _doc()),
  );
  return (app: app, store: store);
}

Future<void> _open(WidgetTester tester, WebworkAppState app) async {
  await tester.pumpWidget(
    MaterialApp(
      home: WebworkAppScope(
        state: app,
        child: Scaffold(
          body: SafeArea(
            child: SizedBox(
              width: 360,
              child: WebworkSectionAnnotationPanel(
                documentLocator: locator,
                sectionId: idText,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void _select(WebworkAppState app, String sectionId, String blockId) =>
    app.setBlockSelection(
      WebworkBlockSelection(
        documentLocator: locator,
        sectionId: sectionId,
        blockId: blockId,
      ),
    );

String _text(WidgetTester tester, Key key) =>
    tester.widget<Text>(find.byKey(key)).data!;

const header = Key('webwork-annotation-anchor');
const draftAnchor = Key('webwork-comment-draft-anchor');

WebworkComment _comment(String id, String body, {String? blockId, String? replyTo}) =>
    WebworkComment(
      id: id,
      created: DateTime.utc(2026, 1, 1),
      author: 'alexis',
      body: body,
      blockId: blockId,
      replyTo: replyTo,
    );

Future<void> _startComment(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('webwork-annotation-add-comment')));
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester, String body) async {
  await tester.enterText(find.byKey(const Key('webwork-comment-draft')), body);
  await tester.tap(find.byKey(const Key('webwork-comment-submit')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('D83-01: with nothing selected the header and the draft say '
      'the section [0930]', (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    await _open(tester, h.app);
    expect(_text(tester, header), 'Anchors on the section');
    await _startComment(tester);
    expect(_text(tester, draftAnchor), 'Anchors on the section');
    await _save(tester, 'on the section');
    expect(h.store.annotationsFor(idText).comments.single.blockId, isNull);
  });

  testWidgets('D83-02: a selected block is named by the text the quote would '
      'insert [0930]', (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    _select(h.app, idText, 'blk-a');
    await _open(tester, h.app);
    expect(_text(tester, header), 'Anchors on “The first paragraph of the chapter”');
    await _startComment(tester);
    expect(_text(tester, draftAnchor), 'Anchors on “The first paragraph of the chapter”');
    // The quote inserts exactly what the sentence named.
    await tester.tap(find.byKey(const Key('webwork-annotation-quote')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byKey(const Key('webwork-comment-draft')))
          .controller!
          .text,
      startsWith('> The first paragraph of the chapter'),
    );
    await _save(tester, 'on a block');
    expect(h.store.annotationsFor(idText).comments.single.blockId, 'blk-a');
  });

  testWidgets('D83-03: a selection in another section reads as the section '
      '[0930]', (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    _select(h.app, idOther, 'blk-z');
    await _open(tester, h.app);
    expect(_text(tester, header), 'Anchors on the section');
  });

  testWidgets('D83-04: a block the section holds but that has no text is '
      'said to be one [0930]', (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    _select(h.app, idText, 'blk-empty');
    await _open(tester, h.app);
    expect(_text(tester, header), 'Anchors on a block with no text');
    await _startComment(tester);
    await _save(tester, 'on an empty heading');
    expect(h.store.annotationsFor(idText).comments.single.blockId, 'blk-empty');
  });

  testWidgets('D83-05: the list tells a block anchor, a section anchor and '
      'an orphaned anchor apart [0930]', (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    await h.store.addComment(idText, _comment('c-block', 'on a', blockId: 'blk-a'));
    await h.store.addComment(idText, _comment('c-section', 'on the section'));
    await h.store.addComment(idText, _comment('c-gone', 'on nothing', blockId: 'blk-gone'));
    await _open(tester, h.app);

    expect(find.byKey(const Key('webwork-anchor-block-c-block')), findsOneWidget);
    expect(find.byKey(const Key('webwork-anchor-orphaned-c-block')), findsNothing);
    expect(
      tester.widget<Tooltip>(find.byKey(const Key('webwork-anchor-block-c-block'))).message,
      'Anchored on “The first paragraph of the chapter”',
    );

    expect(find.byKey(const Key('webwork-anchor-block-c-section')), findsNothing);
    expect(find.byKey(const Key('webwork-anchor-orphaned-c-section')), findsNothing);

    expect(find.byKey(const Key('webwork-anchor-orphaned-c-gone')), findsOneWidget);
    expect(find.byKey(const Key('webwork-anchor-block-c-gone')), findsNothing);
    // Degraded in presentation only: still listed, still stored.
    expect(find.text('on nothing'), findsOneWidget);
    expect(h.store.annotationsFor(idText).comments.length, 3);
  });

  testWidgets('D83-06: an anchored todo carries the same two badges [0930]', (
    tester,
  ) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    WebworkAnnotatedTodo todo(String id, String? blockId) => WebworkAnnotatedTodo(
      todo: TomTodo(id: id, title: 'task $id'),
      envelope: WebworkAnnotationEnvelope(
        created: DateTime.utc(2026, 1, 1),
        author: 'alexis',
        blockId: blockId,
      ),
    );
    await h.store.addTodo(idText, todo('t-block', 'blk-b'));
    await h.store.addTodo(idText, todo('t-gone', 'blk-gone'));
    await h.store.addTodo(idText, todo('t-section', null));
    await _open(tester, h.app);
    expect(find.byKey(const Key('webwork-anchor-block-t-block')), findsOneWidget);
    expect(find.byKey(const Key('webwork-anchor-orphaned-t-gone')), findsOneWidget);
    expect(find.byKey(const Key('webwork-anchor-block-t-section')), findsNothing);
    expect(find.byKey(const Key('webwork-anchor-orphaned-t-section')), findsNothing);
  });

  testWidgets('D83-07: a reply inherits the thread\'s anchor, not the '
      'selection [0930]', (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    await h.store.addComment(idText, _comment('c-root', 'on a', blockId: 'blk-a'));
    // A different block is selected while the reply is typed.
    _select(h.app, idText, 'blk-b');
    await _open(tester, h.app);
    await tester.tap(find.byKey(const Key('webwork-comment-reply-to-c-root')));
    await tester.pumpAndSettle();
    expect(_text(tester, draftAnchor), 'Anchors on “The first paragraph of the chapter”');
    await _save(tester, 'answered');
    final reply = h.store
        .annotationsFor(idText)
        .comments
        .singleWhere((c) => c.replyTo == 'c-root');
    expect(reply.blockId, 'blk-a');
  });
}
