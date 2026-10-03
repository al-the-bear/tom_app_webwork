/// woneprpd4 — the import flow, with anchors.
///
/// The routing and the one-entry undo are settled in `tom_webwork_core`'s
/// `woneprpd4_ical_anchor_import_test.dart`. What only a running shell can
/// show is the join: that the flow hands the plan the folder's store, that the
/// history it records on is the one the Undo button drives, and that a lost
/// anchor reaches the review a person reads.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = '00000000-0000-4000-8000-000000000001';
const _idCalendar = '00000000-0000-4000-8000-000000000002';
const _idText = '00000000-0000-4000-8000-000000000003';
const _locator = 'a.webwork';

const _ics = 'BEGIN:VCALENDAR\r\n'
    'VERSION:2.0\r\n'
    'BEGIN:VEVENT\r\n'
    'UID:standup@example.com\r\n'
    'DTSTART:20260610T090000Z\r\n'
    'DTEND:20260610T100000Z\r\n'
    'SUMMARY:Standup\r\n'
    'END:VEVENT\r\n'
    'BEGIN:VEVENT\r\n'
    'UID:review@example.com\r\n'
    'DTSTART:20260611T090000Z\r\n'
    'DTEND:20260611T100000Z\r\n'
    'SUMMARY:Review this paragraph\r\n'
    'X-WEBWORK-SECTION:$_idText\r\n'
    'END:VEVENT\r\n'
    'BEGIN:VTODO\r\n'
    'UID:fix@example.com\r\n'
    'SUMMARY:Fix the wording\r\n'
    'X-WEBWORK-SECTION:$_idText\r\n'
    'END:VTODO\r\n'
    'END:VCALENDAR\r\n';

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

class _ImportActions implements WebworkShellActions {
  @override
  Future<void> importICalendar(BuildContext context) =>
      runWebworkICalendarImport(context, pickFile: () async => _ics);

  @override
  Future<void> exportICalendar(BuildContext context) async {}

  @override
  Future<void> newDocument(BuildContext context) async {}

  @override
  Future<void> openDocument(BuildContext context) async {}

  @override
  Future<void> switchDocument(BuildContext context) async {}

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

Future<WebworkAppState> openCalendar(
  WidgetTester tester, {
  required bool annotations,
}) async {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: WebworkInMemoryKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [WebworkLocalFileSystemStorage()],
    ),
    keys: keys,
    actions: _ImportActions(),
    annotations: !annotations
        ? null
        : WebworkAnnotationController(
            settings: WebworkCollaborationSettings(),
            createStore: (scope, backend, form) =>
                WebworkAnnotationStoreResult(_MemoryStore(scope)),
          ),
  );
  addTearDown(state.dispose);
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: state,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    ),
  ));

  final d = WebworkDocument.of(rootId: _idRoot, sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: _idCalendar)),
        WebworkChild(ref: WebworkRef(sectionId: _idText)),
      ],
    ),
    WebworkSection(
      id: _idCalendar,
      headline: 'Team calendar',
      type: WebworkSectionType.calendar,
    ),
    WebworkSection(
      id: _idText,
      headline: 'Notes',
      type: WebworkSectionType.text,
    ),
  ]);
  state.workspace
      .openDocument(WebworkOpenDocument(locator: _locator, document: d));
  state.workspace.openSection(locator: _locator, sectionId: _idCalendar);
  await tester.pumpAndSettle();
  return state;
}

Future<void> reachReview(WidgetTester tester) async {
  // The bar scrolls, and this button sits after the formatting group.
  await tester.ensureVisible(find.byKey(const Key('webwork-action-import-ical')));
  await tester.pump();
  await tester.tap(find.byKey(const Key('webwork-action-import-ical')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('webwork-ical-source-file')));
  await tester.pumpAndSettle();
}

List<String> appointmentsIn(WebworkAppState state) => [
      for (final a in const WebworkCalendarCodec().appointmentsFromSection(
          state.workspace.documents[_locator]!.sections[_idCalendar]!))
        a.id,
    ];

void main() {
  testWidgets('anchored components return to the section they name, as one '
      'undo entry', (t) async {
    final state = await openCalendar(t, annotations: true);
    await reachReview(t);

    expect(find.textContaining('Returning 2 anchored items'), findsOneWidget);
    expect(find.textContaining('X-WEBWORK-SECTION'), findsNothing,
        reason: 'both anchors can be honoured, so nothing is reported lost');

    await t.tap(find.byKey(const Key('webwork-ical-review-apply')));
    await t.pumpAndSettle();

    final bucket = state.annotationsFor(_locator)!.annotationsFor(_idText);
    expect(appointmentsIn(state), ['standup@example.com']);
    expect(bucket.appointments.single.id, 'review@example.com');
    expect(bucket.todos.single.todo.title, 'Fix the wording');
    expect(state.undoFor(_locator)!.undoCount, 1);

    // The import scrolled the bar to its own button; bring this one back.
    await t.ensureVisible(find.byKey(const Key('webwork-action-undo')));
    await t.pump();
    await t.tap(find.byKey(const Key('webwork-action-undo')));
    await t.pumpAndSettle();

    final after = state.annotationsFor(_locator)!.annotationsFor(_idText);
    expect(appointmentsIn(state), isEmpty);
    expect(after.appointments, isEmpty);
    expect(after.todos, isEmpty);
  });

  testWidgets('with no collaboration store the review says which anchors are '
      'lost, before anything is written', (t) async {
    final state = await openCalendar(t, annotations: false);
    await reachReview(t);

    expect(find.textContaining('no collaboration store'), findsNWidgets(2));
    expect(find.textContaining('review@example.com'), findsOneWidget);
    expect(appointmentsIn(state), isEmpty, reason: 'only reviewed so far');

    await t.tap(find.byKey(const Key('webwork-ical-review-apply')));
    await t.pumpAndSettle();

    expect(appointmentsIn(state),
        ['standup@example.com', 'review@example.com'],
        reason: 're-homed into the calendar it was imported into');
  });
}
