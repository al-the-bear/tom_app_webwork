/// woneprpc8 — the calendar's two DONE WHEN scenarios, reached through the
/// D2 §7 history rather than through a handle the test collected itself.
///
/// `WebworkCalendarView` used to hand its inverse to an `onEdit` sink that no
/// production host bound, so "this is undoable" was asserted against a value
/// only the test could see. The sink is gone: every write goes through the §2.3
/// API and the owning document's recorder keeps it, which is the same place the
/// shell's Undo button reads.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'support/frame.dart';

const idCal = '44444444-4444-4444-8444-444444444444';
const mintedId = '55555555-5555-4555-8555-555555555555';
const _codec = WebworkCalendarCodec();

WebworkSection sectionWith(List<Map<String, Object?>> appointments) {
  final document = WebworkDocument(rootId: idCal);
  final section = WebworkSection(
    id: idCal,
    headline: 'Team calendar',
    type: WebworkSectionType.calendar,
    content: {'appointments': appointments},
  );
  document.attachSection(section);
  return section;
}

WebworkSection weeklySection() => sectionWith([
      {
        'id': 'r1',
        'title': 'Weekly sync',
        'start': wire(2026, 7, 22, 9),
        'end': wire(2026, 7, 22, 10),
        'recurrence': 'FREQ=WEEKLY;COUNT=4',
      },
    ]);

List<CalendarAppointment> stored(WebworkSection s) =>
    _codec.appointmentsFromSection(s);

Widget host(WebworkSection section) => MaterialApp(
      home: Scaffold(
        body: WebworkCalendarView(
          scope: testScope((ref) => ref.sectionId == section.id ? section : null),
          section: section,
          newAppointmentId: () => mintedId,
          clock: deviceClockOn(day(2026, 7, 22)),
        ),
      ),
    );

Future<void> save(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const ValueKey('appointment-save')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('appointment-save')));
  await tester.pumpAndSettle();
}

/// Opens the occurrence row menu for [id] at [start] and picks [itemKey].
Future<void> pickMenu(
  WidgetTester tester,
  String id,
  DateTime start,
  String itemKey,
) async {
  await tester.tap(find.byKey(ValueKey(
      'occurrence-menu-${webworkCalendarEventKey(id, start).value}')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey(itemKey)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('WONEPRPC8-8: adding an appointment is one undo entry',
      (t) async {
    final section = sectionWith(const []);
    final stack = WebworkUndoStack(section.document!);
    addTearDown(stack.dispose);
    final before = Map<String, Object?>.of(section.content);

    await t.pumpWidget(host(section));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('calendar-add')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('appointment-title')), 'Kickoff');
    await save(t);

    expect(stored(section).map((a) => a.title), ['Kickoff']);
    expect(stack.undoCount, 1,
        reason: 'the editor hands nothing out; the document recorded it');

    await stack.undo();
    expect(section.content, before,
        reason: 'and the entry restores the body exactly — the stamp with it');
    expect(stored(section), isEmpty);

    // WONEPRPC99-3: and forward again, on the same terms §4.4's delete is
    // (WONEPRPC8-9). An *added* appointment that cannot be reinstated is the
    // worse of the two to lose, because the user typed it.
    expect(stack.redoCount, 1);
    await stack.redo();
    expect(stored(section).map((a) => a.title), ['Kickoff']);
  });

  testWidgets('WONEPRPC8-9: "delete this occurrence" is one undo entry',
      (t) async {
    final section = weeklySection();
    final stack = WebworkUndoStack(section.document!);
    addTearDown(stack.dispose);
    final before = Map<String, Object?>.of(section.content);

    await t.pumpWidget(host(section));
    await t.pumpAndSettle();
    await pickMenu(
        t, 'r1', at(2026, 7, 22, 9), 'occurrence-delete-one');

    expect(stored(section).single.exceptions, [at(2026, 7, 22, 9)],
        reason: '§4.4 detaches the occurrence as an exception rather than '
            'rewriting the series');
    expect(stack.undoCount, 1);

    await stack.undo();
    expect(section.content, before);

    // …and forward again, because a §4.4 action the user cannot reinstate is
    // an escape hatch rather than an edit.
    await stack.redo();
    expect(stored(section).single.exceptions, [at(2026, 7, 22, 9)]);
  });

  testWidgets('WONEPRPC8-10: two edits are two entries, undone newest first',
      (t) async {
    // The complement to the board's grouped drop: a gesture is one entry, and
    // two gestures are two. Without this, "one entry" could be satisfied by a
    // recorder that collapsed everything.
    final section = sectionWith(const []);
    final stack = WebworkUndoStack(section.document!);
    addTearDown(stack.dispose);

    await t.pumpWidget(host(section));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('calendar-add')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('appointment-title')), 'First');
    await save(t);
    await t.tap(find.byKey(const ValueKey('calendar-add')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('appointment-title')), 'Second');
    await save(t);

    expect(stack.undoCount, 2);
    await stack.undo();
    expect(stored(section).map((a) => a.title), ['First'],
        reason: 'newest first — the second add is the one that goes');
  });
}

/// A scope whose registry carries a stub body for the one type these tests
/// embed.
///
/// Stubs rather than the real editors: seam ARC5-CT forbids one content-type
/// package depending on another, so this package cannot reach the D6 text body
/// or the C3 checklist even in a test. What the overlay owes is that it draws
/// the section **through the one registry**; what the body looks like is the
/// composition root's answer, asserted where the root is.
WebworkRenderScope testScope(WebworkSectionResolver resolver) =>
    WebworkRenderScope(
      document: WebworkDocument(rootId: 'host'),
      registry: WebworkContentViewRegistry()
        ..register(
          WebworkSectionType.todo,
          (context, data) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final item in const WebworkTodoCodec()
                  .listFromContent(data.section.content)
                  .items)
                Text(item.headline),
            ],
          ),
        )
        ..fallback = (context, data) =>
            Text('[body: ${data.section.type.name} @${data.depth}]'),
      resolver: resolver,
    );
