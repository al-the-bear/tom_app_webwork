/// woneprpc7 — the D9 §6.2 iCalendar **export**, end to end through the shell.
///
/// The capability has been complete since woneprpb2: `WebworkICalendarCodec`
/// encodes, `WebworkEventIndex` aggregates, and both are round-trip tested. The
/// gap was that a user could not reach any of it. So these tests are about the
/// action and its one decision — how much to write — and about the property
/// that decision exists to protect: the narrow scope round-trips, the wide one
/// deliberately does not.
///
/// There is no review step to test, and that absence is asserted rather than
/// assumed: `encode` is a lossless writer of our own model, so a dialog here
/// would say nothing. A modal that always says "yes" is how a user learns to
/// dismiss the import's report unread.
library;

import 'package:tom_core_calendar/tom_core_calendar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = '00000000-0000-4000-8000-000000000001';
const _idCalendar = '00000000-0000-4000-8000-000000000002';
const _idText = '00000000-0000-4000-8000-000000000003';
const _locator = '/docs/a.webwork';

/// Three appointments that between them exercise everything the codec has to
/// carry: a plain timed one, a recurring one with an exception, and an all-day
/// one whose wire `DTEND` is exclusive.
List<CalendarAppointment> _stored() => [
      CalendarAppointment(
        id: 'standup@example.com',
        title: 'Standup',
        start: DateTime.utc(2026, 6, 10, 9),
        end: DateTime.utc(2026, 6, 10, 10),
        location: 'Room 3',
        description: 'Daily',
      ),
      CalendarAppointment(
        id: 'weekly@example.com',
        title: 'Weekly sync',
        start: DateTime.utc(2026, 7, 22, 9),
        end: DateTime.utc(2026, 7, 22, 10),
        recurrence: 'FREQ=WEEKLY;COUNT=4',
        exceptions: [DateTime.utc(2026, 7, 29, 9)],
      ),
      CalendarAppointment(
        id: 'offsite@example.com',
        title: 'Offsite',
        start: DateTime.utc(2026, 8, 3),
        end: DateTime.utc(2026, 8, 4),
        allDay: true,
      ),
    ];

/// The §6.1 sidecar appointment — anchored on a *text* section, which is what
/// makes the aggregate scope a different answer rather than a longer one.
final _sidecar = CalendarAppointment(
  id: 'review@example.com',
  title: 'Chapter review',
  start: DateTime.utc(2026, 6, 11, 14),
  end: DateTime.utc(2026, 6, 11, 15),
);

final class _MemoryStore extends WebworkAnnotationStoreBase {
  _MemoryStore(this.scope);

  @override
  final WebworkAnnotationScope scope;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}

/// Records what the host was handed, so a test can assert on the file itself
/// rather than on a dialog's claim about it.
class _ExportActions implements WebworkShellActions {
  final bool canWrite;
  String? fileName;
  String? ics;
  int saves = 0;

  _ExportActions({this.canWrite = true});

  @override
  Future<void> exportICalendar(BuildContext context) => runWebworkICalendarExport(
        context,
        saveFile: !canWrite
            ? null
            : (name, contents) async {
                saves++;
                fileName = name;
                ics = contents;
                return '/tmp/$name';
              },
      );

  @override
  Future<void> importICalendar(BuildContext context) async {}

  @override
  Future<void> newDocument(BuildContext context) async {}

  @override
  Future<void> openDocument(BuildContext context) async {}

  @override
  Future<void> saveDocumentAs(BuildContext context, {String? locator}) async {}

  @override
  Future<void> printSection(BuildContext context, {String? sectionId}) async {}

  @override
  Future<void> copyWithFormatting(
    BuildContext context, {
    String? sectionId,
  }) async {}
}

WebworkDocument _doc() {
  final d = WebworkDocument.of(rootId: _idRoot, sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [
        const WebworkChild(ref: WebworkRef(sectionId: _idCalendar)),
        const WebworkChild(ref: WebworkRef(sectionId: _idText)),
      ],
    ),
  ]);
  final calendar = WebworkSection(
    id: _idCalendar,
    headline: 'Team calendar',
    type: WebworkSectionType.calendar,
  );
  d.attachSection(calendar);
  d.attachSection(WebworkSection(
    id: _idText,
    headline: 'Chapter 1',
    type: WebworkSectionType.text,
  ));
  const WebworkCalendarCodec().storeAppointmentsInSection(calendar, _stored());
  return d;
}

