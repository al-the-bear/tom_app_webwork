/// woneprpc95 — the shell holds one converged todo index per open document.
///
/// The core suite proves the index converges. What this proves is the half
/// core cannot: that the shell **holds** one, feeds it from the same §8.2
/// subscription the conflicts and the repaint already ride, drops it when the
/// document closes, and rebuilds it when the folder's D11 store arrives or is
/// replaced.
///
/// **What is deliberately not asserted here**, and the reason, so the gap is a
/// decision rather than an oversight: that the Boards panel passes the held
/// index rather than letting `WebworkBoardsOverview` build one. There is no
/// behavioural discriminator — the fallback is *correct*, just slower — so a
/// test for it could not fail, and a test that cannot fail is worse than none.
/// The panel's own suite covers what the panel shows; the parameter is a
/// performance obligation, documented where it is declared.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000000401';
const idTodos = '00000000-0000-4000-8000-000000000402';

WebworkAppState buildState() {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
  );
}

WebworkDocument doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
    id: idRoot, headline: 'Root', type: WebworkSectionType.container),
    WebworkSection(
      id: idTodos,
      headline: 'Tasks',
      type: WebworkSectionType.todo,
      content: {
        'items': [
          {'id': 'i1', 'title': 'Alpha', 'status': 'not-started'},
        ],
      },
    ),
  ]);
  d.markClean();
  return d;
}

Widget host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

void main() {
  group('WONEPRPC95 the shell holds a converged todo index', () {
    test('WONEPRPC95-7: an edit converges the held index, with nothing asked '
        '[0922]', () {
      final state = buildState();
      addTearDown(state.dispose);

      final document = doc();
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: document));

      final index = state.todoIndexFor('a.webwork');
      expect(index, isNotNull);
      expect(index!.entries.map((e) => e.payload.headline), ['Alpha']);

      // No re-index call, no rebuild, no widget: the write emits and the
      // shell's one subscription folds it in.
      document.updateContent(idTodos, {
        'items': [
          {'id': 'i1', 'title': 'Renamed', 'status': 'completed'},
          {'id': 'i2', 'title': 'Beta', 'status': 'not-started'},
        ],
      });

      expect(state.todoIndexFor('a.webwork')!.entries.map((e) => e.payload.headline),
          ['Renamed', 'Beta']);
    });

    test('WONEPRPC95-8: the held index is the same object across edits [0922]',
        () {
      // Held, not rebuilt: if the shell replaced it per change the convergence
      // would be a full rebuild wearing an update's clothes, which is exactly
      // what seam S4 exists to avoid.
      final state = buildState();
      addTearDown(state.dispose);

      final document = doc();
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: document));
      final first = state.todoIndexFor('a.webwork');

      document.updateHeadline(idTodos, 'Renamed section');

      expect(identical(state.todoIndexFor('a.webwork'), first), isTrue);
    });

    test('WONEPRPC95-9: closing drops the index and stops converging it '
        '[0922]', () {
      final state = buildState();
      addTearDown(state.dispose);

      final document = doc();
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: document));
      final held = state.todoIndexFor('a.webwork')!;

      state.workspace.closeDocument('a.webwork');
      expect(state.todoIndexFor('a.webwork'), isNull);

      // The document is still alive and still emitting. The dropped index must
      // not keep converging from it — a subscription outliving its index is
      // work done for a document nobody has open.
      document.updateContent(idTodos, {
        'items': [
          {'id': 'i1', 'title': 'After the close', 'status': 'not-started'},
        ],
      });
      expect(held.entries.map((e) => e.payload.headline), ['Alpha']);
    });

    test('WONEPRPC95-10: a replaced model is indexed instead of as well '
        '[0922]', () {
      // The §8.3 merge case, the same one the search index has: the held index
      // must follow the model the locator now holds, not the one it had.
      final state = buildState();
      addTearDown(state.dispose);

      final first = doc();
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: first));

      final merged = doc();
      merged.updateContent(idTodos, {
        'items': [
          {'id': 'i9', 'title': 'Converged', 'status': 'not-started'},
        ],
      });
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: merged));

      expect(state.todoIndexFor('a.webwork')!.entries.map((e) => e.payload.headline),
          ['Converged']);

      // And the superseded model no longer reaches it.
      first.updateContent(idTodos, {
        'items': [
          {'id': 'i1', 'title': 'From the old model', 'status': 'not-started'},
        ],
      });
      expect(state.todoIndexFor('a.webwork')!.entries.map((e) => e.payload.headline),
          ['Converged']);
    });

    testWidgets('WONEPRPC95-11: the Boards panel shows an edit with no reopen '
        '[0922]', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));

      final document = doc();
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: document));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-activity-boards')));
      await tester.pumpAndSettle();
      expect(find.text('Alpha'), findsOneWidget);

      document.updateContent(idTodos, {
        'items': [
          {'id': 'i1', 'title': 'Alpha', 'status': 'not-started'},
          {'id': 'i2', 'title': 'Beta', 'status': 'not-started'},
        ],
      });
      await tester.pumpAndSettle();

      expect(find.text('Beta'), findsOneWidget,
          reason: 'the panel reads the held index, so a converged entry has to '
              'reach the screen without anything being reopened');
    });
  });
}
