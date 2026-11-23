/// woneprpc61 — an annotation written from the §8.1 panel is undoable,
/// attributed to the configured identity, and durable.
///
/// woneprpb19 made the panel write. What it did not do — and could not, because
/// the question was open — is give a written annotation a way back. A comment is
/// not in the document, so `WebworkMutation` cannot describe one and the
/// document's recorder never sees it; that left annotation authoring as the one
/// editing surface in the product with no undo, and left the D8 §7.2 board drop
/// on a *pinned* card reversing only the half the document owned, which looks
/// like the undo worked.
///
/// The answer here is the narrower of the two D11 offered (woneprpd21): not a
/// new `WebworkMutation` kind naming a store — a D2 §2.3 spec change — and not
/// a second history the shell drains in some order, but a **second producer
/// into the one manager the document's stack already owns**. Group A is what
/// that buys: one history, in gesture order, across both kinds of write.
///
/// Group B is the identity. Group C is the part a fake store cannot answer —
/// that the write reaches a real container and is still there when a fresh
/// store opens it. Group D is the status line's other half: §7.3 journals an
/// undelivered write and the indicator's tooltip promised a delivery nothing
/// performed.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const idRoot = 'c6100000-0000-4000-8000-000000000001';
const idText = 'c6100000-0000-4000-8000-000000000002';
const locator = '/docs/handbook.webwork';

final identity = TomIdentity(
  authorId: 'gh-login-alexis',
  displayName: 'Alexis K',
);

/// The real [WebworkAnnotationStoreBase] over memory — the same nine mutators,
/// the same gates. Group C swaps it for a container-backed one.
final class _MemoryStore extends WebworkAnnotationStoreBase {
  _MemoryStore(this.scope);

  @override
  final WebworkAnnotationScope scope;

  int persists = 0;
  Object? failNextPersist;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {
    persists++;
    final failure = failNextPersist;
    if (failure != null) {
      failNextPersist = null;
      // §7.3's shape: the write is durable somewhere else, so the flush
      // succeeds and the failure is *reported* rather than raised.
      for (final section in sections) {
        offlineFailures[section] = failure;
      }
    }
  }

  @override
  Future<void> retryUndelivered() async {
    retries++;
    offlineFailures.clear();
  }

  int retries = 0;

  @override
  Future<void> retireSource() async {}
}

WebworkDocument _doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [const WebworkChild(ref: WebworkRef(sectionId: idText))],
    ),
    WebworkSection(
      id: idText,
      headline: 'Chapter 1',
      type: WebworkSectionType.text,
      content: {'text': 'body'},
    ),
  ]);
  return d;
}

Widget _stubTodoRow(BuildContext context, WebworkAnnotationTodoContext data) =>
    TextFormField(
      key: Key('webwork-annotated-todo-title-${data.todo.id}'),
      initialValue: data.todo.headline,
      onFieldSubmitted: (text) => data.onChanged(data.todo.copy()..headline = text),
    );

