/// woneqrc7 — every registered content view, laid out across the width range
/// the shell claims to support, and once more at double text scale.
///
/// qr8's sweep (`tom_webwork_ui/test/qr8_shell_width_sweep_test.dart`) pumps
/// the D4 chrome at five window sizes and found six shipped overflows — but it
/// pumps the section editor over a *text* section only, because the shell may
/// not name a content package (seam S26). So it proved the frame survives,
/// not the content. This file is the same sweep over the content: the D6
/// document editor, the PlutoGrid spreadsheet, the `table_calendar` calendar,
/// the checklist, the board, the script body, the D10 read-only password body
/// and the fallback, each reached through the real `registerWebworkContentViews`
/// — woneprpd81's shape — and each pumped **as a tab** (depth 0, the section's
/// own editor) and **embedded** inside a text host (the §3.7 frame at depth 1).
///
/// `tester.takeException()` is the whole assertion, and there are no goldens,
/// for qr8's reason: what is asserted is "this fits", one bit per pump, not
/// "this looks like yesterday".
///
/// **Coverage is derived, not listed.** The fixture is an exhaustive switch
/// over `WebworkSectionType`, so a tenth type is a case here on the day it is
/// added; and WONEQRC7-3 asks the registry which keys it holds and names any
/// the sweep did not pump. A list of types maintained by hand is a list that
/// is one registration behind.
///
/// **The sixth axis.** At the narrowest size only, every pump is repeated
/// under `MediaQuery(textScaler: TextScaler.linear(2.0))`, installed through
/// `MaterialApp.builder` so a route opened from the body sees it too. Fixed
/// heights are the expected finding there: a bar sized for one line of 11 px
/// text does not hold one line of 22 px text.
library;

import 'package:tom_core_calendar/tom_core_calendar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

// ── The axes ───────────────────────────────────────────────────────────────

/// qr8's five sizes, verbatim: the same range, so a content view is held to
/// what the chrome around it is held to.
const _sizes = <String, Size>{
  'phone portrait': Size(360, 800),
  'phone landscape': Size(800, 360),
  'narrow desktop': Size(660, 720),
  'tablet portrait': Size(768, 1024),
  'wide desktop': Size(1920, 1080),
};

/// One pump: a window size and a text scale.
typedef SweepAxis = ({String name, Size size, TextScaler scaler});

/// The five sizes at the default scale, then the narrowest at 2.0.
final List<SweepAxis> _axes = [
  for (final entry in _sizes.entries)
    (name: entry.key, size: entry.value, scaler: TextScaler.noScaling),
  (
    name: 'phone portrait ×2 text',
    size: const Size(360, 800),
    scaler: const TextScaler.linear(2.0),
  ),
];

// ── Fixtures ───────────────────────────────────────────────────────────────

const locator = 'qrc7.webwork';
const idRoot = 'c7000000-0000-4000-8000-000000000001';
const idHost = 'c7000000-0000-4000-8000-000000000002';
const idPart = 'c7000000-0000-4000-8000-000000000003';
const idSprint = 'c7000000-0000-4000-8000-000000000004';

String childId(int n) =>
    'c7000000-0000-4000-8000-0000000001${n.toString().padLeft(2, '0')}';

/// A headline long enough to matter, with a number so each is distinct.
String longTitle(int n) =>
    'Item ${n + 1} — verify the replicated cluster recovers from a partition '
    'without operator action, and record the recovery time';

/// A token no line-breaking algorithm can split: the widest single thing a
/// body can be asked to draw.
const unbreakable =
    'https://git.a-very-long-enterprise-hostname.example.com/al-the-bear/'
    'second-brain/library/2026/q3/engineering/handbooks/distributed-systems';

/// Today at noon, in UTC, so the calendar's day list holds the appointments.
final DateTime noon = () {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day, 12).toUtc();
}();

Map<String, Object?> delta(String text) => {
      'delta': [
        {'insert': text},
      ],
    };

