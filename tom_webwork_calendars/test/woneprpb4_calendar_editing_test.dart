/// woneprpb4 — recurrence and all-day **editing** in the calendar editor.
///
/// The model could parse and expand a rule since C5 landed, but nothing could
/// write one: `recurrence` and `allDay` were YAML-only fields. These tests
/// assert the three things D9 §4.4 and §7 promise a user can do without
/// opening the file —
///
///  (1) make an event repeat weekly (§4.1 subset through the repeat control);
///  (2) cancel one occurrence of a series (§4.4, as an `EXDATE`);
///  (3) flip an event to all-day (§2.2 form conversion);
///
/// — plus the rule that governs everything the controls *cannot* express:
/// an imported RRULE outside the §4.1 subset survives an unrelated edit
/// byte-identically (§4.3, degrade never delete).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idCal = '11111111-1111-4111-8111-111111111111';
const mintedId = '99999999-9999-4999-8999-999999999999';

/// A calendar section holding [appointments], as authored YAML — **owned by a
/// document**, which is what an editable section actually is.
///
/// Ownership is load-bearing rather than decoration: since woneprpb27 every
/// write goes through the D2 §2.3 mutation API on the owning document, and the
/// §7 inverse the editor hands back is replayed against that same document. An
/// orphan section would be uneditable, and any inverse taken from it would have
/// nothing to undo against.
WebworkSection sectionWith(List<Map<String, Object?>> appointments) {
  final document = WebworkDocument(rootId: idCal);
  final section = WebworkSection(
    id: idCal,
    headline: 'Team calendar',
    type: WebworkSectionType.calendar,
    content: {'appointments': appointments},
  );
  document.adoptSection(section);
  return section;
}

/// One plain timed event.
WebworkSection plainSection() => sectionWith([
      {
        'id': 'a1',
        'title': 'Standup',
        'start': '2026-07-22T09:00:00Z',
        'end': '2026-07-22T09:15:00Z',
      },
    ]);

/// A weekly series (§4.1 subset), four occurrences from 22 July.
WebworkSection weeklySection() => sectionWith([
      {
        'id': 'r1',
        'title': 'Weekly sync',
        'start': '2026-07-22T09:00:00Z',
        'end': '2026-07-22T10:00:00Z',
        'recurrence': 'FREQ=WEEKLY;COUNT=4',
      },
    ]);

/// A rule Webwork's §4.1 subset cannot express — `BYSETPOS` is outside it, so
/// the whole rule degrades (§4.3) rather than being partially honoured.
const outOfSubset = 'FREQ=MONTHLY;BYDAY=TU;BYSETPOS=2';

WebworkSection customRuleSection() => sectionWith([
      {
        'id': 'x1',
        'title': 'Board meeting',
        'start': '2026-07-14T09:00:00Z',
        'end': '2026-07-14T11:00:00Z',
        'recurrence': outOfSubset,
      },
    ]);

/// The four-week window the weekly fixtures are asserted over.
///
/// `occurrencesIn` is inclusive on both ends over *instants*, so a window that
/// ended at `utc(2026, 8, 12)` would end at midnight and drop that day's 09:00
/// occurrence — the last of a `COUNT=4` series. Naming the window once keeps
/// every count in these tests measured against the same span.
final windowFrom = DateTime.utc(2026, 7, 22);
final windowTo = DateTime.utc(2026, 8, 12, 23, 59, 59);

const _codec = WebworkCalendarCodec();

List<WebworkAppointment> stored(WebworkSection section) =>
    _codec.appointmentsFromSection(section);

WebworkAppointment storedById(WebworkSection section, String id) =>
    stored(section).firstWhere((a) => a.id == id);

