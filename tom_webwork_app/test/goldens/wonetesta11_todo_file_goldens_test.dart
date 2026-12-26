/// wonetesta11 — golden shots of the D36 §7 todo-file editor in the real
/// desktop root: the list with its header and validity, the details editor,
/// the board over the file, and the aggregate over every todo file under the
/// root — and the list in the dark theme.
///
/// The root folder is a fixture written at a fixed path under `testlog/` and
/// removed when each case ends. Every case asserts what it shows before it
/// compares pixels. Run with the other goldens: `flutter test --tags golden
/// test/goldens`.
@Tags(['golden'])
@Timeout(Duration(minutes: 10))
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_todo_ui/tom_todo_ui.dart';
import 'package:tom_ui_testing/tom_ui_testing.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';
import 'package:tom_core_agentic/agent_sdk.dart';

import '../ui_flows/support/ui_flow.dart' show FakeAiTransport, settle;
import 'support/golden_harness.dart';

/// Relative to the package, so no shot names this machine (wonetestb20/b21).
final String _testlog = 'testlog';
final Directory _data = Directory('$_testlog/todo_file_goldens_data');
final Directory _root = Directory('$_testlog/todo_file_goldens_root/notes');

final GlobalKey _boundary = GlobalKey();

const String _schema = '''{
  "\$schema": "http://json-schema.org/draft-07/schema#",
  "type": "object",
  "required": ["todos"],
  "properties": {
    "quest": {"type": ["string", "null"]},
    "updated": {"type": ["string", "null"]},
    "author": {"type": ["string", "null"]},
    "todos": {"type": "array", "items": {
      "type": "object",
      "required": ["id", "description", "status"]
    }}
  }
}''';

const Map<String, String> _files = {
  'schemas/todo.schema.json': _schema,
  'garden/todos.garden.todo.yaml': '''# Garden Quest - Todo List
# yaml-language-server: \$schema=../schemas/todo.schema.json

quest: garden
author: me
updated: "2026-10-01"

todos:
  - id: gx1_ajka-plant
    title: Plant the spring beds
    description: Beans, peas and lettuce in the south bed.
    status: in-progress
    priority: high
    due: "2026-10-20"
    tags:
      - beds
    blocking:
      - gx4_ajka-fence
  - id: gx2_ajka-water
    title: Water twice a week
    description: Mornings, before nine.
    status: not-started
    estimate: PT1H
    user_action: true
  - id: gx3_ajka-compost
    title: Turn the compost
    description: The left bin first.
    status: decision-needed
    decisions:
      - summary: Which bin
        decision_needed: Left or right first?
  - id: gx4_ajka-fence
    title: Mend the fence
    description: The north side.
    status: blocked
    blocked_by:
      - gx1_ajka-plant
  - id: gx5_ajka-order
    title: Order seeds
    description: From the usual shop.
    status: completed
    completed_date: "2026-10-02"
    last_answer: |-
      ## Ordered

      Beans, peas and lettuce from **the usual shop**; delivery on Friday.
''',
  'garden/session-todo.mbp.garden.todo.yaml': '''quest: garden
todos:
  - id: sx1_ajka-ask
    title: Ask the neighbour about the hedge
    description: Before the weekend.
    status: not-started
''',
  'kitchen/todos.kitchen.todo.yaml': '''quest: kitchen
todos:
  - id: kx1_ajka-shelf
    title: Fix the shelf
    description: The one over the sink.
    status: in-progress
    priority: medium
''',
};

void _writeTree() {
  final parent = _root.parent;
  if (parent.existsSync()) parent.deleteSync(recursive: true);
  addTearDown(() {
    if (parent.existsSync()) parent.deleteSync(recursive: true);
  });
  for (final e in _files.entries) {
    File('${_root.path}/${e.key}')
      ..createSync(recursive: true)
      ..writeAsStringSync(e.value);
  }
}

Future<void> _real(WidgetTester tester, [Future<void> Function()? work]) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(() async {
      if (i == 0) await work?.call();
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });
    await settle(tester);
  }
}

Future<WebworkAppState> _boot(
  WidgetTester tester, {
  Brightness brightness = Brightness.light,
}) async {
  _writeTree();
  if (_data.existsSync()) _data.deleteSync(recursive: true);
  _data.createSync(recursive: true);
  tester.view.physicalSize = goldenDesktopSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: WebworkApp(
        dataDirectory: _data.path,
        auditLog: AgentMemoryAuditLog(),
        secrets: TomInMemorySecretStore(),
        // The stand-in transport's state is the test's, so its sessions run here.
        aiSessions: AgentSdkSessionManager(
          hosting: AgentSdkSessionHosting.inProcess,
        ),
        aiTransports: (_) => [FakeAiTransport()],
      ),
    ),
  );
  await _real(tester);
  final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
  final browser = (app.workspaceHost! as WebworkLocalWorkspaceHost).browser;
  // The root's path is shown from the package root, the same everywhere.
  browser.home = tomGoldenHome;
  await _real(tester, () => browser.addRoot(_root.path));
  for (final folder in ['garden', 'kitchen']) {
    browser.toggle(folder);
  }
  await tester.tap(
    find.byKey(TomAreaLayout.leftTabKey(WebworkAreaIds.workspaceTab)),
  );
  app.tabs.openFile(root: _root.path, path: 'garden/todos.garden.todo.yaml');
  await _real(tester);
  return app;
}