/// The widest and tallest content a section of [type] can legitimately hold,
/// plus the text the case requires to have been drawn — in the section's own
/// tab, and inside a host, where a password section draws the D10 §1
/// projection instead of its fields (woneqr49).
({Map<String, Object?> content, String tabMarker, String embedMarker}) fixture(
  WebworkSectionType type,
) =>
    switch (type) {
      WebworkSectionType.text => (
          content: {
            'blocks': [
              {
                'type': WebworkBlockType.heading.wire,
                'data': {'level': 1, ...delta(longTitle(0))},
              },
              {
                'type': WebworkBlockType.paragraph.wire,
                'data': delta('${longTitle(1)} $unbreakable ${longTitle(2)}'),
              },
              {
                'type': WebworkBlockType.heading.wire,
                'data': {'level': 3, ...delta(longTitle(3))},
              },
              for (var n = 4; n < 10; n++)
                {
                  'type': WebworkBlockType.bulletedList.wire,
                  'data': delta(longTitle(n)),
                },
              for (var n = 10; n < 14; n++)
                {
                  'type': WebworkBlockType.numberedList.wire,
                  'data': delta(longTitle(n)),
                },
              {
                'type': WebworkBlockType.quote.wire,
                'data': delta(longTitle(14)),
              },
              {
                'type': WebworkBlockType.todoList.wire,
                'data': {'checked': false, ...delta(longTitle(15))},
              },
              {'type': WebworkBlockType.divider.wire, 'data': {}},
              {
                'type': WebworkBlockType.code.wire,
                'data': {
                  'language': 'dart',
                  ...delta('void main() => print("$unbreakable");\n'
                      'final x = ${longTitle(16)};\n'),
                },
              },
              {'type': WebworkBlockType.pageBreak.wire, 'data': {}},
              {
                'type': WebworkBlockType.paragraph.wire,
                'data': delta('Part text, after the break.'),
              },
            ],
          },
          tabMarker: 'Item 1 —',
          embedMarker: 'Item 1 —',
        ),
      WebworkSectionType.spreadsheet => (
          content: {
            'columns': [
              for (var c = 0; c < 12; c++)
                {'key': String.fromCharCode(65 + c)},
            ],
            'cells': {
              'A1': {'value': 4242},
              'B1': {'value': unbreakable},
              'C1': {'value': 1234567890.123456},
              'D1': {'formula': '=A1*2'},
              for (var r = 2; r <= 40; r++)
                for (var c = 0; c < 12; c++)
                  '${String.fromCharCode(65 + c)}$r': {
                    'value': c.isEven ? longTitle(r) : r * c,
                  },
            },
          },
          tabMarker: '4242',
          embedMarker: '4242',
        ),
      WebworkSectionType.todo => (
          content: {
            'items': [
              for (var n = 0; n < 40; n++)
                {
                  'id': 'i${n.toString().padLeft(2, '0')}',
                  'title': longTitle(n),
                  'description': '${longTitle(n)} $unbreakable',
                  'status': n % 3 == 0 ? 'completed' : 'not-started',
                  'priority': n.isEven ? 'high' : 'low',
                  'due': TomTodo.encodeDate(
                      DateTime.utc(2026, 12, 1 + n % 28)),
                  'estimate': 'PT${n + 1}H',
                  'tags': ['replication', 'recovery', 'release-${n + 1}'],
                },
            ],
          },
          tabMarker: 'Item 1 —',
          embedMarker: 'Item 1 —',
        ),
      WebworkSectionType.kanban => (
          content: {
            'columns': [
              {
                'name': 'Not started — everything that has not been picked up',
                'match': {'status': 'not-started'},
              },
              {
                'name': 'In progress — being worked on right now by someone',
                'match': {'status': 'in-progress'},
              },
              {
                'name': 'Blocked — waiting on a decision or another team',
                'match': {'status': 'blocked'},
              },
              {
                'name': 'Completed — done and verified',
                'match': {'status': 'completed'},
              },
              {
                'name': 'Cancelled — will not be done',
                'match': {'status': 'cancelled'},
              },
            ],
          },
          tabMarker: 'Not started —',
          embedMarker: 'Not started —',
        ),
      WebworkSectionType.calendar => (
          content: {
            'appointments': [
              for (var n = 0; n < 8; n++)
                {
                  'id': 'a$n',
                  'title': longTitle(n),
                  'start': CalendarAppointment.encodeTime(
                      noon.add(Duration(minutes: 30 * n))),
                  'end': CalendarAppointment.encodeTime(
                      noon.add(Duration(minutes: 30 * n + 45))),
                  'location': unbreakable,
                  'description': longTitle(n + 8),
                },
              {
                'id': 'allday',
                'title': 'All-day review — ${longTitle(20)}',
                'start': CalendarAppointment.encodeDate(noon),
                'end': CalendarAppointment.encodeDate(
                    noon.add(const Duration(days: 1))),
                'allDay': true,
              },
            ],
          },
          // The all-day appointment heads the day list, and at 160 px its
          // tile alone is taller than the list's viewport and cache
          // together, so the second tile is not built. The first is the one
          // whose presence proves the list drew.
          tabMarker: 'All-day review',
          embedMarker: 'All-day review',
        ),
      WebworkSectionType.dataset => (
          content: {
            'schema': [
              for (var c = 0; c < 8; c++)
                {'name': 'column_${c}_with_a_long_name', 'type': 'text'},
            ],
            'records': [
              for (var r = 0; r < 20; r++)
                {
                  'id': 'c7000000-0000-4000-8000-0000000002'
                      '${r.toString().padLeft(2, '0')}',
                  'column_0_with_a_long_name': r == 0
                      ? 'Acme Embedded'
                      : '${longTitle(r)} $unbreakable',
                  for (var c = 1; c < 8; c++)
                    'column_${c}_with_a_long_name': longTitle(r + c),
                },
            ],
          },
          tabMarker: 'Acme Embedded',
          embedMarker: 'Acme Embedded',
        ),
      WebworkSectionType.script => (
          content: {
            'language': 'dart',
            'source': [
              'void main() => print(4243);',
              for (var n = 0; n < 40; n++)
                '  // ${longTitle(n)} $unbreakable',
            ].join('\n'),
          },
          tabMarker: '4243',
          embedMarker: '4243',
        ),
      // A container draws its children (wonetestb1): thirty long-titled
      // text sections, each in its own frame. The marker is the first
      // child's body text, which only the container body draws.
      WebworkSectionType.container => (
          content: {},
          tabMarker: 'Child body 1.',
          embedMarker: 'Child body 1.',
        ),
      WebworkSectionType.password => (
          content: {
            WebworkPasswordFields.keyUsername:
                'a-reviewer-with-a-long-account-name@'
                    'git.a-very-long-enterprise-hostname.example.com',
            WebworkPasswordFields.keyPassword:
                TomProtectedValue.of('correct horse battery staple'),
            WebworkPasswordFields.keyUrl: unbreakable,
            WebworkPasswordFields.keyNotes:
                '${longTitle(0)}\n${longTitle(1)}\n$unbreakable\n'
                    '${longTitle(2)}',
            WebworkPasswordFields.keyForeignFields: [
              for (var n = 0; n < 6; n++)
                {
                  'name': 'Foreign field ${n + 1} with a long name',
                  'protected': n.isEven,
                },
            ],
            WebworkPasswordFields.keyAttachments: 3,
          },
          tabMarker: 'Fields are read-only',
          // The D10 projection (woneqr49): the headline, and where the
          // fields are.
          embedMarker: 'its fields are shown in its own tab',
        ),
      // An opaque section (D6 §1) draws its "unsupported type" placeholder,
      // in a tab and in an embed alike.
      WebworkSectionType.unknown => (
          content: WebworkOpaqueBody.of(
            'diagram',
            'id: $idPart\ntype: diagram\nheadline: Part\n',
          ),
          tabMarker: 'unsupported section type "diagram"',
          embedMarker: 'unsupported section type "diagram"',
        ),
    };

