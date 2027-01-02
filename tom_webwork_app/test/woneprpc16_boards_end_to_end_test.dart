/// woneprpc16 — the D8 §7 board, reached the way a user reaches it.
///
/// Every link in this chain is tested somewhere already, and the chain is not:
/// `woneprpc9` drives the Boards panel in `tom_webwork_ui`, where no content
/// view is registered, so selecting a board opens a pane that renders a
/// fallback; `woneprpc8` drives a real condition drop against a board widget
/// hosted directly, with an undo stack the test built itself. Neither can see
/// the two joins between them — that the content-view registry hands the board
/// the document the panel selected from, and that the group the board opens on
/// that document is the one the **shell's** per-document `WebworkUndoStack` is
/// recording.
///
/// This file is the only place those joins are checked, and it has to live in a
/// composition root: `tom_webwork_ui` may not name `tom_webwork_todos` (S26),
/// so the package that owns the shell cannot host a test that needs the real
/// board.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_todo_model/tom_todo_model.dart';
import 'package:tom_board/tom_board.dart';

const _locatorA = '/docs/sprint.webwork.kdbx';
const _locatorB = '/docs/ops.webwork.kdbx';

const _idRootA = '00000000-0000-4000-8000-0000000000a1';
const _idTodosA = '00000000-0000-4000-8000-0000000000a2';
const _idBoardA = '00000000-0000-4000-8000-0000000000a3';
const _idRootB = '00000000-0000-4000-8000-0000000000b1';
const _idBoardB = '00000000-0000-4000-8000-0000000000b2';

const _todoCodec = WebworkTodoCodec();
const _boardCodec = WebworkBoardCodec();

/// Document A: a todo section and a board over it.
///
/// The board carries a **manual** column pinning the item the test drags, so
/// the drop writes two bodies — the item's section and the board's — which is
/// what makes "one undo entry" a claim worth checking rather than a tautology.
WebworkDocument _documentA() => WebworkDocument.of(
  rootId: _idRootA,
  sections: [
    WebworkSection(
      id: _idRootA,
      headline: 'Sprint',
      type: WebworkBodyKind.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: _idTodosA)),
        WebworkChild(ref: WebworkRef(sectionId: _idBoardA)),
      ],
    ),
    WebworkSection(
      id: _idTodosA,
      headline: 'Sprint items',
      type: WebworkBodyKind.list,
      children: webworkInlineItems([
        {'id': 'i1', 'title': 'Write the spec', 'status': 'not-started'},
        {'id': 'i2', 'title': 'Ship it', 'status': 'not-started'},
        {'id': 'i3', 'title': 'Celebrate', 'status': 'completed'},
      ]),
    ),
    WebworkSection(
      id: _idBoardA,
      headline: 'Sprint board',
      type: WebworkBodyKind.kanban,
      content: const {
        'columns': [
          {
            'name': 'Open',
            'match': {'status': 'not-started'},
          },
          {
            'name': 'Done',
            'match': {'status': 'completed'},
          },
          {
            'name': 'Focus',
            'manual': true,
            'order': ['#i1'],
          },
        ],
      },
    ),
  ],
);

/// Document B: a second board, so the panel's cross-document listing is
/// exercised in the real composition root and not only in the shell package.
WebworkDocument _documentB() => WebworkDocument.of(
  rootId: _idRootB,
  sections: [
    WebworkSection(
      id: _idRootB,
      headline: 'Runbook',
      type: WebworkBodyKind.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: _idBoardB))],
    ),
    WebworkSection(
      id: _idBoardB,
      headline: 'Ops board',
      type: WebworkBodyKind.kanban,
    ),
  ],
);

final class _MemoryStore extends TomAnnotationStoreBase {
  _MemoryStore(this.scope);

  @override
  final TomAnnotationScope scope;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}

WebworkAppState _buildState({bool annotations = false}) {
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
    annotations: !annotations
        ? null
        : TomAnnotationController(
            scopeFor: webworkAnnotationScopeFor,
            settings: TomCollaborationSettings(),
            identity: const TomIdentity(
              displayName: 'Alexis K',
              authorId: 'alexis',
            ),
            createStore: (scope, backend, form) =>
                TomAnnotationStoreResult(_MemoryStore(scope)),
          ),
  );
  registerWebworkContentViews(app);
  return app;
}