/// The calendar mounted over [section] as the *live* object it writes back to.
///
/// The resolver returns the same instance the index was built from — a fresh
/// copy per call would make every assertion here read a section the editor
/// never touched.
Widget host(
  WebworkSection section, {
  bool readOnly = false,
  DateTime? focusedDay,
  VoidCallback? onChanged,
}) =>
    MaterialApp(
      home: Scaffold(
        body: WebworkCalendarView(
          index: WebworkEventIndex.build(sections: [section]),
          scope: testScope((ref) => ref.sectionId == section.id ? section : null),
          section: readOnly ? null : section,
          readOnly: readOnly,
          onChanged: onChanged,
          newAppointmentId: () => mintedId,
          initialFocusedDay: focusedDay ?? DateTime.utc(2026, 7, 22, 9),
        ),
      ),
    );

Finder rowMenu(String appointmentId, DateTime occurrenceStart) => find.byKey(
    ValueKey('occurrence-menu-'
        '${webworkCalendarEventKey(appointmentId, occurrenceStart).value}'));

/// Opens the row menu and picks [itemKey].
Future<void> pickMenu(
  WidgetTester tester,
  String appointmentId,
  DateTime occurrenceStart,
  String itemKey,
) async {
  await tester.tap(rowMenu(appointmentId, occurrenceStart));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey(itemKey)));
  await tester.pumpAndSettle();
}

