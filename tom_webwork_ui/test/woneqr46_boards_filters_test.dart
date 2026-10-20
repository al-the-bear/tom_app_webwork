/// woneqr46 — the Boards panel's filters (D8 §9.2), through the running shell.
///
///  (1) The status filter carries `decision-needed`, the shared model's sixth
///      status.
///  (7) The panel filters by **category**, with the §5.2 semantics the core
///      already evaluates: effective categories (inherited down the tree),
///      hierarchy-expanding, offered with their ancestors.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = 'a0000000-0000-4000-8000-00000000000a';
const idApi = 'a1111111-1111-4111-8111-111111111111';
const idApiTodos = 'a2222222-2222-4222-8222-222222222222';
const idOps = 'a3333333-3333-4333-8333-333333333333';

const locator = '/folder/a.webwork';

/// root → api chapter [docs/api] → its todo list (inherits docs/api);
///      → ops todo list [ops].
WebworkDocument _document() => WebworkDocument.of(rootId: idRoot, sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Handbook',
        type: WebworkSectionType.container,
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: idApi)),
          WebworkChild(ref: WebworkRef(sectionId: idOps)),
        ],
      ),
      WebworkSection(
        id: idApi,
        headline: 'API chapter',
        type: WebworkSectionType.text,
        categories: const ['docs/api'],
        children: const [WebworkChild(ref: WebworkRef(sectionId: idApiTodos))],
      ),
      WebworkSection(
        id: idApiTodos,
        headline: 'API tasks',
        type: WebworkSectionType.todo,
        content: const {
          'items': [
            {'id': 'api-1', 'title': 'Document the endpoints'},
            {
              'id': 'api-2',
              'title': 'Pick the auth scheme',
              'status': 'decision-needed',
            },
          ],
        },
      ),
      WebworkSection(
        id: idOps,
        headline: 'Ops tasks',
        type: WebworkSectionType.todo,
        categories: const ['ops'],
        content: const {
          'items': [
            {'id': 'ops-1', 'title': 'Rotate the keys'},
          ],
        },
      ),
    ]);

Future<WebworkAppState> _open(WidgetTester tester) async {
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
  );
  addTearDown(app.dispose);
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: app,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    ),
  ));
  app.workspace
      .openDocument(WebworkOpenDocument(locator: locator, document: _document()));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('webwork-activity-boards')));
  await tester.pumpAndSettle();
  return app;
}

Future<void> _choose(WidgetTester tester, String dropdown, String value) async {
  await tester.tap(find.byKey(Key(dropdown)));
  await tester.pumpAndSettle();
  await tester.tap(find.text(value).last);
  await tester.pumpAndSettle();
}

Finder _todo(String id) => find.byKey(Key('webwork-boards-todo-$id'));

void main() {
  testWidgets('WONEQR46-7a: the category filter offers each effective category '
      'with its ancestors [1004]', (tester) async {
    await _open(tester);
    await tester.tap(find.byKey(const Key('webwork-boards-category')));
    await tester.pumpAndSettle();

    for (final category in ['Any category', 'docs', 'docs/api', 'ops']) {
      expect(find.text(category), findsWidgets, reason: category);
    }
  });

  testWidgets('WONEQR46-7b: choosing a category filters by effective, '
      'hierarchy-expanding category [1004]', (tester) async {
    await _open(tester);
    expect(_todo('api-1'), findsOneWidget);
    expect(_todo('ops-1'), findsOneWidget);

    // `docs` covers `docs/api`, which the todo list inherits from its chapter.
    await _choose(tester, 'webwork-boards-category', 'docs');
    expect(_todo('api-1'), findsOneWidget);
    expect(_todo('api-2'), findsOneWidget);
    expect(_todo('ops-1'), findsNothing);

    await _choose(tester, 'webwork-boards-category', 'ops');
    expect(_todo('api-1'), findsNothing);
    expect(_todo('ops-1'), findsOneWidget);

    await _choose(tester, 'webwork-boards-category', 'Any category');
    expect(_todo('api-1'), findsOneWidget);
    expect(_todo('ops-1'), findsOneWidget);
  });

  testWidgets('WONEQR46-7c: the category combines with the other facets — a '
      'conjunction, as in §5.2 [1004]', (tester) async {
    await _open(tester);
    await _choose(tester, 'webwork-boards-category', 'docs/api');
    await _choose(tester, 'webwork-boards-status', 'not-started');
    expect(_todo('api-1'), findsOneWidget);
    expect(_todo('api-2'), findsNothing);
    expect(_todo('ops-1'), findsNothing);
  });

  testWidgets('WONEQR46-1h: the status filter carries decision-needed [1004]',
      (tester) async {
    await _open(tester);
    await _choose(tester, 'webwork-boards-status', 'decision-needed');
    expect(_todo('api-2'), findsOneWidget);
    expect(_todo('api-1'), findsNothing);
    expect(_todo('ops-1'), findsNothing);
  });
}