Widget _host(WebworkAppState state) => MaterialApp(
  home: WebworkAppScope(
    state: state,
    child: const Scaffold(body: SafeArea(child: WebworkShell())),
  ),
);

/// Opens both documents and reveals the Boards area.
Future<WebworkAppState> _openWorkspace(
  WidgetTester tester, {
  bool annotations = false,
}) async {
  // Wide and tall enough that the board's columns and the panel list are all
  // mounted: a `findsNothing` inside a scrolling surface is only evidence when
  // something else in it is found (woneprpd17).
  tester.view.physicalSize = const Size(1600, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final app = _buildState(annotations: annotations);
  addTearDown(app.dispose);
  await tester.pumpWidget(_host(app));
  app.workspace.openDocument(
    WebworkOpenDocument(locator: _locatorA, document: _documentA()),
  );
  app.workspace.openDocument(
    WebworkOpenDocument(locator: _locatorB, document: _documentB()),
  );
  await tester.pumpAndSettle();
  // D4 §2.1: the Boards area lists every board of the open documents.
  app.areaLayout.selectArea(WebworkSectionAreaIds.boards);
  await tester.pumpAndSettle();
  return app;
}

/// The Boards area's rows of the two boards.
final _rowA = WebworkSectionListPanel.sectionKey(
  WebworkSectionAreaIds.boards,
  const WebworkSectionRef(_locatorA, _idBoardA),
);
final _rowB = WebworkSectionListPanel.sectionKey(
  WebworkSectionAreaIds.boards,
  const WebworkSectionRef(_locatorB, _idBoardB),
);

/// [text] inside the board pane.
///
/// Scoped, because the Boards **panel** on the left lists the same todos the
/// board's cards carry — that is what the D8 §9 area is for — so a bare
/// `find.text` matches the panel row as well as the card and the drag would
/// start from whichever the tree happened to order first.
Finder _inBoard(String text) => find.descendant(
  of: find.byType(WebworkBoardView),
  matching: find.text(text),
);

Future<void> _dragTo(
  WidgetTester tester,
  Finder card,
  Offset destination,
) async {
  final gesture = await tester.startGesture(tester.getCenter(card));
  await tester.pump(const Duration(milliseconds: 100));
  await gesture.moveTo(destination);
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

/// Drops [card] onto [target], which must be a widget inside the destination
/// column's **body**.
///
/// A column's `DragTarget` wraps the `Expanded` below its header, so dropping
/// on the header name hits nothing — the first version of these tests did
/// exactly that and reported a drop that had not happened.
Future<void> _dragOnto(WidgetTester tester, Finder card, Finder target) =>
    _dragTo(tester, card, tester.getCenter(target));

/// Drops [card] into the body of the column whose header is [header].
///
/// For a column with no card to aim at. The offset is well inside the body on
/// the surface these tests set, and the alternative — a per-column key added to
/// the widget for the benefit of a test — would be production API paying for
/// test ergonomics.
Future<void> _dragIntoColumn(WidgetTester tester, Finder card, Finder header) =>
    _dragTo(tester, card, tester.getCenter(header) + const Offset(0, 160));

List<TomItem> _itemsOf(WebworkAppState app) => _todoCodec
    .listFromSection(app.workspace.documents[_locatorA]!.sections[_idTodosA]!)
    .items;

Board _boardOf(WebworkAppState app) => _boardCodec.boardFromSection(
  app.workspace.documents[_locatorA]!.sections[_idBoardA]!,
);

/// The manual column's pins, as the references a board body stores.
List<String> _pins(WebworkAppState app) => [
  for (final anchor in _boardOf(app).columns.last.order) anchor.encode(),
];

void main() {
  testWidgets('WONEPRPC16-1: the panel lists boards from every open document, '
      'and selecting one opens the REAL board', (tester) async {
    await _openWorkspace(tester);

    expect(
      find.byKey(_rowA),
      findsOneWidget,
    );
    expect(
      find.byKey(_rowB),
      findsOneWidget,
      reason:
          'a board in a document that is open but not active is the '
          'whole reason the panel exists',
    );

    await tester.tap(find.byKey(_rowA));
    await tester.pumpAndSettle();

    // The join `woneprpc9` could not see: the panel selected a section in a
    // document that was not the active tab, and the content-view registry has
    // to render the board over *that* document.
    final hosted = tester.widget<WebworkHostedSection>(
      find.byType(WebworkHostedSection),
    );
    expect(hosted.locator, _locatorA);
    expect(hosted.sectionId, _idBoardA);
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
    expect(_inBoard('Focus'), findsOneWidget);
  });

  testWidgets('WONEPRPC16-2: a condition-directed drop persists through the '
      'shell', (tester) async {
    final app = await _openWorkspace(tester);
    await tester.tap(find.byKey(_rowA));
    await tester.pumpAndSettle();

    expect(
      _itemsOf(app).firstWhere((t) => t.id == 'i1').status,
      TomTodoStatus.notStarted,
    );
    expect(_pins(app), ['#i1']);

    await _dragOnto(
      tester,
      _inBoard('Write the spec').first,
      _inBoard('Celebrate').first,
    );

    // D8 §7.1: the column's single-valued facet becomes an edit on the item,
    // applied through the D8 §3.3 write-through, and the card is un-pinned from
    // every manual column.
    expect(
      _itemsOf(app).firstWhere((t) => t.id == 'i1').status,
      TomTodoStatus.completed,
    );
    expect(_pins(app), isEmpty);

    // "Persists" in the shell's sense: the document the panel selected is the
    // one marked dirty, so the next save writes these two bodies. A drop that
    // mutated a model nothing had marked would be lost on close with no
    // warning, because the close prompt reads exactly this flag.
    expect(app.workspace.isDirty(_locatorA), isTrue);
    expect(
      app.workspace.isDirty(_locatorB),
      isFalse,
      reason: 'the other open document was not touched',
    );
  });

  testWidgets('WONEPRPC16-3: and the shell undo reverses it as ONE step', (
    tester,
  ) async {
    final app = await _openWorkspace(tester);
    await tester.tap(find.byKey(_rowA));
    await tester.pumpAndSettle();
    await _dragOnto(
      tester,
      _inBoard('Write the spec').first,
      _inBoard('Celebrate').first,
    );

    final undo = app.undoFor(_locatorA)!;
    expect(
      undo.undoCount,
      1,
      reason:
          "the board's group has to have reached the shell's stack as "
          'ONE entry — not two, and not a recorder the widget kept to '
          'itself',
    );

    // Pressed, not called: the claim is that a user can get to it.
    await tester.tap(find.byKey(const Key('forge.actionBar.forge.edit.undo')));
    await tester.pumpAndSettle();

    // Both bodies, together. Undoing once must not leave the card un-pinned
    // with its status restored — a state the gesture never produced.
    expect(
      _itemsOf(app).firstWhere((t) => t.id == 'i1').status,
      TomTodoStatus.notStarted,
    );
    expect(_pins(app), ['#i1']);
    expect(undo.undoCount, 0, reason: 'one gesture, one entry, one keypress');
  });

  testWidgets('WONEPRPC16-4: a drop the condition cannot satisfy is refused '
      'before anything is written', (tester) async {
    final app = await _openWorkspace(tester);
    await tester.tap(find.byKey(_rowA));
    await tester.pumpAndSettle();

    // A manual column derives no edit, so dragging onto it *pins* rather than
    // mutating — and the item's own body must be untouched.
    await _dragIntoColumn(tester, _inBoard('Ship it').first, _inBoard('Focus'));

    expect(
      _itemsOf(app).firstWhere((t) => t.id == 'i2').status,
      TomTodoStatus.notStarted,
      reason: 'a pin is not a content mutation (D8 §7.1)',
    );
    expect(_pins(app), contains('#i2'));
  });

  testWidgets('WONEPRPC16-5: the same gesture reaches an ANCHORED todo, and '
      'the write lands in the store', (tester) async {
    final app = await _openWorkspace(tester, annotations: true);
    final store = app.annotations!.storeFor(_locatorA)!;

    // Anchored on the todo section, not on the board: a board's scope is every
    // section of its document **except itself** (D8 §6.1), so a card anchored
    // on the board would be invisible to its own columns.
    await store.addTodo(
      _idTodosA,
      TomAnnotatedTodo(
        item: TomItem(
          id: 'a1',
          headline: 'Chase the vendor',
          created: DateTime.utc(2026, 9, 18),
          author: 'tester',
        ),
      ),
    );
    await tester.tap(find.byKey(_rowA));
    await tester.pumpAndSettle();

    // It projects as a card like any other candidate (D8 §5.2 item facets).
    expect(_inBoard('Chase the vendor'), findsOneWidget);

    await _dragOnto(
      tester,
      _inBoard('Chase the vendor').first,
      _inBoard('Celebrate').first,
    );

    // The D8 §3.3 write-through routed the edit to the store the todo came
    // from, not to a section body — which is the whole reason the board asks
    // the index to change a todo by id instead of editing what it is rendering.
    expect(
      store.annotationsFor(_idTodosA).todos.single.item.status,
      TomTodoStatus.completed,
    );
    expect(
      _itemsOf(app).map((t) => t.id),
      ['i1', 'i2', 'i3'],
      reason: 'an anchored todo is not in any body, so none may have grown one',
    );
    // One history entry, on the document whose board made the gesture. The
    // write is not a document mutation, so it is recorded as an annotation
    // edit on the same stack — and the shell's own Undo reverses it.
    expect(app.undoFor(_locatorA)!.undoCount, 1);
    await tester.runAsync(app.undoFor(_locatorA)!.undo);
    await tester.pumpAndSettle();
    expect(
      store.annotationsFor(_idTodosA).todos.single.item.status,
      TomTodoStatus.notStarted,
    );
    await tester.runAsync(app.undoFor(_locatorA)!.redo);
    await tester.pumpAndSettle();
    expect(
      store.annotationsFor(_idTodosA).todos.single.item.status,
      TomTodoStatus.completed,
    );

    // The document is NOT dirty, and this is the half of that pair that is
    // settled. The write went to the annotation store; nothing in the document
    // changed, so nothing about it is unsaved — and the shell reads the
    // document's own flag rather than being told by the surface that made the
    // write, so there is no longer anywhere for a store edit to claim
    // otherwise. The store's own `flush` is what persists it, and D11 §7.3
    // reports an undelivered one through its own indicator.
    expect(
      app.workspace.isDirty(_locatorA),
      isFalse,
      reason:
          'an annotation write must not present as unsaved document '
          'work — it would warn at close about a document with nothing to '
          'save',
    );
  });

  testWidgets(
    'WONEPRPC18-16: the identity reaches the annotation author through the '
    'shell, not just through the board',
    (tester) async {
      final app = await _openWorkspace(tester, annotations: true);
      final store = app.annotations!.storeFor(_locatorA)!;
      await store.addTodo(
        _idTodosA,
        TomAnnotatedTodo(
          item: TomItem(
            id: 'a1',
            headline: 'Chase the vendor',
            created: DateTime.utc(2026, 9, 1),
            author: 'someone-else',
          ),
        ),
      );
      await tester.tap(
        find.byKey(_rowA),
      );
      await tester.pumpAndSettle();

      await _dragOnto(
        tester,
        _inBoard('Chase the vendor').first,
        _inBoard('Celebrate').first,
      );

      // The chain this asserts is the one no package below can see: the
      // controller holds the D3 §1.2 identity, the section editor puts it on the
      // content-view context, the composition root's registration hands it to
      // the board, and the board gives it to the write-through. Every link is
      // one line, and dropping any of them records the edit with no editor.
      // The identity lands in `editedBy`; the todo keeps the author who raised
      // it (D11 §8.1 rule 7).
      final stored = store.annotationsFor(_idTodosA).todos.single;
      expect(stored.item.editedBy, 'alexis');
      expect(stored.item.author, 'someone-else');
    },
  );
}
