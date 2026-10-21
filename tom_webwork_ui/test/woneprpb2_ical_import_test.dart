/// woneprpb2 — the iCalendar import flow, end to end through the shell.
///
/// D9 §6.2 requires the warnings report to be shown to the user *before* the
/// import is applied. That is a claim about ordering, and ordering is only
/// testable if the write is observable — so every test here asserts against the
/// target section's stored appointments, not against what a dialog said.
///
/// The plan's own arithmetic (which UID is new, which replaces, how warnings
/// group) is settled in `tom_webwork_core`'s `woneprpb2_ical_import_test.dart`
/// without a Flutter binding. What is left for a widget test is exactly the
/// part that needs one: that the button exists where a calendar section is
/// open, that the review dialog renders all three warning classes, that
/// cancelling writes nothing, and that applying is one reversible step.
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
const _locator = 'a.webwork';

/// The same foreign export the core test uses: a `TZID=` event (assumedUtc), an
/// `ORGANIZER` the codec does not model (droppedProperty), and a `VEVENT` with
/// neither `DTSTART` nor `SUMMARY` (skippedComponent).
const _foreignIcs = 'BEGIN:VCALENDAR\r\n'
    'VERSION:2.0\r\n'
    'PRODID:-//Foreign//App//EN\r\n'
    'BEGIN:VEVENT\r\n'
    'UID:standup@example.com\r\n'
    'DTSTART;TZID=America/New_York:20260610T090000\r\n'
    'DTEND;TZID=America/New_York:20260610T100000\r\n'
    'SUMMARY:Standup\r\n'
    'ORGANIZER;CN=Alice:mailto:alice@example.com\r\n'
    'END:VEVENT\r\n'
    'BEGIN:VEVENT\r\n'
    'UID:broken@example.com\r\n'
    'DESCRIPTION:neither DTSTART nor SUMMARY\r\n'
    'END:VEVENT\r\n'
    'END:VCALENDAR\r\n';

/// Drives the real flow with a stubbed picker.
///
/// It keeps no inverse. The flow returns none: the import writes through the
/// D2 §2.3 mutation API, so the shell's `WebworkUndoStack` records it like any
/// other edit, and a second handle on the same reversal would be the thing
/// nobody wires up.
class _ImportActions implements WebworkShellActions {
  final String ics;
  int runs = 0;

  _ImportActions(this.ics);

  @override
  Future<void> importICalendar(BuildContext context) async {
    runs++;
    await runWebworkICalendarImport(context, pickFile: () async => ics);
  }

  @override
  Future<void> exportICalendar(BuildContext context) async {}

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

WebworkAppState buildState(WebworkShellActions actions) {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    actions: actions,
  );
}

WebworkDocument doc() {
  final d = WebworkDocument.of(rootId: _idRoot, sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [const WebworkChild(ref: WebworkRef(sectionId: _idCalendar))],
    ),
    WebworkSection(
      id: _idCalendar,
      headline: 'Team calendar',
      type: WebworkSectionType.calendar,
    ),
  ]);
  return d;
}

Widget host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

/// Opens the document and reveals the calendar section — the state every test
/// starts from, because the import button is a calendar-section affordance.
Future<WebworkAppState> openCalendar(
  WidgetTester tester,
  WebworkShellActions actions,
) async {
  final state = buildState(actions);
  addTearDown(state.dispose);
  await tester.pumpWidget(host(state));
  state.workspace.openDocument(
      WebworkOpenDocument(locator: _locator, document: doc()));
  state.workspace.openSection(locator: _locator, sectionId: _idCalendar);
  await tester.pumpAndSettle();
  return state;
}

List<CalendarAppointment> storedIn(WebworkAppState state) =>
    const WebworkCalendarCodec().appointmentsFromSection(
        state.workspace.documents[_locator]!.sections[_idCalendar]!);

