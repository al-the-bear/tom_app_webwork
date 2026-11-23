/// woneprpd5 / woneprpd107 — an import says where it put the tasks, and leaves
/// the view where it is.
///
/// The import writes tasks into a section beside the calendar. The rule every
/// section-creating action now follows (woneprpd107, D4 §6.1): the calendar
/// the user is looking at stays in front, and a notice names the section —
/// created or existing — with an Open action. It used to open the section,
/// which took the tab away from someone reading a calendar.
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

final _notice = find.byKey(const Key('webwork-created-section-notice'));
final _open = find.byKey(const Key('webwork-created-section-open'));

void main() {
  testWidgets(
      'D107-I1: importing into a new section keeps the calendar in front and '
      'names the new section, with Open', (t) async {
    final state = await c6.openCalendar(t);
    await c6.reachReview(t);
    await c6.chooseDestination(t, 'New "Imported tasks" section');
    await t.tap(find.byKey(const Key('webwork-ical-review-apply')));
    await t.pumpAndSettle();

    expect(shown(state)!.id, _idCalendar, reason: 'the view stays put');
    expect(_notice, findsOneWidget);
    expect(find.text('Imported 1 task into a new section, "Imported tasks".'),
        findsOneWidget);
    expect(state.undoFor(_locator)!.undoCount, 1,
        reason: 'a notice is not history');

    await t.tap(_open);
    await t.pumpAndSettle();
    final section = shown(state)!;
    expect(section.type, WebworkSectionType.todo);
    expect(section.headline, 'Imported tasks');
    expect(
        const WebworkTodoCodec()
            .listFromSection(section)
            .items
            .map((i) => i.headline),
        ['Write the report']);
  });

  testWidgets(
      'D107-I2: importing into an existing section names it and opens nothing',
      (t) async {
    final state = await c6.openCalendar(t, todoSection: true);
    await c6.reachReview(t);
    await c6.chooseDestination(t, 'Team tasks');
    await t.tap(find.byKey(const Key('webwork-ical-review-apply')));
    await t.pumpAndSettle();

    expect(shown(state)!.id, _idCalendar);
    expect(find.text('Imported 1 task into "Team tasks".'), findsOneWidget);
    await t.tap(_open);
    await t.pumpAndSettle();
    expect(shown(state)!.id, _idTodos);
  });

  testWidgets('D107-I3: declining says nothing further and leaves the calendar',
      (t) async {
    final state = await c6.openCalendar(t, todoSection: true);
    await c6.reachReview(t);
    await t.tap(find.byKey(const Key('webwork-ical-review-apply')));
    await t.pumpAndSettle();

    expect(shown(state)!.id, _idCalendar);
    expect(_notice, findsNothing,
        reason: 'the review already reported what was not imported');
  });
}
