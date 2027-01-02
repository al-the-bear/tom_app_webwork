/// woneprpc12 — the D9 §5 sidecar half of the calendar, through the **app**.
///
/// `WebworkEventIndex` merges a calendar section's own appointments (strategy
/// section 5.3) with the folder's D11 annotation appointments, and the
/// model-level tests have covered that since `woneprpb4`. What had never been
/// asserted is that the composition root actually hands the store to the index,
/// and that the view's read-only rule for a sidecar-sourced event
/// (D-WONEPRPB4-7) is reachable at all — a branch nothing could enter while no
/// sidecar event could appear.
///
/// It is an app test rather than a calendars one because the thing under test
/// is the **wiring**: `registerWebworkContentViews` is the only place that
/// decides what the index is built from, and a calendars-package test supplies
/// its own index and so cannot see a root that stopped passing the store.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:tom_calendar_ui/tom_calendar_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-00000000000a';
const idCalendar = '00000000-0000-4000-8000-00000000000b';
const idText = '00000000-0000-4000-8000-00000000000c';
const locator = '/folder/a.webwork';

/// The app registers the calendar with no `initialFocusedDay`, so the view
/// opens on **today** — which is the right default and means a fixture must be
/// on today to be on the day list at all. Both instants are built from the
/// local date for the same reason the calendar reads local days (D9 §3 rule 2).
/// Read when a test builds its fixture, not when the file loads: a run that
/// passes midnight would otherwise put the fixture on yesterday.
DateTime get _today {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day);
}

/// The section's own appointment (strategy section 5.3), at 09:00 **local**.
DateTime get sectionStart => _today.add(const Duration(hours: 9)).toUtc();

/// The folder's sidecar appointment (strategy section 6.1), anchored on a
/// *text* section.
DateTime get sidecarStart => _today.add(const Duration(hours: 14)).toUtc();

final class _MemoryStore extends TomAnnotationStoreBase {
  _MemoryStore(this.scope);

  @override
  final TomAnnotationScope scope;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}

WebworkDocument doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkBodyKind.container,
      children: [
        const WebworkChild(ref: WebworkRef(sectionId: idCalendar)),
        const WebworkChild(ref: WebworkRef(sectionId: idText)),
      ],
    ),
    WebworkSection(
      id: idCalendar,
      headline: 'Team calendar',
      type: WebworkBodyKind.calendar,
      content: {
        'appointments': [
          {
            'id': 'own',
            'title': 'Standup',
            // D9 §2.2 fixes the timed form at **second** precision — an
            // `toIso8601String()` carries milliseconds and is refused.
            'start': CalendarAppointment.encodeTime(sectionStart),
            'end': CalendarAppointment.encodeTime(
                sectionStart.add(const Duration(hours: 1))),
          },
        ],
      },
    ),
    WebworkSection(
      id: idText,
      headline: 'Chapter 1',
      type: WebworkBodyKind.richtext,
    ),
  ]);
  return d;
}

/// The app state with a real D11 controller over an in-memory store.
///
/// The store itself is read back through `annotationsFor` **after** a document
/// is open, not returned from here: the controller creates one per *folder*
/// when a document that needs it arrives, so a value captured at construction
/// time is a value that does not exist yet.
WebworkAppState buildState() {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    annotations: TomAnnotationController(
      scopeFor: webworkAnnotationScopeFor,
      settings: TomCollaborationSettings(),
      createStore: (scope, backend, form) =>
          TomAnnotationStoreResult(_MemoryStore(scope)),
    ),
  );
  registerWebworkContentViews(app);
  return app;
}

Widget host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

