/// woneqr46 (6) — D8 §7.2 through the real registrations: tapping an item card
/// opens its todo section in the overlay with **that item** focused.
///
/// `tom_webwork_todos` proves the board hands the item id to the body and that
/// the checklist marks a row it is given; only the composition root joins the
/// two, so only here can the join be shown to hold.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

const locator = 'q46.webwork';
const idRoot = 'f4600000-0000-4000-8000-000000000001';
const idTodos = 'f4600000-0000-4000-8000-000000000002';
const idBoard = 'f4600000-0000-4000-8000-000000000003';

WebworkDocument _document() {
  final document = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ),
    WebworkSection(
      id: idTodos,
      headline: 'Sprint',
      type: WebworkSectionType.todo,
      content: const {
        'items': [
          {'id': 't1', 'title': 'First task', 'status': 'not-started'},
          {'id': 't2', 'title': 'Second task', 'status': 'decision-needed'},
          {'id': 't3', 'title': 'Third task', 'status': 'not-started'},
        ],
      },
    ),
    WebworkSection(
      id: idBoard,
      headline: 'Board',
      type: WebworkSectionType.kanban,
      content: const {
        'columns': [
          {
            'name': 'Needs a decision',
            'match': {'status': 'decision-needed'},
          },
        ],
      },
    ),
  ]);
  document
    ..insertChild(idRoot, null, const WebworkRef(sectionId: idTodos))
    ..insertChild(idRoot, null, const WebworkRef(sectionId: idBoard))
    ..markClean();
  return document;
}

void main() {
  testWidgets('WONEQR46-6d: the overlay of an item card opens the real '
      'checklist on that item [1004]', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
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
    registerWebworkContentViews(state);
    await tester.pumpWidget(MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    ));
    state.workspace
      ..openDocument(WebworkOpenDocument(locator: locator, document: _document()))
      ..openSection(locator: locator, sectionId: idBoard);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Second task'));
    await tester.pumpAndSettle();

    final overlay = find.byType(Dialog);
    expect(overlay, findsOneWidget);
    expect(
      find.descendant(
          of: overlay,
          matching: find.byKey(const Key('webwork-todo-focused-t2'))),
      findsOneWidget,
    );
    expect(find.byKey(const Key('webwork-todo-focused-t1')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
