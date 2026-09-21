/// woneprpc68 — a panel mutation is **redoable**, not merely undoable.
///
/// woneprpc61 gave every annotation write an inverse and put it on the one
/// history. What it did not assert is the other direction. That matters here
/// more than it does for a document edit, because the two are built
/// differently: a document redo is derived by re-applying the inverse of the
/// inverse, while an annotation reversal is a value that has to hand back the
/// way forward when it is applied. A reversal that restored and returned
/// nothing would pass every undo case woneprpc61 wrote and leave redo dead —
/// which is exactly what `WebworkTodoIndex`'s hand-rolled reversal did until
/// this item replaced it.
///
/// The cases below drive the real panel, because the property is not "the edit
/// type can flip" (that is core's) but "a user who undoes and then redoes gets
/// their act back, from the surface they performed it on".
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = 'c6800000-0000-4000-8000-000000000001';
const idText = 'c6800000-0000-4000-8000-000000000002';
const locator = '/docs/handbook.webwork';

final identity = WebworkIdentity(
  authorId: 'gh-login-alexis',
  displayName: 'Alexis K',
);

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

WebworkDocument _doc() {
  final d = WebworkDocument(rootId: idRoot);
  d.adoptSection(
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [const WebworkChild(ref: WebworkRef(sectionId: idText))],
    ),
  );
  d.adoptSection(
    WebworkSection(
      id: idText,
      headline: 'Chapter 1',
      type: WebworkSectionType.text,
      content: {'text': 'body'},
    ),
  );
  return d;
}

Widget _stubTodoRow(BuildContext context, WebworkAnnotationTodoContext data) =>
    TextFormField(
      key: Key('webwork-annotated-todo-title-${data.todo.id}'),
      initialValue: data.todo.title,
      onFieldSubmitted: (text) =>
          data.onChanged(data.todo.copy()..title = text),
    );

WebworkAppState _harness(WebworkAnnotationStore store) {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: InMemoryWebworkKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [LocalFileSystemStorage()],
    ),
    keys: keys,
    annotations: WebworkAnnotationController(
      settings: WebworkCollaborationSettings(),
      identity: identity,
      createStore: (scope, backend) => WebworkAnnotationStoreResult(store),
    ),
  );
  app.annotationEditors.todoBuilder = _stubTodoRow;
  // The appointment add is gated on a registered D9 editor — a composition-root
  // binding. Stubbed rather than skipped, because "all three kinds" is the
  // claim under test and an appointment reached only through the edit type
  // would not have exercised the panel's own path to it.
  app.annotationEditors.appointmentEditor = (context, initial) async =>
      initial.copy()..title = 'Review';
  app.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: _doc()),
  );
  return app;
}

