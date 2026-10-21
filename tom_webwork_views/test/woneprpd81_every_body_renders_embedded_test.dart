/// woneprpd81 — every registered body renders where nothing bounds its height.
///
/// The §3.7 frame lays a body out inside a `Column`, which hands a non-flex
/// child an unbounded height. A body built around `Expanded` there does not
/// look wrong — it asserts during layout, and the section is a red box in
/// every place it is embedded and in the board's §7.2 card overlay, which
/// draws the card's section through the same frame. The calendar and the
/// script body decide this themselves (fill where there is a bottom, take a
/// slice where there is not); this file asserts the property for **every**
/// type the real registration serves, through the real shell, embedding each
/// in a text host. The stub bodies the content packages' own overlay tests
/// register cannot see it — which is how a checklist that had never been
/// drawn inside a frame passed every test it had.
library;

import 'package:tom_core_calendar/tom_core_calendar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

const locator = 'd81.webwork';
const idRoot = 'd8100000-0000-4000-8000-000000000001';
const idHost = 'd8100000-0000-4000-8000-000000000002';
const idPart = 'd8100000-0000-4000-8000-000000000003';
const idTodoForBoard = 'd8100000-0000-4000-8000-000000000004';
const idChild = 'd8100000-0000-4000-8000-000000000005';

/// Today at noon, in UTC, so the calendar's day list holds the appointment.
final DateTime noon = () {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day, 12).toUtc();
}();

/// One section per type, each holding something visible, plus the marker text
/// the case looks for once the embed has rendered.
({Map<String, Object?> content, String marker}) fixture(
  WebworkSectionType type,
) => switch (type) {
  WebworkSectionType.text => (
    content: {
      'blocks': [
        {
          'id': 'blk-p',
          'type': 'paragraph',
          'data': {
            'delta': [
              {'insert': 'Part text'},
            ],
          },
        },
      ],
    },
    marker: 'Part text',
  ),
  WebworkSectionType.spreadsheet => (
    content: {
      'columns': [
        {'key': 'A'},
      ],
      'cells': {
        'A1': {'value': 4242},
      },
    },
    marker: '4242',
  ),
  WebworkSectionType.todo => (
    content: {
      'items': [
        {'id': 'i1', 'title': 'Embedded item', 'status': 'not-started'},
      ],
    },
    marker: 'Embedded item',
  ),
  WebworkSectionType.kanban => (
    content: {
      'columns': [
        {
          'name': 'Open column',
          'match': {'status': 'not-started'},
        },
      ],
    },
    marker: 'Open column',
  ),
  WebworkSectionType.calendar => (
    content: {
      'appointments': [
        {
          'id': 'a1',
          'title': 'Embedded review',
          'start': CalendarAppointment.encodeTime(noon),
          'end': CalendarAppointment.encodeTime(
            noon.add(const Duration(hours: 1)),
          ),
        },
      ],
    },
    marker: 'Embedded review',
  ),
  WebworkSectionType.dataset => (
    content: {
      'schema': [
        {'name': 'name', 'type': 'text'},
      ],
      'records': [
        {'id': '00000000-0000-4000-8000-0000000000e1', 'name': 'Acme Embedded'},
      ],
    },
    marker: 'Acme Embedded',
  ),
  WebworkSectionType.script => (
    content: {'language': 'dart', 'source': 'void main() => print(4243);\n'},
    marker: '4243',
  ),
  WebworkSectionType.container => (content: {}, marker: 'Child section'),
  WebworkSectionType.password => (
    content: {
      'fields': {'UserName': 'alice'},
    },
    // The D10 projection (woneqr49): the headline, and where the fields are.
    marker: 'its fields are shown in its own tab',
  ),
  // An opaque section (D6 §1) embeds as its "unsupported type" placeholder.
  WebworkSectionType.unknown => (
    content: WebworkOpaqueBody.of(
      'diagram',
      'id: $idPart\ntype: diagram\nheadline: Part\n',
    ),
    marker: 'unsupported section type "diagram"',
  ),
};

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
      headline: 'Host',
      type: WebworkSectionType.text,
      content: {
        'blocks': [
          {
            'id': 'blk-host',
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'Host text'},
              ],
            },
          },
        ],
      },
    ),
    WebworkSection(
      id: idPart,
      headline: 'Part',
      type: type,
      content: part.content,
      children: type == WebworkSectionType.container
          ? const [WebworkChild(ref: WebworkRef(sectionId: idChild))]
          : const [],
    ),
    WebworkSection(
      id: idChild,
      headline: 'Child section',
      type: WebworkSectionType.text,
    ),
    WebworkSection(
      id: idTodoForBoard,
      headline: 'Sprint',
      type: WebworkSectionType.todo,
      content: {
        'items': [
          {'id': 'b1', 'title': 'Board card', 'status': 'not-started'},
        ],
      },
    ),
  ]);
  d.insertChild(idRoot, null, const WebworkRef(sectionId: idHost));
  d.insertChild(idRoot, null, const WebworkRef(sectionId: idPart));
  d.insertChild(idRoot, null, const WebworkRef(sectionId: idTodoForBoard));
  webworkInsertReference(
    host: d.sections[idHost]!,
    ref: WebworkRef.section(idPart),
    newId: () => 'blk-embed',
  );
  d.markClean();
  return d;
}

Future<WebworkAppState> open(WidgetTester tester, WebworkSectionType type) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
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
  addTearDown(state.dispose);
  registerWebworkContentViews(state);
  await tester.pumpWidget(
    MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    ),
  );
  state.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: doc(type)),
  );
  state.workspace.openSection(locator: locator, sectionId: idHost);
  await tester.pumpAndSettle();
  return state;
}

void main() {
  // Total over the enum: a tenth type is a case here on the day it is added,
  // because `fixture` is an exhaustive switch.
  for (final type in WebworkSectionType.values) {
    testWidgets('D81-12/${type.name}: a ${type.name} section embedded in a '
        'text host renders without a layout assertion [0930]', (tester) async {
      await open(tester, type);
      expect(tester.takeException(), isNull);
      // One frame for the embedded part; a container part also frames each
      // of its children inside it (wonetestb1).
      expect(find.byType(WebworkSectionView),
          type == WebworkSectionType.container
              ? findsNWidgets(2)
              : findsOneWidget);
      expect(
        find.textContaining(fixture(type).marker),
        findsWidgets,
        reason: 'it has to actually render, not merely avoid throwing',
      );
    });
  }
}