/// Taps the widget keyed [key], scrolling it into view first.
///
/// The overlay is taller than the 800x600 test surface once the repeat control
/// is showing, so a control low in the form has to be scrolled to before it can
/// be tapped. Tapping it blind does **not** fail loudly: the hit lands on the
/// modal barrier and *dismisses the dialog*, so the assertion that follows
/// reports a value that was never written rather than a missed tap. Every
/// in-overlay interaction therefore goes through here.
///
/// The leading settle matters as much as the scroll. `ensureVisible` measures
/// the tree as it stands, so running it on the frame right after an `enterText`
/// scrolls to a stale offset and stops short of the target.
Future<void> tapIn(WidgetTester tester, String key) async {
  await tester.pumpAndSettle();
  final target = find.byKey(ValueKey(key));
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

/// Picks [label] from the dropdown keyed [dropdownKey].
///
/// The opened menu is routed in its own overlay entry and sized to the screen,
/// so its items need no scrolling of their own.
Future<void> pickDropdown(
  WidgetTester tester,
  String dropdownKey,
  String label,
) async {
  await tapIn(tester, dropdownKey);
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

/// Submits the overlay.
Future<void> save(WidgetTester tester) => tapIn(tester, 'appointment-save');

void main() {
  group('EDIT-1 make an event repeat (D9 §4.1 through the editor)', () {
    testWidgets('EDIT-1.1: a plain event becomes weekly without touching YAML',
        (tester) async {
      final section = plainSection();
      await tester.pumpWidget(host(section));
      await tester.pumpAndSettle();

      await pickMenu(tester, 'a1', DateTime.utc(2026, 7, 22, 9),
          'occurrence-edit-series');
      await pickDropdown(tester, 'recurrence-freq', 'Weekly');
      await save(tester);

      expect(storedById(section, 'a1').recurrence, 'FREQ=WEEKLY');
    });

    testWidgets('EDIT-1.2: interval, weekdays and COUNT reach the stored rule',
        (tester) async {
      final section = plainSection();
      await tester.pumpWidget(host(section));
      await tester.pumpAndSettle();

      await pickMenu(tester, 'a1', DateTime.utc(2026, 7, 22, 9),
          'occurrence-edit-series');
      await pickDropdown(tester, 'recurrence-freq', 'Weekly');
      await tester.enterText(
          find.byKey(const ValueKey('recurrence-interval')), '2');
      await tester.pumpAndSettle();
      await tapIn(tester, 'recurrence-weekday-MO');
      await tester.pumpAndSettle();
      await tapIn(tester, 'recurrence-weekday-WE');
      await tester.pumpAndSettle();
      await pickDropdown(tester, 'recurrence-end', 'After');
      await tester.enterText(find.byKey(const ValueKey('recurrence-count')), '6');
      await tester.pumpAndSettle();
      await save(tester);

      // Fixed part order (§2.3's determinism argument applied to the rule):
      // two ways of building the same rule must produce the same bytes.
      expect(storedById(section, 'a1').recurrence,
          'FREQ=WEEKLY;INTERVAL=2;COUNT=6;BYDAY=MO,WE');
    });

    testWidgets('EDIT-1.3: the emitted rule is one the expander reads back',
        (tester) async {
      final section = plainSection();
      await tester.pumpWidget(host(section));
      await tester.pumpAndSettle();

      await pickMenu(tester, 'a1', DateTime.utc(2026, 7, 22, 9),
          'occurrence-edit-series');
      await pickDropdown(tester, 'recurrence-freq', 'Weekly');
      await save(tester);

      // The round trip is the point: a control that emitted a rule `tryParse`
      // rejects would silently turn a repeating event into a §4.3 degraded
      // one — visible only as "it stopped repeating".
      final rule = storedById(section, 'a1').recurrenceRule;
      expect(rule, isNotNull);
      expect(rule!.freq, WebworkRecurrenceFreq.weekly);
      final occurrences =
          storedById(section, 'a1').occurrencesIn(windowFrom, windowTo);
      expect(occurrences, hasLength(4));
    });
  });

  group('EDIT-2 occurrence actions (D9 §4.4)', () {
    testWidgets('EDIT-2.1: cancelling one occurrence appends an EXDATE',
        (tester) async {
      final section = weeklySection();
      await tester.pumpWidget(host(section, focusedDay: DateTime.utc(2026, 7, 29, 9)));
      await tester.pumpAndSettle();

      await pickMenu(tester, 'r1', DateTime.utc(2026, 7, 29, 9),
          'occurrence-delete-one');

      final series = storedById(section, 'r1');
      expect(series.exceptions, [DateTime.utc(2026, 7, 29, 9)]);
      // The series itself is untouched — a cancellation is an exception to the
      // rule, not a rewrite of it.
      expect(series.recurrence, 'FREQ=WEEKLY;COUNT=4');
    });

    testWidgets('EDIT-2.2: the cancelled day loses its row, the others keep theirs',
        (tester) async {
      final section = weeklySection();
      await tester.pumpWidget(host(section, focusedDay: DateTime.utc(2026, 7, 29, 9)));
      await tester.pumpAndSettle();

      expect(find.byKey(webworkCalendarEventKey(
              'r1', DateTime.utc(2026, 7, 29, 9))),
          findsOneWidget);

      await pickMenu(tester, 'r1', DateTime.utc(2026, 7, 29, 9),
          'occurrence-delete-one');

      expect(find.byKey(webworkCalendarEventKey(
              'r1', DateTime.utc(2026, 7, 29, 9))),
          findsNothing);
      // COUNT is spent by the rule before exceptions are applied (RFC 5545),
      // so cancelling one of four leaves three — it does not pull a fifth in.
      expect(storedById(section, 'r1').occurrencesIn(windowFrom, windowTo),
          hasLength(3));
    });

    testWidgets('EDIT-2.3: editing one occurrence detaches it and excludes it',
        (tester) async {
      final section = weeklySection();
      await tester.pumpWidget(host(section, focusedDay: DateTime.utc(2026, 7, 29, 9)));
      await tester.pumpAndSettle();

      await pickMenu(
          tester, 'r1', DateTime.utc(2026, 7, 29, 9), 'occurrence-edit-one');
      // A detached occurrence does not recur, so the control is not offered.
      expect(find.byKey(const ValueKey('recurrence-editor')), findsNothing);
      await tester.enterText(
          find.byKey(const ValueKey('appointment-title')), 'Sync (moved)');
      await save(tester);

      expect(storedById(section, 'r1').exceptions,
          [DateTime.utc(2026, 7, 29, 9)]);
      final detached = storedById(section, mintedId);
      expect(detached.title, 'Sync (moved)');
      expect(detached.recurrence, isNull);
      expect(detached.start, DateTime.utc(2026, 7, 29, 9));
    });

    testWidgets('EDIT-2.4: deleting the series removes it entirely',
        (tester) async {
      final section = weeklySection();
      await tester.pumpWidget(host(section));
      await tester.pumpAndSettle();

      await pickMenu(tester, 'r1', DateTime.utc(2026, 7, 22, 9),
          'occurrence-delete-series');

      expect(stored(section), isEmpty);
    });

    testWidgets('EDIT-2.5: editing the series keeps its cancellations',
        (tester) async {
      final section = sectionWith([
        {
          'id': 'r1',
          'title': 'Weekly sync',
          'start': '2026-07-22T09:00:00Z',
          'end': '2026-07-22T10:00:00Z',
          'recurrence': 'FREQ=WEEKLY;COUNT=4',
          'exceptions': ['2026-07-29T09:00:00Z'],
        },
      ]);
      await tester.pumpWidget(host(section));
      await tester.pumpAndSettle();

      await pickMenu(tester, 'r1', DateTime.utc(2026, 7, 22, 9),
          'occurrence-edit-series');
      await tester.enterText(
          find.byKey(const ValueKey('appointment-title')), 'Team sync');
      await save(tester);

      final series = storedById(section, 'r1');
      expect(series.title, 'Team sync');
      // §4.4: re-anchoring a series does not un-cancel what was cancelled.
      expect(series.exceptions, [DateTime.utc(2026, 7, 29, 9)]);
    });

    testWidgets('EDIT-2.6: a non-recurring event offers no occurrence actions',
        (tester) async {
      final section = plainSection();
      await tester.pumpWidget(host(section));
      await tester.pumpAndSettle();

      await tester.tap(rowMenu('a1', DateTime.utc(2026, 7, 22, 9)));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('occurrence-edit-one')), findsNothing);
      expect(find.byKey(const ValueKey('occurrence-delete-one')), findsNothing);
      expect(find.byKey(const ValueKey('occurrence-edit-series')),
          findsOneWidget);
    });
  });

  group('EDIT-3 all-day conversion (D9 §2.2)', () {
    testWidgets('EDIT-3.1: flipping to all-day stores date-only bounds',
        (tester) async {
      final section = plainSection();
      await tester.pumpWidget(host(section));
      await tester.pumpAndSettle();

      await pickMenu(tester, 'a1', DateTime.utc(2026, 7, 22, 9),
          'occurrence-edit-series');
      await tapIn(tester, 'appointment-allday');
      await tester.pumpAndSettle();
      await save(tester);

      final a = storedById(section, 'a1');
      expect(a.allDay, isTrue);
      expect(a.start, DateTime.utc(2026, 7, 22));
      expect(a.end, DateTime.utc(2026, 7, 22));
      expect(section.content['appointments'], [
        {
          'id': 'a1',
          'title': 'Standup',
          'start': '2026-07-22',
          'end': '2026-07-22',
          'allDay': true,
        },
      ]);
    });

    testWidgets('EDIT-3.2: the time fields appear and disappear with the form',
        (tester) async {
      final section = plainSection();
      await tester.pumpWidget(host(section));
      await tester.pumpAndSettle();

      await pickMenu(tester, 'a1', DateTime.utc(2026, 7, 22, 9),
          'occurrence-edit-series');
      expect(find.byKey(const ValueKey('appointment-start-time')),
          findsOneWidget);

      await tapIn(tester, 'appointment-allday');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('appointment-start-time')), findsNothing);
      expect(find.byKey(const ValueKey('appointment-end-time')), findsNothing);
      expect(find.byKey(const ValueKey('appointment-start-date')),
          findsOneWidget);
    });

    testWidgets('EDIT-3.3: flipping back to timed restores a working day',
        (tester) async {
      final section = sectionWith([
        {
          'id': 'd1',
          'title': 'Company holiday',
          'start': '2026-07-22',
          'end': '2026-07-23',
          'allDay': true,
        },
      ]);
      await tester.pumpWidget(host(section));
      await tester.pumpAndSettle();

      await pickMenu(
          tester, 'd1', DateTime.utc(2026, 7, 22), 'occurrence-edit-series');
      await tapIn(tester, 'appointment-allday');
      await tester.pumpAndSettle();
      await save(tester);

      final a = storedById(section, 'd1');
      expect(a.allDay, isFalse);
      // The last *included* day keeps its place: 09:00 on the 22nd through
      // 17:00 on the 23rd, not a midnight that would drop a day — and they
      // are the device's nine and five, which is the clock the editor shows.
      expect(a.start, DateTime(2026, 7, 22, 9).toUtc());
      expect(a.end, DateTime(2026, 7, 23, 17).toUtc());
    });

    testWidgets('EDIT-3.4: an end before the start is refused', (tester) async {
      final section = plainSection();
      await tester.pumpWidget(host(section));
      await tester.pumpAndSettle();

      await pickMenu(tester, 'a1', DateTime.utc(2026, 7, 22, 9),
          'occurrence-edit-series');
      await tester.enterText(
          find.byKey(const ValueKey('appointment-end-date')), '2026-07-21');
      await tester.pumpAndSettle();
      await tapIn(tester, 'appointment-save');
      await tester.pumpAndSettle();

      // The dialog is still up and the section untouched.
      expect(find.byKey(const ValueKey('appointment-editor')), findsOneWidget);
      expect(storedById(section, 'a1').end, DateTime.utc(2026, 7, 22, 9, 15));
    });
  });

  group('EDIT-4 degrade, never delete (D9 §4.3)', () {
    testWidgets('EDIT-4.1: an out-of-subset rule renders read-only with a badge',
        (tester) async {
      final section = customRuleSection();
      await tester
          .pumpWidget(host(section, focusedDay: DateTime.utc(2026, 7, 14, 9)));
      await tester.pumpAndSettle();

      await pickMenu(tester, 'x1', DateTime.utc(2026, 7, 14, 9),
          'occurrence-edit-series');

      expect(find.byKey(const ValueKey('recurrence-custom')), findsOneWidget);
      expect(find.byKey(const ValueKey('recurrence-editor')), findsNothing);
      expect(find.byKey(const ValueKey('recurrence-freq')), findsNothing);
      expect(find.text(outOfSubset), findsOneWidget);
    });

    testWidgets('EDIT-4.2: an unrelated edit leaves the rule byte-identical',
        (tester) async {
      final section = customRuleSection();
      final before =
          (section.content['appointments']! as List).first as Map<String, Object?>;
      expect(before['recurrence'], outOfSubset);

      await tester
          .pumpWidget(host(section, focusedDay: DateTime.utc(2026, 7, 14, 9)));
      await tester.pumpAndSettle();

      await pickMenu(tester, 'x1', DateTime.utc(2026, 7, 14, 9),
          'occurrence-edit-series');
      await tester.enterText(
          find.byKey(const ValueKey('appointment-title')), 'Supervisory board');
      await save(tester);

      final after =
          (section.content['appointments']! as List).first as Map<String, Object?>;
      expect(after['title'], 'Supervisory board');
      // Not "an equivalent rule" — the same string. A rewrite into the nearest
      // supported rule would silently drop BYSETPOS on an unrelated edit.
      expect(after['recurrence'], outOfSubset);
    });

    testWidgets('EDIT-4.3: a degraded series still offers occurrence actions',
        (tester) async {
      final section = customRuleSection();
      await tester
          .pumpWidget(host(section, focusedDay: DateTime.utc(2026, 7, 14, 9)));
      await tester.pumpAndSettle();

      // §4.3 renders the base occurrence only, and that occurrence is as
      // cancellable as any other: an unreadable rule is not an unusable event.
      await pickMenu(tester, 'x1', DateTime.utc(2026, 7, 14, 9),
          'occurrence-delete-one');

      expect(storedById(section, 'x1').exceptions,
          [DateTime.utc(2026, 7, 14, 9)]);
      expect(storedById(section, 'x1').recurrence, outOfSubset);
    });
  });

  group('EDIT-5 the editing seam', () {
    testWidgets('EDIT-5.1: creating an appointment writes it into the section',
        (tester) async {
      final section = sectionWith(const []);
      await tester.pumpWidget(host(section));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('calendar-add')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('appointment-title')), 'Kickoff');
      await tester.enterText(
          find.byKey(const ValueKey('appointment-location')), 'Room 2');
      await save(tester);

      final created = storedById(section, mintedId);
      expect(created.title, 'Kickoff');
      expect(created.location, 'Room 2');
      // D9 §3.2: "tap an empty day" means 09:00 **where the user is**, so the
      // stored instant is that local hour in UTC. Asserted relative to the
      // running zone rather than as a literal, which is what makes the
      // assertion true in every zone instead of only in the one it was written
      // in — the blind spot §3.2 exists to name.
      expect(created.start, DateTime(2026, 7, 22, 9).toUtc());
      expect(created.end, DateTime(2026, 7, 22, 10).toUtc());
    });

    testWidgets('EDIT-5.2: every write is one undo entry that restores the body',
        (tester) async {
      final section = weeklySection();
      final before = Map<String, Object?>.of(section.content);
      var changes = 0;
      // The editor hands no inverse out (woneprpc8): the write goes through the
      // §2.3 API, so the document's own recorder is where it lands and where a
      // test that means "the user can undo this" has to look.
      final stack = WebworkUndoStack(section.document!);
      addTearDown(stack.dispose);
      await tester.pumpWidget(host(section, onChanged: () => changes++));
      await tester.pumpAndSettle();

      await pickMenu(tester, 'r1', DateTime.utc(2026, 7, 22, 9),
          'occurrence-delete-one');

      expect(stack.undoCount, 1);
      expect(changes, 1);
      expect(section.content, isNot(before));
      await stack.undo();
      expect(section.content, before);
    });

    testWidgets('EDIT-5.3: readOnly offers no editing affordance at all',
        (tester) async {
      final section = weeklySection();
      await tester.pumpWidget(host(section, readOnly: true));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('calendar-add')), findsNothing);
      expect(rowMenu('r1', DateTime.utc(2026, 7, 22, 9)), findsNothing);
      // The event itself still renders and still opens (CAL-3.1's contract).
      expect(
          find.byKey(
              webworkCalendarEventKey('r1', DateTime.utc(2026, 7, 22, 9))),
          findsOneWidget);
    });

    testWidgets('EDIT-5.4: a clearable field comes back absent, not empty',
        (tester) async {
      final section = sectionWith([
        {
          'id': 'a1',
          'title': 'Standup',
          'start': '2026-07-22T09:00:00Z',
          'end': '2026-07-22T09:15:00Z',
          'location': 'Room 1',
        },
      ]);
      await tester.pumpWidget(host(section));
      await tester.pumpAndSettle();

      await pickMenu(tester, 'a1', DateTime.utc(2026, 7, 22, 9),
          'occurrence-edit-series');
      await tester.enterText(
          find.byKey(const ValueKey('appointment-location')), '');
      await save(tester);

      // §2.3 omits empty optional fields; an emitted `location: ''` would be a
      // byte difference with no meaning behind it.
      final map =
          (section.content['appointments']! as List).first as Map<String, Object?>;
      expect(map.containsKey('location'), isFalse);
    });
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
                Text(item.title),
            ],
          ),
        )
        ..fallback = (context, data) =>
            Text('[body: ${data.section.type.name} @${data.depth}]'),
      resolver: resolver,
    );