/// Opens the document, reveals the calendar section, and returns the live
/// store for the folder.
Future<({WebworkAppState app, TomAnnotationStore store})> openCalendar(
  WidgetTester tester, {
  bool withSidecar = true,
}) async {
  // Tall enough for the month grid *and* two day-list rows. The default 800x600
  // surface fits one: the second row is outside the viewport, so it is never
  // mounted and `findsNothing` on it would pass for the wrong reason — which is
  // exactly how WONEPRPC12-4's refusal could read as proven while nothing was
  // rendered at all.
  tester.view.physicalSize = const Size(1200, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final app = buildState();
  addTearDown(app.dispose);
  await tester.pumpWidget(host(app));
  app.workspace
      .openDocument(WebworkOpenDocument(locator: locator, document: doc()));
  await tester.pumpAndSettle();

  final store = app.annotationsFor(locator)!;
  if (withSidecar) {
    await store.addAppointment(
      idText,
      CalendarAppointment(
        id: 'anchored',
        title: 'Chapter review',
        start: sidecarStart,
        end: sidecarStart.add(const Duration(hours: 1)),
      ),
    );
  }
  app.tabs.openSection(locator: locator, sectionId: idCalendar);
  await tester.pumpAndSettle();
  return (app: app, store: store);
}

Finder occurrenceMenu(String id, DateTime start) =>
    find.byKey(ValueKey(
        'occurrence-menu-${tomCalendarEventKey(id, start).value}'));

void main() {
  testWidgets('WONEPRPC12-1: a sidecar appointment appears next to the '
      'section\'s own', (t) async {
    await openCalendar(t);

    expect(find.text('Standup'), findsOneWidget,
        reason: 'the calendar section\'s own appointment (strategy section '
            '5.3)');
    expect(find.text('Chapter review'), findsOneWidget,
        reason: 'D9 §5: the folder\'s sidecar appointment is on the same '
            'calendar — the aggregation is the whole point of the index, and '
            'the composition root is the only place that can supply its other '
            'half');
  });

  testWidgets('WONEPRPC12-2: without a store the section still shows its own',
      (t) async {
    await openCalendar(t, withSidecar: false);

    expect(find.text('Standup'), findsOneWidget);
    expect(find.text('Chapter review'), findsNothing,
        reason: 'a folder with no sidecar appointment is not a folder whose '
            'calendar is broken');
  });

  testWidgets('WONEPRPC12-3: the occurrence menu is offered on the '
      'SECTION-sourced event', (t) async {
    await openCalendar(t);

    expect(occurrenceMenu('own', sectionStart), findsOneWidget,
        reason: 'D9 §4.4 edits an appointment in the body this editor writes');
  });

  testWidgets('WONEPRPC12-4: and refused on the SIDECAR-sourced one',
      (t) async {
    await openCalendar(t);

    expect(occurrenceMenu('anchored', sidecarStart), findsNothing,
        reason: 'D-WONEPRPB4-7: the calendar editor writes the section body, '
            'and a sidecar appointment is not in it — a menu that appeared '
            'would edit the wrong store or silently do nothing. This branch '
            'was unreachable until the root supplied the store');
  });

  testWidgets('WONEPRPC12-5: an appointment added to the store afterwards '
      'appears without reopening the section', (t) async {
    final opened = await openCalendar(t, withSidecar: false);
    expect(find.text('Chapter review'), findsNothing);

    await opened.store.addAppointment(
      idText,
      CalendarAppointment(
        id: 'anchored',
        title: 'Chapter review',
        start: sidecarStart,
        end: sidecarStart.add(const Duration(hours: 1)),
      ),
    );
    await t.pumpAndSettle();

    expect(find.text('Chapter review'), findsOneWidget,
        reason: 'the index is rebuilt when the ANNOTATION STORE changes, not '
            'only when the section body does — the shell listens to the '
            'controller and the view takes the new index in didUpdateWidget');
  });

  testWidgets('WONEPRPC12-6: the section editor shows its OWN section only, '
      'not every calendar in the document', (t) async {
    // D9 §5 is explicit: "The calendar editor of a calendar *section* shows
    // that section's own appointments; the workspace-level calendar view (D4
    // activity area) shows the full index." The cross-document/cross-section
    // aggregate belongs to that view, not to this one — so a second calendar
    // section in the same document must NOT bleed in here.
    t.view.physicalSize = const Size(1200, 2000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    final app = buildState();
    addTearDown(app.dispose);
    await t.pumpWidget(host(app));

    final document = doc();
    const idOther = '00000000-0000-4000-8000-00000000000d';
    document.attachSection(WebworkSection(
      id: idOther,
      headline: 'Other calendar',
      type: WebworkBodyKind.calendar,
      content: {
        'appointments': [
          {
            'id': 'elsewhere',
            'title': 'Other meeting',
            // D9 §2.2 fixes the timed form at **second** precision — an
            // `toIso8601String()` carries milliseconds and is refused.
            'start': CalendarAppointment.encodeTime(sectionStart),
            'end': CalendarAppointment.encodeTime(
                sectionStart.add(const Duration(hours: 1))),
          },
        ],
      },
    ));
    app.workspace
        .openDocument(WebworkOpenDocument(locator: locator, document: document));
    app.tabs.openSection(locator: locator, sectionId: idCalendar);
    await t.pumpAndSettle();

    expect(find.text('Standup'), findsOneWidget);
    expect(find.text('Other meeting'), findsNothing);
  });
}
