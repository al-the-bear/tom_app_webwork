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
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = 'c6800000-0000-4000-8000-000000000001';
const idText = 'c6800000-0000-4000-8000-000000000002';
const locator = '/docs/handbook.webwork';

final identity = TomIdentity(
  authorId: 'gh-login-alexis',
  displayName: 'Alexis K',
);

final class _MemoryStore extends WebworkAnnotationStoreBase {
  _MemoryStore(this.scope);

  @override
  final WebworkAnnotationScope scope;

  /// A backend that **answers and refuses** — D11 §7.3's other failure shape,
  /// which propagates rather than queueing because it will refuse identically
  /// on every replay.
  bool refuse = false;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {
    if (refuse) throw StateError('the backend refused: bad credentials');
  }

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
      initialValue: data.todo.title,
      onFieldSubmitted: (text) =>
          data.onChanged(data.todo.copy()..title = text),
    );

WebworkAppState _harness(WebworkAnnotationStore store) {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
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
      identity: identity,
      createStore: (scope, backend, form) => WebworkAnnotationStoreResult(store),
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

  group('woneprpc68 a delivery failure costs the send, never the act', () {
    testWidgets('C68-14: a refused write is applied and reported, not thrown '
        '[0921]', (tester) async {
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator))
        ..refuse = true;
      final app = _harness(store);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();

      await _writeComment(tester, 'needs a citation');

      expect(
        tester.takeException(),
        isNull,
        reason:
            'this reached the button handler as an unhandled async '
            'error, so the user saw nothing at all',
      );
      expect(
        _comments(store),
        hasLength(1),
        reason:
            'applied locally — §7.3 keeps "what happened to the '
            'annotation" and "did it reach the backend" apart',
      );
      final notices = app.annotations!.takeNotices();
      expect(notices, hasLength(1));
      expect(
        notices.single.message,
        contains('Add comment'),
        reason: 'named after the gesture, which is what a user recognises',
      );
      expect(
        notices.single.finding.fields['error'],
        'StateError',
        reason:
            'the class, not the content — §7.1 forbids putting what a '
            'person wrote into a log that may be attached to a bug report',
      );
      expect(
        notices.single.finding.fields.values.join(' '),
        isNot(contains('needs a citation')),
      );
    });

    testWidgets('C68-15: a refused undo keeps the act in the history [0921]', (
      tester,
    ) async {
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
      final app = _harness(store);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();
      await _writeComment(tester, 'needs a citation');
      app.annotations!.takeNotices();

      // `DefaultUndoManager.undo` takes the entry off the stack *before*
      // awaiting it, so a reversal that throws leaves the annotation reversed,
      // undelivered, and absent from both sides of the history — the one
      // outcome there is no way back from.
      store.refuse = true;
      await _undo(app).undo();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(_comments(store), isEmpty, reason: 'the reversal did happen');
      expect(
        _undo(app).canRedo,
        isTrue,
        reason: 'and it is still an act the user can put back',
      );
      expect(
        app.annotations!.takeNotices(),
        hasLength(1),
        reason: 'the failure is reported rather than swallowed',
      );

      store.refuse = false;
      await _undo(app).redo();
      await tester.pumpAndSettle();
      expect(_comments(store).single.body, 'needs a citation');
    });

    testWidgets('C68-17: the report reaches the user, not just the queue '
        '[0921]', (tester) async {
      // `WebworkShell` drains the notice queue on the controller's
      // notification. `_record` does not notify — its other callers run inside
      // a flow that does — so a report arriving from a gesture the controller
      // knows nothing about would sit queued until something unrelated
      // happened to notify, which is a report nobody asked for at a moment
      // that makes no sense.
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator))
        ..refuse = true;
      final app = _harness(store);
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: WebworkAppScope(
            state: app,
            child: const Scaffold(body: SafeArea(child: WebworkShell())),
          ),
        ),
      );
      app.workspace.openSection(locator: locator, sectionId: idText);
      await tester.pumpAndSettle();

      var notified = 0;
      app.annotations!.addListener(() => notified++);
      app.annotations!.reportDeliveryFailure(
        store.scope,
        webworkAnnotationDeliveryNotice(
          scope: store.scope.folder,
          sectionId: idText,
          label: 'Add comment',
          error: StateError('refused'),
        ),
      );
      await tester.pumpAndSettle();

      expect(notified, 1, reason: 'the shell drains on notification');
      expect(
        find.byKey(const Key('webwork-annotation-notice')),
        findsOneWidget,
        reason: 'and the drain has to have produced something visible',
      );
      expect(
        app.annotations!.notices,
        isEmpty,
        reason: 'consumed on display, like every other notice',
      );
    });

    testWidgets('C68-16: a delivered write reports nothing [0921]', (
      tester,
    ) async {
      // The anti-vacuity half: a notice on every write would make the two
      // indistinguishable, and a user learns to dismiss a report that is
      // always there.
      final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
      final app = _harness(store);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();

      await _writeComment(tester, 'needs a citation');
      await _undo(app).undo();
      await tester.pumpAndSettle();
      await _undo(app).redo();
      await tester.pumpAndSettle();

      expect(app.annotations!.takeNotices(), isEmpty);
    });
  });
}