({WebworkAppState app, WebworkAnnotationController controller})
    _harness(WebworkAnnotationStore store) {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final controller = WebworkAnnotationController(
    settings: WebworkCollaborationSettings(),
    identity: identity,
    createStore: (scope, backend, form) => WebworkAnnotationStoreResult(store),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    annotations: controller,
  );
  app.annotationEditors.todoBuilder = _stubTodoRow;
  app.workspace
      .openDocument(WebworkOpenDocument(locator: locator, document: _doc()));
  return (app: app, controller: controller);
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

void main() {
  group('A — one history, both kinds of write', () {
    testWidgets(
        'WONEPRPC61-01: a comment authored in the panel is removed by undo, '
        'and redo puts it back [0921]', (tester) async {
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
      final h = _harness(store);
      await tester.pumpWidget(_host(h.app));
      await tester.pumpAndSettle();

      await _writeComment(tester, 'needs a citation');
      final written = store.annotationsFor(idText).comments.single;
      expect(_undo(h.app).undoCount, 1);

      await _undo(h.app).undo();
      expect(store.annotationsFor(idText).comments, isEmpty);

      await _undo(h.app).redo();
      final back = store.annotationsFor(idText).comments.single;
      expect(back.id, written.id, reason: 'the same comment, not a new one');
      expect(back.body, 'needs a citation');
      expect(back.author, identity.authorId);
    });

    testWidgets(
        'WONEPRPC61-03: deleting a comment is reversible — it comes back whole, '
        'not as a fresh one [0921]', (tester) async {
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
      final h = _harness(store);
      await tester.pumpWidget(_host(h.app));
      await tester.pumpAndSettle();
      await _writeComment(tester, 'delete me');
      final original = store.annotationsFor(idText).comments.single;

      await tester.tap(find.byKey(Key('webwork-comment-delete-${original.id}')));
      await tester.pumpAndSettle();
      expect(store.annotationsFor(idText).comments, isEmpty);

      await _undo(h.app).undo();
      final restored = store.annotationsFor(idText).comments.single;
      expect(restored.id, original.id);
      expect(restored.created, original.created);
      expect(restored.author, original.author);
      expect(restored.body, original.body);
    });

    testWidgets(
        'WONEPRPC61-04: all three annotation kinds are undoable, not only '
        'comments [0921]', (tester) async {
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
      final h = _harness(store);
      await tester.pumpWidget(_host(h.app));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('webwork-annotation-add-todo')));
      await tester.pumpAndSettle();
      expect(store.annotationsFor(idText).todos, hasLength(1));

      await _undo(h.app).undo();
      expect(store.annotationsFor(idText).todos, isEmpty);

      // The appointment half goes through the store directly: its add is
      // gated on a registered D9 editor, which is a composition-root binding
      // and not the property under test.
      final edit = await WebworkAppointmentAnnotationEdit.add(
        store,
        idText,
        CalendarAppointment(
          id: 'c6100000-0000-4000-8000-0000000000a1',
          title: 'Review',
          start: DateTime.utc(2026, 9, 21, 9),
          end: DateTime.utc(2026, 9, 21, 10),
        ),
      );
      expect(store.annotationsFor(idText).appointments, hasLength(1));
      await edit.undo();
      expect(store.annotationsFor(idText).appointments, isEmpty);
    });

    testWidgets(
        'WONEPRPC61-05: an annotation write and a document edit share one '
        'history, in the order they happened [0921]', (tester) async {
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
      final h = _harness(store);
      await tester.pumpWidget(_host(h.app));
      await tester.pumpAndSettle();

      final document = h.app.workspace.documents[locator]!;
      document.updateHeadline(idText, 'Chapter One');
      await _writeComment(tester, 'about the rename');

      expect(_undo(h.app).undoCount, 2);
      // Newest first: the comment goes, the rename stays.
      await _undo(h.app).undo();
      expect(store.annotationsFor(idText).comments, isEmpty);
      expect(document.sections[idText]!.headline, 'Chapter One');
      // Then the rename.
      await _undo(h.app).undo();
      expect(document.sections[idText]!.headline, 'Chapter 1');
    });

    testWidgets(
        'WONEPRPC61-06: an edit that changes nothing writes nothing and leaves '
        'the history alone [0921]', (tester) async {
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
      final h = _harness(store);
      await tester.pumpWidget(_host(h.app));
      await tester.pumpAndSettle();
      await _writeComment(tester, 'unchanged');
      final before = store.persists;
      final id = store.annotationsFor(idText).comments.single.id;

      // Re-submitting the same body. The §7.2 stamp is what a merge
      // reconciles on, so a rewrite that changes nothing would still move this
      // device ahead of a remote edit it never saw.
      await tester.tap(find.byKey(Key('webwork-comment-edit-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-comment-submit')));
      await tester.pumpAndSettle();

      expect(store.persists, before, reason: 'no write, so no flush');
      expect(_undo(h.app).undoCount, 1, reason: 'and no history entry');
    });

    testWidgets(
        'WONEPRPC61-30: the same guard holds for a todo, whose stamp lives on '
        'the envelope [0921]', (tester) async {
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
      final h = _harness(store);
      await store.addTodo(
        idText,
        WebworkAnnotatedTodo(
          todo: TomItem(
              id: 'c6100000-0000-4000-8000-0000000000c1', headline: 'as filed'),
          envelope: WebworkAnnotationEnvelope(
            created: DateTime.utc(2026, 1, 1),
            author: 'someone-else',
          ),
        ),
      );
      await tester.pumpWidget(_host(h.app));
      await tester.pumpAndSettle();
      final before = store.persists;

      // Submitting the row unchanged. The envelope stamp is what §7.2
      // reconciles on, so a write here would take this device past a remote
      // edit it never saw — and would re-attribute somebody else's todo to us
      // for having looked at it.
      await tester.enterText(
          find.byKey(const Key(
              'webwork-annotated-todo-title-c6100000-0000-4000-8000-0000000000c1')),
          'as filed');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(store.persists, before);
      expect(_undo(h.app).undoCount, 0);
      expect(store.annotationsFor(idText).todos.single.envelope.author,
          'someone-else');
    });
  });

  group('B — who the annotation is attributed to (D3 §1.2)', () {
    testWidgets(
        'WONEPRPC61-07: a new comment carries the identity id, never the '
        'display name [0921]', (tester) async {
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
      final h = _harness(store);
      await tester.pumpWidget(_host(h.app));
      await tester.pumpAndSettle();
      await _writeComment(tester, 'mine');

      final comment = store.annotationsFor(idText).comments.single;
      expect(comment.author, identity.authorId);
      expect(comment.author, isNot(identity.displayName),
          reason: 'a renameable label would make one person two authors '
              'depending on the folder\'s backend (D11 §1.2)');
    });

    testWidgets(
        'WONEPRPD22-3: the panel shows the id on the user\'s own comment, '
        'and the display name nowhere', (tester) async {
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
      final h = _harness(store);
      await tester.pumpWidget(_host(h.app));
      await tester.pumpAndSettle();
      await _writeComment(tester, 'mine');

      // The comment is on stage, so what is not found beside it is not there.
      expect(find.textContaining('mine'), findsWidgets);
      expect(find.textContaining(identity.authorId), findsWidgets);
      expect(find.textContaining(identity.displayName), findsNothing,
          reason: 'D3 §1.2: ids for every author, the user\'s own included');
    });

    testWidgets(
        'WONEPRPC61-08: an anchored todo is attributed the same way, and an '
        'edit records the editor and keeps the author [0921]', (tester) async {
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
      final h = _harness(store);
      // Authored by somebody else, which is the only fixture in which
      // "the envelope carries the editor" can fail: an envelope edited with no
      // author keeps whoever touched it last, a wrong name rather than a
      // missing one.
      await store.addTodo(
        idText,
        WebworkAnnotatedTodo(
          todo: TomItem(
              id: 'c6100000-0000-4000-8000-0000000000b1', headline: 'theirs'),
          envelope: WebworkAnnotationEnvelope(
            created: DateTime.utc(2026, 1, 1),
            author: 'someone-else',
          ),
        ),
      );
      await tester.pumpWidget(_host(h.app));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('webwork-annotation-add-todo')));
      await tester.pumpAndSettle();
      final mine = store
          .annotationsFor(idText)
          .todos
          .firstWhere((t) => t.todo.headline.isEmpty);
      expect(mine.envelope.author, identity.authorId);
      // The todo itself records who wrote it and when (D8 §2.1), as the
      // envelope does.
      // The UTC date the code stamps, so the test holds between midnight and
      // the UTC day boundary too.
      final now = DateTime.now().toUtc();
      expect(mine.todo.author, identity.authorId);
      expect(mine.todo.created, DateTime.utc(now.year, now.month, now.day));

      await tester.enterText(
          find.byKey(const Key(
              'webwork-annotated-todo-title-c6100000-0000-4000-8000-0000000000b1')),
          'ours now');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      final edited = store
          .annotationsFor(idText)
          .todos
          .firstWhere((t) => t.id == 'c6100000-0000-4000-8000-0000000000b1');
      expect(edited.todo.headline, 'ours now');
      // D11 §8.1 rule 7: the edit names its editor and keeps who wrote it.
      expect(edited.envelope.editedBy, identity.authorId);
      expect(edited.envelope.author, 'someone-else');
      expect(edited.envelope.updated, isNotNull);
    });
  });

  group('C — the write reaches a real container', () {
    /// The panel, driven over [store], writing one comment; returns its id.
    Future<String> authorOver(
        WidgetTester tester, WebworkAnnotationStore store) async {
      final h = _harness(store);
      await tester.pumpWidget(_host(h.app));
      await tester.pumpAndSettle();
      await _writeComment(tester, 'survives a reopen');
      return store.annotationsFor(idText).comments.single.id;
    }

    testWidgets(
        'WONEPRPC61-09: a comment authored in the panel is in the plaintext '
        'sidecar a fresh store opens [0921]', (tester) async {
      final medium = TomMemoryBundleMedium();
      final scope = WebworkAnnotationScope.forDocument(locator);
      final id = await authorOver(
          tester, WebworkSidecarAnnotationStore(scope: scope, medium: medium));

      final reopened =
          WebworkSidecarAnnotationStore(scope: scope, medium: medium);
      await reopened.load();
      final comment = reopened.annotationsFor(idText).comments.single;
      expect(comment.id, id);
      expect(comment.body, 'survives a reopen');
      expect(comment.author, identity.authorId);
    });

  });

  group('D — the undelivered-writes indicator (§7.3)', () {
    Widget indicatorHost(WebworkAnnotationController controller) => MaterialApp(
          home: Scaffold(
            body: WebworkAnnotationIndicator(controller: controller),
          ),
        );

    testWidgets(
        'WONEPRPC61-11: selecting the indicator retries delivery — until it '
        'did, its tooltip promised something nothing performed [0921]',
        (tester) async {
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
      final h = _harness(store);
      await tester.pumpWidget(_host(h.app));
      await tester.pumpAndSettle();

      store.failNextPersist = 'connection closed';
      await _writeComment(tester, 'written on a train');
      expect(h.controller.offlineFailureCount, 1);

      await tester.pumpWidget(indicatorHost(h.controller));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-annotation-indicator')));
      await tester.pumpAndSettle();

      expect(store.retries, 1);
      expect(h.controller.offlineFailureCount, 0);
      expect(find.byKey(const Key('webwork-annotation-indicator')), findsNothing,
          reason: 'nothing undelivered, nothing shown');
    });

    testWidgets(
        'WONEPRPC61-12: with nothing undelivered there is no indicator to '
        'select [0921]', (tester) async {
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
      final h = _harness(store);
      await tester.pumpWidget(_host(h.app));
      await tester.pumpAndSettle();
      await _writeComment(tester, 'delivered');

      await tester.pumpWidget(indicatorHost(h.controller));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-annotation-indicator')), findsNothing);
      expect(store.retries, 0);
    });
  });
}
