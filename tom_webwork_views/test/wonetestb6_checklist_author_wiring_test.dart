/// wonetestb6 — the registration hands the D3 §1.2 identity to the checklist,
/// and the `unknown` sentinel arrives as no author at all.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

const idRoot = 'b6200000-0000-4000-8000-000000000001';
const idTodo = 'b6200000-0000-4000-8000-000000000002';

Future<WebworkTodoChecklist> checklistFor(
    WidgetTester tester, String author) async {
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
  registerWebworkContentViews(state);
  final todo = WebworkSection(
    id: idTodo,
    headline: 'Tasks',
    type: WebworkSectionType.todo,
  );
  final document = WebworkDocument(rootId: idRoot)
    ..attachSection(WebworkSection(
        id: idRoot, headline: 'Root', type: WebworkSectionType.container))
    ..attachSection(todo);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => state.registry.build(
          context,
          WebworkContentViewContext(
            scope: WebworkRenderScope(
              document: document,
              registry: state.registry,
              resolver: document.resolveRef,
            ),
            section: todo,
            author: author,
          ),
        ),
      ),
    ),
  ));
  return tester.widget<WebworkTodoChecklist>(find.byType(WebworkTodoChecklist));
}

void main() {
  testWidgets('WONETESTB6-V1: the checklist is given the identity\'s author '
      'id [1013]', (tester) async {
    expect((await checklistFor(tester, 'alexis')).author, 'alexis');
  });

  testWidgets('WONETESTB6-V2: with no identity set the checklist has no '
      'author [1013]', (tester) async {
    expect(
      (await checklistFor(tester, TomIdentity.unknownAuthorId)).author,
      isNull,
    );
  });
}