Future<void> _shot(WidgetTester tester, String name) async {
  await settle(tester);
  expect(tester.takeException(), isNull);
  await expectTomGolden(
    tester,
    find.byKey(_boundary),
    'macos/todo_file_$name.png',
  );
}

Finder _row(String id) =>
    find.byWidgetPredicate((w) => w is TomTodoRow && w.item.id == id);

void _case(
  String id,
  String description,
  Future<void> Function(WidgetTester) body,
) => testWidgets('$id: $description [1011]', (tester) async {
  if (tomGoldenSkipReason case final reason?) {
    markTestSkipped(reason);
    return;
  }
  await body(tester);
}, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

void main() {
  setUpAll(() async {
    await loadTomGoldenFonts();
    useTomTestlogComparator(
      'test/goldens/wonetesta11_todo_file_goldens_test.dart',
    );
  });

  _case(
    'WONETESTA11-G1',
    'the list: the header, the validity and every '
        'todo as the D8 row',
    (tester) async {
      await _boot(tester);
      expect(find.byKey(const Key('tom-todo-file-editor')), findsOneWidget);
      for (final id in [
        'gx1_ajka-plant',
        'gx3_ajka-compost',
        'gx5_ajka-order',
      ]) {
        expect(_row(id), findsOneWidget);
      }
      expect(find.text('Valid'), findsOneWidget);
      await _shot(tester, 'list');
    },
  );

  _case('WONETESTA11-G2', 'the details editor over a todo of the file', (
    tester,
  ) async {
    await _boot(tester);
    await tester.tap(
      find.descendant(
        of: _row('gx3_ajka-compost'),
        matching: find.byIcon(Icons.more_horiz),
      ),
    );
    await settle(tester);
    await tester.tap(find.byKey(const Key('tom-todo-details')));
    await settle(tester);
    expect(find.text('Which bin'), findsWidgets);
    await _shot(tester, 'details');
  });

  // What the VS Code extension shows on a todo and the shared widgets show
  // too (qim_none-2): the todos a todo blocks, read-only, and the answer of
  // the queue run that executed it, rendered.
  _case('WONETESTA11-G6', 'the details of a todo that blocks another', (
    tester,
  ) async {
    await _boot(tester);
    await tester.tap(
      find.descendant(
        of: _row('gx1_ajka-plant'),
        matching: find.byIcon(Icons.more_horiz),
      ),
    );
    await settle(tester);
    await tester.tap(find.byKey(const Key('tom-todo-details')));
    await settle(tester);
    final blocks = find.byKey(
      const Key('tom-todo-details-blocks-gx4_ajka-fence'),
    );
    expect(blocks, findsOneWidget);
    await tester.ensureVisible(blocks);
    await _shot(tester, 'details_blocks');
  });

  _case('WONETESTA11-G7', 'the details of a todo with its last answer', (
    tester,
  ) async {
    await _boot(tester);
    await tester.tap(
      find.descendant(
        of: _row('gx5_ajka-order'),
        matching: find.byIcon(Icons.more_horiz),
      ),
    );
    await settle(tester);
    await tester.tap(find.byKey(const Key('tom-todo-details')));
    await settle(tester);
    final answer = find.byKey(const Key('tom-todo-details-last-answer'));
    expect(
      find.descendant(of: answer, matching: find.text('Ordered')),
      findsOneWidget,
    );
    await tester.ensureVisible(answer);
    await _shot(tester, 'details_answer');
  });

  _case('WONETESTA11-G3', 'the board over the file, a column per status', (
    tester,
  ) async {
    final app = await _boot(tester);
    // The board's columns want the width the right panel would take.
    app.areaLayout.toggleRightPanel();
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('tom-todo-file-view')),
        matching: find.text('Board'),
      ),
    );
    await _real(tester);
    expect(find.text('To do'), findsOneWidget);
    expect(find.text('Decision needed'), findsWidgets);
    expect(find.text('Plant the spring beds'), findsOneWidget);
    await _shot(tester, 'board');
  });

  _case('WONETESTA11-G4', 'the aggregate over every todo file under the root', (
    tester,
  ) async {
    await _boot(tester);
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('tom-todo-file-view')),
        matching: find.text('All files'),
      ),
    );
    // The aggregate reads every todo file under the root from disk; wait for
    // its rows rather than a fixed time, which a loaded machine outlasts.
    await tester.pumpUntil(
      find.byKey(const Key('tom-todo-aggregate-row-kx1_ajka-shelf')),
      what: 'the aggregate over the root',
    );
    await settle(tester);
    expect(
      find.byKey(const Key('tom-todo-aggregate-row-kx1_ajka-shelf')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('tom-todo-aggregate-row-sx1_ajka-ask')),
      findsOneWidget,
    );
    await _shot(tester, 'aggregate');
  });

  _case('WONETESTA11-G5', 'the list in the dark theme', (tester) async {
    await _boot(tester, brightness: Brightness.dark);
    expect(_row('gx1_ajka-plant'), findsOneWidget);
    await _shot(tester, 'list_dark');
  });
}