({WebworkAppState app, _ExportActions actions}) _buildState({
  bool canWrite = true,
  bool annotations = true,
}) {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final actions = _ExportActions(canWrite: canWrite);
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    actions: actions,
    annotations: !annotations
        ? null
        : WebworkAnnotationController(
            settings: WebworkCollaborationSettings(),
            createStore: (scope, backend, form) =>
                WebworkAnnotationStoreResult(_MemoryStore(scope)),
          ),
  );
  return (app: app, actions: actions);
}

Widget _host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

Future<({WebworkAppState app, _ExportActions actions})> openCalendar(
  WidgetTester tester, {
  bool canWrite = true,
  bool annotations = true,
  bool withSidecar = false,
}) async {
  final built = _buildState(canWrite: canWrite, annotations: annotations);
  addTearDown(built.app.dispose);
  await tester.pumpWidget(_host(built.app));
  built.app.workspace
      .openDocument(WebworkOpenDocument(locator: _locator, document: _doc()));
  built.app.workspace.openSection(locator: _locator, sectionId: _idCalendar);
  await tester.pumpAndSettle();
  if (withSidecar) {
    await built.app.annotationsFor(_locator)!.addAppointment(_idText, _sidecar);
    await tester.pumpAndSettle();
  }
  return built;
}

/// Taps Export and chooses [scope], leaving the file in the actions fake.
Future<void> exportWith(
  WidgetTester tester,
  WebworkICalExportScope scope,
) async {
  // The bar scrolls, and this button sits after the formatting group.
  await tester.ensureVisible(find.byKey(const Key('webwork-action-export-ical')));
  await tester.pump();
  await tester.tap(find.byKey(const Key('webwork-action-export-ical')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('webwork-ical-export-scope-${scope.name}')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('webwork-ical-export-confirm')));
  await tester.pumpAndSettle();
}

/// Titles in [ics], for the one assertion that is about content rather than
/// membership.
List<String> summariesIn(String ics) => [
      for (final e in const WebworkICalendarCodec().decode(ics).events)
        e.appointment.title,
    ];

List<String> uidsIn(String ics) => [
      for (final e in const WebworkICalendarCodec().decode(ics).events)
        e.appointment.id,
    ];