/// The document: a text host embedding the part, the part itself, a task list
/// the board projects, and — for a container part — thirty long children.
WebworkDocument doc(WebworkSectionType type) {
  final part = fixture(type);
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ),
    WebworkSection(
      id: idHost,
      headline: longTitle(99),
      type: WebworkSectionType.text,
      content: {
        'blocks': [
          {
            'id': 'blk-host',
            'type': WebworkBlockType.paragraph.wire,
            'data': delta('Host text'),
          },
        ],
      },
    ),
    WebworkSection(
      id: idPart,
      headline: 'Part — ${longTitle(98)}',
      type: type,
      content: part.content,
      children: type == WebworkSectionType.container
          ? [
              for (var n = 0; n < 30; n++)
                WebworkChild(ref: WebworkRef(sectionId: childId(n))),
            ]
          : const [],
    ),
    if (type == WebworkSectionType.container)
      for (var n = 0; n < 30; n++)
        WebworkSection(
          id: childId(n),
          headline: longTitle(n),
          type: WebworkSectionType.text,
          content: {
            'blocks': [
              {
                'type': WebworkBlockType.paragraph.wire,
                'data': delta('Child body ${n + 1}.'),
              },
            ],
          },
        ),
    WebworkSection(
      id: idSprint,
      headline: 'Sprint',
      type: WebworkSectionType.todo,
      content: {
        'items': [
          for (var n = 0; n < 20; n++)
            {
              'id': 'b${n.toString().padLeft(2, '0')}',
              'title': longTitle(n),
              'status': const [
                'not-started',
                'in-progress',
                'blocked',
                'completed',
                'cancelled',
              ][n % 5],
              'priority': 'high',
              'due': TomTodo.encodeDate(DateTime.utc(2026, 12, 1 + n)),
              'tags': ['replication'],
            },
        ],
      },
    ),
  ]);
  d.insertChild(idRoot, null, const WebworkRef(sectionId: idHost));
  d.insertChild(idRoot, null, const WebworkRef(sectionId: idPart));
  d.insertChild(idRoot, null, const WebworkRef(sectionId: idSprint));
  webworkInsertReference(
    host: d.sections[idHost]!,
    ref: WebworkRef.section(idPart),
    newId: () => 'blk-embed',
  );
  d.markClean();
  return d;
}

