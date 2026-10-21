/// woneprpb19 — the composition root's half of the D11 §8 editor seam.
///
/// The panel's own suite registers stubs, because `tom_webwork_ui` may not name
/// `tom_webwork_todos` / `_calendars` (seam S26). That leaves exactly one thing
/// unasserted anywhere else: that the **production** editors are what the
/// standalone app puts in those two slots. A panel with two empty slots
/// silently degrades — the add buttons are disabled and nothing is broken — so
/// forgetting to register them would not fail any other test.
library;

import 'package:tom_core_calendar/tom_core_calendar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

WebworkAppState _state() {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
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
  registerWebworkContentViews(state);
  return state;
}

void main() {
  testWidgets('the todo slot builds the D8 §4 row, not a second form',
      (tester) async {
    final state = _state();
    final builder = state.annotationEditors.todoBuilder;
    expect(builder, isNotNull);

    WebworkTodo? reported;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => builder!(
            context,
            WebworkAnnotationTodoContext(
              todo: WebworkTodo(id: 'a', title: 'Review the merge'),
              readOnly: false,
              onChanged: (edited) => reported = edited,
            ),
          ),
        ),
      ),
    ));

    expect(find.byType(WebworkTodoRow), findsOneWidget);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(reported?.status, WebworkTodoStatus.completed);
    state.dispose();
  });

  testWidgets('the appointment slot opens the D9 §7 dialog', (tester) async {
    final state = _state();
    final editor = state.annotationEditors.appointmentEditor;
    expect(editor, isNotNull);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => editor!(
              context,
              CalendarAppointment(
                id: 'a',
                title: 'Standup',
                start: DateTime.utc(2026, 3, 2, 9),
                end: DateTime.utc(2026, 3, 2, 9, 30),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('appointment-dialog')), findsOneWidget);
    state.dispose();
  });
}