void main() {
  testWidgets('the export button appears for a calendar section', (t) async {
    await openCalendar(t);

    expect(find.byKey(const Key('webwork-action-export-ical')), findsOneWidget);
  });

  testWidgets('and not for a section that holds no appointments', (t) async {
    final built = await openCalendar(t);
    built.app.workspace.openSection(locator: _locator, sectionId: _idText);
    await t.pumpAndSettle();

    expect(
      find.byKey(const Key('webwork-action-export-ical')),
      findsNothing,
      reason: 'exporting a text section as a calendar is not a thing a user '
          'can mean — the button follows the same appear-with-calendar rule as '
          'import rather than sitting permanently disabled',
    );
  });

  testWidgets('the section scope writes exactly that section\'s appointments',
      (t) async {
    final built = await openCalendar(t, withSidecar: true);

    await exportWith(t, WebworkICalExportScope.section);

    expect(built.actions.saves, 1);
    expect(uidsIn(built.actions.ics!)..sort(), [
      'offsite@example.com',
      'standup@example.com',
      'weekly@example.com',
    ], reason: 'the sidecar appointment is on the calendar but not in this '
        'body, and this scope is about the body');
  });

  testWidgets(
      'WONEPRPC96-11: an edit reaches the aggregate export with nothing '
      'rebuilt [0922]', (t) async {
    // The aggregate scope reads the shell's **converged** index rather than
    // building one, which removes a second place deciding what that scope is.
    //
    // **This does not discriminate between the two, and the mutation run is
    // what established that.** Pointing the export back at a fresh build left
    // this green — necessarily, because a fresh build is *correct*; the two
    // differ only when convergence is broken, which is the thing the core
    // suite tests directly. What this does assert is worth having anyway: the
    // aggregate export is current after an edit, whichever index it came
    // from.
    final built = await openCalendar(t);
    final document = built.app.workspace.documents[_locator]!;
    final calendar = document.sections[_idCalendar]!;

    final renamed = const WebworkCalendarCodec()
        .appointmentsFromSection(calendar);
    for (final a in renamed) {
      if (a.id == 'standup@example.com') a.title = 'Renamed';
    }
    const WebworkCalendarCodec()
        .storeAppointmentsInSection(calendar, renamed, label: 'Rename');
    await t.pumpAndSettle();

    await exportWith(t, WebworkICalExportScope.aggregate);

    expect(summariesIn(built.actions.ics!), contains('Renamed'));
    expect(summariesIn(built.actions.ics!), isNot(contains('Daily standup')),
        reason: 'the pre-edit title is what a stale index would export');
  });

  testWidgets('the aggregate scope includes the sidecar appointments',
      (t) async {
    final built = await openCalendar(t, withSidecar: true);

    await exportWith(t, WebworkICalExportScope.aggregate);

    expect(uidsIn(built.actions.ics!), contains('review@example.com'),
        reason: '§6.1 appointments are part of what the user sees on this '
            'calendar, which is what this scope exports');
  });

  testWidgets('and anchors each on the section it belongs to', (t) async {
    final built = await openCalendar(t, withSidecar: true);

    await exportWith(t, WebworkICalExportScope.aggregate);

    final decoded = const WebworkICalendarCodec().decode(built.actions.ics!);
    final anchors = {
      for (final e in decoded.events) e.appointment.id: e.anchor,
    };
    expect(anchors['review@example.com'], _idText,
        reason: 'the sidecar appointment is anchored on the text section, and '
            'X-WEBWORK-SECTION is how that survives the file');
    expect(anchors['standup@example.com'], _idCalendar);
  });

  testWidgets('re-importing the section scope is a fixed point', (t) async {
    final built = await openCalendar(t);
    await exportWith(t, WebworkICalExportScope.section);

    final decoded = const WebworkICalendarCodec().decode(built.actions.ics!);
    expect(decoded.warnings, isEmpty,
        reason: 'the file is our own writer\'s output, so there is nothing to '
            'reinterpret — a warning here would mean the two halves of the '
            'codec disagree');

    final section =
        built.app.workspace.documents[_locator]!.sections[_idCalendar]!;
    final plan = WebworkICalImportPlan.compute(import: decoded, target: section);
    expect(plan.added, isEmpty,
        reason: 'every UID in the file is already in the section');
    expect(plan.updated, hasLength(3));

    final before = Map<String, Object?>.from(section.content);
    plan.applyTo(section);
    expect(section.content, equals(before),
        reason: 'export then import is the identity on this scope — the '
            'appointments, their recurrence, their exceptions and the all-day '
            'DTEND convention all survive the round trip unchanged');
  });

  testWidgets('cancelling the scope dialog writes nothing', (t) async {
    final built = await openCalendar(t);

    // The bar scrolls, and this button sits after the formatting group.
    await t.ensureVisible(find.byKey(const Key('webwork-action-export-ical')));
    await t.pump();
    await t.tap(find.byKey(const Key('webwork-action-export-ical')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('webwork-ical-export-cancel')));
    await t.pumpAndSettle();

    expect(built.actions.saves, 0);
    expect(built.actions.ics, isNull);
  });

  testWidgets('the scope choice is offered before anything is written',
      (t) async {
    final built = await openCalendar(t);

    // The bar scrolls, and this button sits after the formatting group.
    await t.ensureVisible(find.byKey(const Key('webwork-action-export-ical')));
    await t.pump();
    await t.tap(find.byKey(const Key('webwork-action-export-ical')));
    await t.pumpAndSettle();

    // The scopes a calendar is offered, not every scope there is: the task
    // scope belongs to a task list (woneprpd6).
    final offered = webworkICalExportScopesFor(
        built.app.workspace.documents[_locator]!.sections[_idCalendar]!);
    expect(offered, hasLength(3));
    for (final scope in offered) {
      expect(find.text(webworkICalExportScopeLabel(scope)), findsOneWidget);
    }
    expect(built.actions.saves, 0,
        reason: '"export this calendar" is ambiguous until asked, so nothing '
            'may be encoded before the answer');
  });

  testWidgets('the file is named after the section, and the scope is visible '
      'in the name', (t) async {
    final built = await openCalendar(t);

    await exportWith(t, WebworkICalExportScope.section);
    expect(built.actions.fileName, 'Team-calendar.ics');

    await exportWith(t, WebworkICalExportScope.aggregate);
    expect(built.actions.fileName, 'Team-calendar-all.ics',
        reason: 'two exports of one calendar differ in what they contain, so '
            'they must differ in what they are called');
  });

  testWidgets('a build that cannot write files says so', (t) async {
    final built = await openCalendar(t, canWrite: false);

    // The bar scrolls, and this button sits after the formatting group.
    await t.ensureVisible(find.byKey(const Key('webwork-action-export-ical')));
    await t.pump();
    await t.tap(find.byKey(const Key('webwork-action-export-ical')));
    await t.pumpAndSettle();

    expect(find.byKey(const Key('webwork-ical-export-notice')), findsOneWidget);
    expect(find.text('Cannot write files'), findsOneWidget,
        reason: 'an action that appears and then does nothing is worse than '
            'one that explains itself');
    expect(find.byKey(const Key('webwork-ical-export')), findsNothing,
        reason: 'and it is refused in front of the scope dialog, not after the '
            'user has answered it');
    expect(built.actions.saves, 0);
  });

  testWidgets('a successful export confirms without demanding a click',
      (t) async {
    await openCalendar(t);

    await exportWith(t, WebworkICalExportScope.section);

    expect(find.byKey(const Key('webwork-ical-export-done')), findsOneWidget);
    expect(find.textContaining('3 appointments exported'), findsOneWidget);
    expect(
      find.byKey(const Key('webwork-ical-export-notice')),
      findsNothing,
      reason: 'the two refusals are dialogs because they are failures the user '
          'must act on; a confirmation of something that already worked is a '
          'snack bar, or a second export costs two extra taps',
    );
  });

  testWidgets('the bytes are a VCALENDAR a third-party client can read',
      (t) async {
    // "A third-party client opens it" is not runnable here, so it is discharged
    // as the structural conditions RFC 5545 §3.4/§3.6.1 make an interoperating
    // reader depend on. The codec's field-level conformance is already pinned
    // by `woneprp1_icalendar_conformance_test.dart`; what is checked here is
    // that the *flow* hands the host those bytes rather than something it
    // reshaped on the way.
    final built = await openCalendar(t);
    await exportWith(t, WebworkICalExportScope.section);
    final ics = built.actions.ics!;

    expect(ics.startsWith('BEGIN:VCALENDAR\r\n'), isTrue);
    expect(ics.endsWith('END:VCALENDAR\r\n'), isTrue);
    expect(ics.replaceAll('\r\n', ''), isNot(contains('\n')),
        reason: 'RFC 5545 §3.1 lines end CRLF — a bare LF is the single most '
            'common reason a client rejects a file outright');

    final lines = ics.split('\r\n')..removeLast();
    expect(lines, contains('VERSION:2.0'));
    expect(lines.any((l) => l.startsWith('PRODID:')), isTrue);
    expect(lines.where((l) => l == 'BEGIN:VEVENT').length, 3);
    expect(lines.where((l) => l == 'END:VEVENT').length, 3);
    for (final line in lines) {
      expect(line.length, lessThanOrEqualTo(75),
          reason: '§3.1 folds at 75 octets, and a reader that trusts the '
              'limit truncates past it');
    }

    // Every component carries what §3.6.1 makes mandatory.
    var inEvent = false;
    var seen = <String>{};
    for (final line in lines) {
      if (line == 'BEGIN:VEVENT') {
        inEvent = true;
        seen = {};
      } else if (line == 'END:VEVENT') {
        expect(seen, containsAll(<String>['UID', 'DTSTAMP', 'DTSTART']));
        inEvent = false;
      } else if (inEvent) {
        seen.add(line.split(RegExp('[;:]')).first);
      }
    }
  });

  testWidgets('and its DTSTAMP is when it was written, not the epoch',
      (t) async {
    final built = await openCalendar(t);
    await exportWith(t, WebworkICalExportScope.section);

    final stamps = [
      for (final line in built.actions.ics!.split('\r\n'))
        if (line.startsWith('DTSTAMP:')) line,
    ];
    expect(stamps, hasLength(3));
    expect(stamps.toSet().single, isNot('DTSTAMP:19700101T000000Z'),
        reason: 'the codec defaults to the epoch so test output is comparable; '
            'a file handed to a real client claiming 1970 sorts wrong '
            'everywhere it is opened');
  });

  testWidgets('a workspace with no collaboration store still exports the '
      'aggregate', (t) async {
    final built = await openCalendar(t, annotations: false);

    await exportWith(t, WebworkICalExportScope.aggregate);

    expect(uidsIn(built.actions.ics!)..sort(), [
      'offsite@example.com',
      'standup@example.com',
      'weekly@example.com',
    ], reason: 'a local-only workspace has no sidecar, which makes the two '
        'scopes agree — not the aggregate unavailable');
  });
}