WebworkAppState buildState() {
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

/// Hosts the shell the way `tom_webwork_app` hosts it, with [scaler] installed
/// where every route — the shell's and a dialog's — reads it.
Widget host(WebworkAppState state, TextScaler scaler) => MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: scaler),
        child: child!,
      ),
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

/// Opens [type]'s document and reveals [sectionId] in a tab.
Future<WebworkAppState> open(
  WidgetTester tester,
  SweepAxis axis,
  WebworkSectionType type, {
  required String sectionId,
}) async {
  final state = buildState();
  addTearDown(state.dispose);
  await tester.pumpWidget(host(state, axis.scaler));
  state.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: doc(type)),
  );
  state.workspace.openSection(locator: locator, sectionId: sectionId);
  await tester.pumpAndSettle();
  // Before the caller looks for its marker: a column that overflowed has
  // usually also squeezed the list its marker is in to nothing, and the
  // marker's absence would then be reported instead of the overflow.
  expectNothingReported(tester, axis, 'opening a ${type.name} section');
  return state;
}

// ── The sweep ──────────────────────────────────────────────────────────────

/// Every error the framework reported during the current pump, in full.
///
/// `tester.takeException()` hands back the exception alone, and an overflow's
/// exception is one line — "overflowed by 19 pixels on the right". The widget
/// that overflowed is in the *details* the framework reported with it, which
/// the binding prints only when the test does not consume the exception. So
/// the details are kept here as they arrive, and quoted when the pump fails.
final List<FlutterErrorDetails> _reported = [];