/// Walks the flow as far as the review dialog: tap import, choose the file.
Future<void> reachReview(WidgetTester tester) async {
  // The bar scrolls, and this button sits after the formatting group.
  await tester.ensureVisible(find.byKey(const Key('webwork-action-import-ical')));
  await tester.pump();
  await tester.tap(find.byKey(const Key('webwork-action-import-ical')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('webwork-ical-source-file')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the import button appears for a calendar section', (t) async {
    await openCalendar(t, _ImportActions(_foreignIcs));

    expect(find.byKey(const Key('webwork-action-import-ical')), findsOneWidget);
  });

  testWidgets('and not for a section that cannot hold appointments',
      (t) async {
    final state = await openCalendar(t, _ImportActions(_foreignIcs));
    state.workspace.openSection(locator: _locator, sectionId: _idRoot);
    await t.pumpAndSettle();

    expect(
      find.byKey(const Key('webwork-action-import-ical')),
      findsNothing,
      reason: 'importing appointments into a container is not a thing a user '
          'can mean; a permanently disabled button says less than no button',
    );
  });

  testWidgets('the review lists all three warning classes before any write',
      (t) async {
    final state = await openCalendar(t, _ImportActions(_foreignIcs));
    await reachReview(t);

    expect(find.byKey(const Key('webwork-ical-review')), findsOneWidget);
    for (final kind in const [
      ICalendarWarningKind.assumedUtc,
      ICalendarWarningKind.droppedProperty,
      ICalendarWarningKind.skippedComponent,
    ]) {
      expect(find.text(webworkICalWarningKindLabel(kind)), findsOneWidget,
          reason: 'D9 §6.2 groups the report by kind — a missing group is the '
              'silence woneprpb2 exists to remove');
    }
    expect(find.textContaining('broken@example.com'), findsWidgets,
        reason: '§6.2 lists the offending component, not just a count');

    expect(storedIn(state), isEmpty,
        reason: 'the report is shown BEFORE the import is applied — the '
            'ordering is the requirement, so nothing may be written yet');
  });

  testWidgets('cancelling writes nothing and leaves the document clean',
      (t) async {
    final actions = _ImportActions(_foreignIcs);
    final state = await openCalendar(t, actions);
    await reachReview(t);

    await t.tap(find.byKey(const Key('webwork-ical-review-cancel')));
    await t.pumpAndSettle();

    expect(storedIn(state), isEmpty);
    expect(state.workspace.isDirty(_locator), isFalse);
    expect(state.undoFor(_locator)!.undoCount, 0,
        reason: 'a cancelled import writes nothing, so it leaves no undo entry '
            '— the stack is the only place that answer now lives');
  });

  testWidgets('applying writes the appointments and marks the document dirty',
      (t) async {
    final state = await openCalendar(t, _ImportActions(_foreignIcs));
    await reachReview(t);

    await t.tap(find.byKey(const Key('webwork-ical-review-apply')));
    await t.pumpAndSettle();

    expect(storedIn(state).map((a) => a.id), ['standup@example.com']);
    expect(storedIn(state).single.start, DateTime.utc(2026, 6, 10, 9),
        reason: 'the TZID wall-clock is taken as UTC (D9 §3.4) — the point of '
            'the warning is that the user was told');
    expect(state.workspace.isDirty(_locator), isTrue);
  });

  testWidgets('applying is one undo entry, and the stack reverses it',
      (t) async {
    final actions = _ImportActions(_foreignIcs);
    final state = await openCalendar(t, actions);
    final before = Map<String, Object?>.from(
        state.workspace.documents[_locator]!.sections[_idCalendar]!.content);
    await reachReview(t);

    await t.tap(find.byKey(const Key('webwork-ical-review-apply')));
    await t.pumpAndSettle();

    // Through the stack, not through a handle the flow hands back. D9 §6.2
    // requires the import to be "included in the operation's undo group", and
    // the only thing that can show it is the group — a returned inverse proves
    // the operation is reversible in principle, which is the half that was
    // already true while the user had no way to reach it.
    final stack = state.undoFor(_locator)!;
    expect(stack.undoCount, 1,
        reason: 'one content replacement, so the whole import is one entry');

    await state.undo(_locator);

    expect(storedIn(state), isEmpty);
    expect(
      state.workspace.documents[_locator]!.sections[_idCalendar]!.content,
      equals(before),
      reason: 'the entry the stack held restores the previous body exactly',
    );

    // And it is reversible in both directions, which is what makes it an entry
    // rather than a one-way escape hatch.
    await state.redo(_locator);
    expect(storedIn(state).map((a) => a.id), ['standup@example.com']);
  });

  testWidgets('the icon-bar Undo button is live after an import, and reverses it',
      (t) async {
    // D9 §6.2's clause is that the import is "included in the operation's undo
    // group"; the test above proves the entry exists. This one proves the user
    // can reach it, which is the half a returned inverse never gave them: the
    // button is `onPressed: null` unless `canUndo`, so a live button IS the
    // assertion that the history is not empty.
    final state = await openCalendar(t, _ImportActions(_foreignIcs));
    final before = Map<String, Object?>.from(
        state.workspace.documents[_locator]!.sections[_idCalendar]!.content);

    final undoButton = find.byKey(const Key('webwork-action-undo'));
    expect(t.widget<IconButton>(undoButton).onPressed, isNull,
        reason: 'nothing has been edited yet');

    await reachReview(t);
    await t.tap(find.byKey(const Key('webwork-ical-review-apply')));
    await t.pumpAndSettle();

    expect(t.widget<IconButton>(undoButton).onPressed, isNotNull,
        reason: 'the import put an entry on this document history, so the '
            'affordance that reverses it must be enabled');

    // The import scrolled the bar to its own button; bring this one back.
    await t.ensureVisible(undoButton);
    await t.pump();
    await t.tap(undoButton);
    await t.pumpAndSettle();

    expect(storedIn(state), isEmpty);
    expect(
      state.workspace.documents[_locator]!.sections[_idCalendar]!.content,
      equals(before),
      reason: 'pressing Undo in the running shell restores the pre-import body',
    );
  });

  testWidgets('pasted text is a first-class source, not just a file',
      (t) async {
    final state = await openCalendar(t, _ImportActions(_foreignIcs));

    // The bar scrolls, and this button sits after the formatting group.
    await t.ensureVisible(find.byKey(const Key('webwork-action-import-ical')));
    await t.pump();
    await t.tap(find.byKey(const Key('webwork-action-import-ical')));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const Key('webwork-ical-source-text')), _foreignIcs);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('webwork-ical-source-continue')));
    await t.pumpAndSettle();

    expect(find.byKey(const Key('webwork-ical-review')), findsOneWidget);
    await t.tap(find.byKey(const Key('webwork-ical-review-apply')));
    await t.pumpAndSettle();

    expect(storedIn(state).map((a) => a.id), ['standup@example.com']);
  });

  testWidgets('an .ics with nothing a calendar can hold still reports itself',
      (t) async {
    const onlyTodos = 'BEGIN:VCALENDAR\r\n'
        'VERSION:2.0\r\n'
        'BEGIN:VTODO\r\n'
        'UID:task@example.com\r\n'
        'SUMMARY:Write the report\r\n'
        'END:VTODO\r\n'
        'END:VCALENDAR\r\n';
    await openCalendar(t, _ImportActions(onlyTodos));
    await reachReview(t);

    expect(find.textContaining('Write the report'), findsWidgets,
        reason: 'a VTODO a calendar section cannot hold is surfaced rather '
            'than dropped in silence');
  });
}