Widget _host(WebworkAppState state) => MaterialApp(
  home: WebworkAppScope(
    state: state,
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
);

Future<void> _writeComment(WidgetTester tester, String body) async {
  await tester.tap(find.byKey(const Key('webwork-annotation-add-comment')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('webwork-comment-draft')), body);
  await tester.tap(find.byKey(const Key('webwork-comment-submit')));
  await tester.pumpAndSettle();
}

WebworkUndoStack _undo(WebworkAppState app) => app.undoFor(locator)!;

List<WebworkComment> _comments(WebworkAnnotationStore store) =>
    store.annotationsFor(idText).comments.toList();

void main() {
  group('woneprpc68 a panel write is redoable', () {
    testWidgets('C68-08: an authored comment comes back on redo [0921]', (
      tester,
    ) async {
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
      final app = _harness(store);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();

      await _writeComment(tester, 'needs a citation');
      expect(_comments(store), hasLength(1));

      await _undo(app).undo();
      await tester.pumpAndSettle();
      expect(_comments(store), isEmpty);
      expect(
        _undo(app).canRedo,
        isTrue,
        reason:
            'an undone annotation write is on the redo side of the same '
            'history a document edit uses',
      );

      await _undo(app).redo();
      await tester.pumpAndSettle();
      expect(_comments(store).single.body, 'needs a citation');
    });

    testWidgets('C68-09: a redone delete removes it again, whole [0921]', (
      tester,
    ) async {
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
      final app = _harness(store);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();
      await _writeComment(tester, 'needs a citation');
      final id = _comments(store).single.id;

      await tester.tap(find.byKey(Key('webwork-comment-delete-$id')));
      await tester.pumpAndSettle();
      expect(_comments(store), isEmpty);

      await _undo(app).undo();
      await tester.pumpAndSettle();
      final restored = _comments(store).single;
      expect(restored.body, 'needs a citation');
      expect(
        restored.author,
        identity.authorId,
        reason:
            'restored whole — payload and stamps together, which is what '
            'keeps an undone delete from losing a later §7.2 comparison',
      );

      await _undo(app).redo();
      await tester.pumpAndSettle();
      expect(_comments(store), isEmpty);
    });

    testWidgets('C68-10: resolving is redoable, and undo/redo do not drift '
        '[0921]', (tester) async {
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
      final app = _harness(store);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();
      await _writeComment(tester, 'needs a citation');
      final id = _comments(store).single.id;

      await tester.tap(find.byKey(Key('webwork-comment-resolve-$id')));
      await tester.pumpAndSettle();
      expect(_comments(store).single.resolved, isTrue);

      // Three round trips. A reversal that kept a direction *flag* rather than
      // the value to apply next drifts on the second lap and stops moving;
      // one that recomputes from the current state cannot tell an undo from a
      // redo at all. Doing it repeatedly is what separates those from a real
      // one.
      for (var lap = 0; lap < 3; lap++) {
        await _undo(app).undo();
        await tester.pumpAndSettle();
        expect(
          _comments(store).single.resolved,
          isFalse,
          reason: 'lap $lap: undo must still undo',
        );
        await _undo(app).redo();
        await tester.pumpAndSettle();
        expect(
          _comments(store).single.resolved,
          isTrue,
          reason: 'lap $lap: and redo must still redo',
        );
      }
    });

    testWidgets('C68-11: all three kinds are redoable, not only comments '
        '[0921]', (tester) async {
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
      final app = _harness(store);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('webwork-annotation-add-todo')));
      await tester.pumpAndSettle();
      expect(store.annotationsFor(idText).todos, hasLength(1));

      await _undo(app).undo();
      await tester.pumpAndSettle();
      expect(store.annotationsFor(idText).todos, isEmpty);

      await _undo(app).redo();
      await tester.pumpAndSettle();
      final todo = store.annotationsFor(idText).todos.single;
      expect(
        todo.envelope.author,
        identity.authorId,
        reason: 'a redone todo carries its envelope, not a fresh one',
      );

      await tester.tap(
        find.byKey(const Key('webwork-annotation-add-appointment')),
      );
      await tester.pumpAndSettle();
      expect(store.annotationsFor(idText).appointments, hasLength(1));

      await _undo(app).undo();
      await tester.pumpAndSettle();
      expect(store.annotationsFor(idText).appointments, isEmpty);

      await _undo(app).redo();
      await tester.pumpAndSettle();
      expect(store.annotationsFor(idText).appointments.single.title, 'Review');
    });

    testWidgets('C68-12: an annotation redo and a document redo interleave in '
        'one order [0921]', (tester) async {
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
      final app = _harness(store);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();

      final document = app.workspace.openDocuments[locator]!.document;
      document.updateHeadline(idText, 'Chapter One');
      await _writeComment(tester, 'needs a citation');

      // Undo both, newest first.
      await _undo(app).undo();
      await tester.pumpAndSettle();
      await _undo(app).undo();
      await tester.pumpAndSettle();
      expect(_comments(store), isEmpty);
      expect(document.sections[idText]!.headline, 'Chapter 1');

      // Redo both, oldest first — the mirror image. Two histories would have
      // no way to know which of these came first; one manager has the order
      // already.
      await _undo(app).redo();
      await tester.pumpAndSettle();
      expect(
        document.sections[idText]!.headline,
        'Chapter One',
        reason: 'the document edit was the older of the two',
      );
      expect(
        _comments(store),
        isEmpty,
        reason: 'and the comment is still on the redo side',
      );

      await _undo(app).redo();
      await tester.pumpAndSettle();
      expect(_comments(store), hasLength(1));
    });
  });
}
