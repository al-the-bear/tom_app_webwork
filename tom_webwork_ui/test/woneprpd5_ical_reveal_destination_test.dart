/// woneprpd5 — an import shows where it put the tasks.
///
/// The import wrote tasks into a section beside the calendar and left the
/// calendar tab focused. For a section it had just created that meant the
/// tasks landed somewhere the user had never seen and had to go and find.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'woneprpc6_ical_todo_destination_test.dart' as c6;

const _idCalendar = '00000000-0000-4000-8000-000000000002';
const _idTodos = '00000000-0000-4000-8000-000000000003';
const _locator = 'a.webwork';

WebworkSection? shown(WebworkAppState state) {
  final tab = state.workspace.activeTab;
  return tab == null ? null : state.workspace.sectionFor(tab);
}

void main() {
  testWidgets('importing into a new section leaves that section open',
      (t) async {
    final state = await c6.openCalendar(t);
    await c6.reachReview(t);
    await c6.chooseDestination(t, 'New "Imported tasks" section');
    await t.tap(find.byKey(const Key('webwork-ical-review-apply')));
    await t.pumpAndSettle();

    final section = shown(state)!;
    expect(section.type, WebworkSectionType.todo);
    expect(section.headline, 'Imported tasks');
    expect(
        const WebworkTodoCodec()
            .listFromSection(section)
            .items
            .map((i) => i.title),
        ['Write the report']);
    expect(state.undoFor(_locator)!.undoCount, 1,
        reason: 'revealing is navigation and adds no history entry');
  });

  testWidgets('importing into an existing section opens it', (t) async {
    final state = await c6.openCalendar(t, todoSection: true);
    await c6.reachReview(t);
    await c6.chooseDestination(t, 'Team tasks');
    await t.tap(find.byKey(const Key('webwork-ical-review-apply')));
    await t.pumpAndSettle();

    expect(shown(state)!.id, _idTodos);
  });

  testWidgets('declining leaves the calendar in front', (t) async {
    final state = await c6.openCalendar(t, todoSection: true);
    await c6.reachReview(t);
    await t.tap(find.byKey(const Key('webwork-ical-review-apply')));
    await t.pumpAndSettle();

    expect(shown(state)!.id, _idCalendar);
  });
}
