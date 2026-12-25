/// woneprpc99 — the D11 §8.1 annotation panel's todo row, joined up.
///
/// This is the one of the eight in-place surfaces whose "one gesture is one
/// undo entry" was assembled from three tests rather than shown once, and the
/// assembly is sound but it is an assembly:
///
///  * `tom_webwork_todos`' `woneprpb19` drives the **real row** and proves it
///    is controlled — it reports an edited copy and writes nothing itself;
///  * `tom_webwork_ui`'s `woneprpc61` / `woneprpc68` drive the **panel** and
///    prove a reported edit becomes one reversible store write — with a
///    *stubbed* row, because seam S26 forbids that package naming
///    `tom_webwork_todos`;
///  * this package's `woneprpb19` proves the composition root puts the real
///    row in the slot — by calling the registered builder directly.
///
/// Every link holds and nothing walks the chain. `tom_webwork_app` is the only
/// package that may name both ends, which is why the join lives here — the
/// same reason `woneprpc16` puts the board's end-to-end here.
///
/// **What it would catch.** The row is controlled, so a split across entries
/// could only originate in the panel — but "the real row reports what the stub
/// reported" is an interface claim that nothing checks, and an interface claim
/// nobody exercises is how a slot comes to hold something that satisfies the
/// type and not the contract.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _locator = '/docs/a.webwork';
const _idRoot = '00000000-0000-4000-8000-000000000701';
const _idText = '00000000-0000-4000-8000-000000000702';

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

WebworkDocument _doc() {
  final d = WebworkDocument.of(
    rootId: _idRoot,
    sections: [
      WebworkSection(
        id: _idRoot,
        headline: 'Root',
        type: WebworkBodyKind.container,
      ),
      WebworkSection(
        id: _idText,
        headline: 'Chapter 1',
        type: WebworkBodyKind.richtext,
      ),
    ],
  );
  d.markClean();
  return d;
}

WebworkAppState _buildState() {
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
    annotations: TomAnnotationController(
      scopeFor: webworkAnnotationScopeFor,
      settings: TomCollaborationSettings(),
      identity: const TomIdentity(displayName: 'Alexis K', authorId: 'alexis'),
      createStore: (scope, backend, form) =>
          TomAnnotationStoreResult(_MemoryStore(scope)),
    ),
  );
  // The real registrations — the whole point. No stub row anywhere below.
  registerWebworkContentViews(app);
  return app;
}

Widget _host(WebworkAppState state) => MaterialApp(
  home: WebworkAppScope(
    state: state,
    child: const Scaffold(
      body: SizedBox(
        width: 420,
        child: WebworkSectionAnnotationPanel(
          documentLocator: _locator,
          sectionId: _idText,
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets(
    'WONEPRPC99-5: the real row inside the real panel is one undo entry, '
    'undone and redone whole [0922]',
    (tester) async {
      final app = _buildState();
      addTearDown(app.dispose);
      app.workspace.openDocument(
        WebworkOpenDocument(locator: _locator, document: _doc()),
      );
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();

      final store = app.annotationsFor(_locator)!;
      await tester.tap(find.byKey(const Key('tom-annotation-add-todo')));
      await tester.pumpAndSettle();
      final todo = store.annotationsFor(_idText).todos.single;
      expect(todo.item.isDone, isFalse);

      final undo = app.undoFor(_locator)!;
      final entriesBefore = undo.undoCount;

      // The D8 §4 checkbox, on the production row the root registered — not a
      // stub with the same signature.
      await tester.tap(find.byKey(Key('todo-done-${todo.item.id}')));
      await tester.pumpAndSettle();

      expect(store.annotationsFor(_idText).todos.single.item.isDone, isTrue);
      expect(
        undo.undoCount,
        entriesBefore + 1,
        reason:
            'one tick is one entry — an annotation write reaches the same '
            'history a document write does (D11 §3.5)',
      );

      await undo.undo();
      await tester.pumpAndSettle();
      expect(
        store.annotationsFor(_idText).todos.single.item.isDone,
        isFalse,
        reason: 'and it reverses in the store the write landed in',
      );

      await undo.redo();
      await tester.pumpAndSettle();
      expect(
        store.annotationsFor(_idText).todos.single.item.isDone,
        isTrue,
        reason:
            'an entry that only goes one way is an escape hatch, not '
            'history',
      );
    },
  );
}