/// Fails if the framework reported anything since the last check, quoting
/// every report in full, and clears the slate.
void expectNothingReported(WidgetTester tester, SweepAxis axis, String at) {
  final error = tester.takeException();
  final details = _reported.map((d) => d.toString()).join('\n');
  _reported.clear();
  expect(
    error,
    isNull,
    reason: 'overflowed at $at, ${axis.name} '
        '(${axis.size.width.toInt()}×${axis.size.height.toInt()}, '
        'text ×${axis.scaler.scale(1).toStringAsFixed(1)}):\n$details',
  );
}

/// Registers one `testWidgets` per axis, so a failure names the surface, the
/// width and the scale it broke at rather than just the first that did.
void sweep(
  String id,
  String description,
  Future<void> Function(WidgetTester tester, SweepAxis axis) body,
) {
  for (final axis in _axes) {
    testWidgets('$id: $description @ ${axis.name}', (tester) async {
      tester.view.physicalSize = axis.size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final previous = FlutterError.onError;
      _reported.clear();
      FlutterError.onError = (details) {
        _reported.add(details);
        previous?.call(details);
      };
      addTearDown(() => FlutterError.onError = previous);

      await body(tester, axis);

      expectNothingReported(tester, axis, 'the end');
    });
  }
}

/// The frame drawing [id], found by its open-in-a-tab control.
Finder frameOf(String id) => find.byKey(Key('webwork-embed-edit-$id'));

void main() {
  // Total over the enum: `fixture` is an exhaustive switch, so a type added
  // to core is a case here before this file compiles again.
  for (final type in WebworkSectionType.values) {
    sweep(
      'WONEQRC7-1/${type.name}',
      'a ${type.name} section lays out as a tab',
      (tester, axis) async {
        await open(tester, axis, type, sectionId: idPart);
        expect(find.byType(WebworkSectionEditor), findsWidgets);
        expect(
          find.textContaining(fixture(type).tabMarker, findRichText: true),
          findsWidgets,
          reason: 'it has to actually render, not merely avoid throwing',
        );
      },
    );

    sweep(
      'WONEQRC7-2/${type.name}',
      'a ${type.name} section lays out embedded in a text host',
      (tester, axis) async {
        await open(tester, axis, type, sectionId: idHost);
        // The embedded part's own frame, once; a container part frames its
        // children inside it as well (wonetestb1).
        expect(frameOf(idPart), findsOneWidget);
        expect(
          find.textContaining(fixture(type).embedMarker, findRichText: true),
          findsWidgets,
          reason: 'it has to actually render, not merely avoid throwing',
        );
      },
    );
  }

  test(
      'WONEQRC7-3: the sweep covers every key the real registration puts in '
      'the registry', () {
    final state = buildState();
    addTearDown(state.dispose);
    // What the sweep above pumps: the whole enum, by construction. Asked of
    // the registry rather than assumed, so a registration the enum loop
    // somehow did not reach is named here, not discovered in a tab.
    final swept = {for (final type in WebworkSectionType.values) type};
    final registered = {
      for (final type in WebworkSectionType.values)
        if (state.registry.hasBuilderFor(type)) type,
    };
    final missing = registered.difference(swept).map((t) => t.name).toList();
    expect(missing, isEmpty,
        reason: 'registered content views the sweep does not pump: $missing');
    // And the registration is the production one: the seven D6–D10 and D33
    // types are there. Nothing is asserted about a type beyond those — the
    // fallback is the registry's own and needs no builder.
    expect(
      registered,
      containsAll({
        WebworkSectionType.text,
        WebworkSectionType.spreadsheet,
        WebworkSectionType.calendar,
        WebworkSectionType.todo,
        WebworkSectionType.kanban,
        WebworkSectionType.script,
        WebworkSectionType.password,
      }),
    );
  });
}
