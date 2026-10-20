/// woneqr49 item 4 — D33 §6.3: a marker and a slot that do not meet.
///
/// The `children` entry is authoritative for resolution and the marker for
/// position. A marker with no matching child slot, and an embedded child slot
/// with no marker, each render the D5 §3.3 placeholder in the script body —
/// in the section's own editor, where the markers' sections are listed under
/// it, and inside a host, where the marker lines are replaced — and neither is
/// removed.
///
/// Through the real registration and the real shell, because what is asserted
/// is a property of the bodies the product ships.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

const locator = 'qr49.webwork';
const idRoot = 'e4900000-0000-4000-8000-000000000001';
const idHost = 'e4900000-0000-4000-8000-000000000002';
const idPlaced = 'e4900000-0000-4000-8000-000000000003';
const idSlotOnly = 'e4900000-0000-4000-8000-000000000004';
const idMarkerOnly = 'e4900000-0000-4000-8000-000000000005';
const idDoc = 'e4900000-0000-4000-8000-000000000006';

const hostSource = 'void main() {\n'
    "  print('before');\n"
    '  // webwork:embed #$idPlaced\n'
    '  // webwork:embed #$idMarkerOnly\n'
    "  print('after');\n"
    '}\n';

WebworkSection script(String id, String headline, String source,
        {List<WebworkChild> children = const []}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.script,
      content: {'language': 'dart', 'source': source},
      children: children,
    );

/// A root holding the script host and, optionally, a text section that embeds
/// it. The host's marker for [idPlaced] has its slot; [idMarkerOnly] has a
/// marker and no slot; [idSlotOnly] has a slot and no marker.
WebworkDocument document({bool embedInText = false}) {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ),
  ]);
  final sections = [
    script(idHost, 'Program', hostSource, children: const [
      WebworkChild(ref: WebworkRef.section(idPlaced), embedded: true),
      WebworkChild(ref: WebworkRef.section(idSlotOnly), embedded: true),
    ]),
    script(idPlaced, 'Placed helper', 'var placed = 1;'),
    script(idSlotOnly, 'Unmarked helper', 'var unmarked = 2;'),
    script(idMarkerOnly, 'Unslotted helper', 'var unslotted = 3;'),
    if (embedInText)
      WebworkSection(
        id: idDoc,
        headline: 'Doc',
        type: WebworkSectionType.text,
        content: const {'blocks': []},
      ),
  ];
  for (final section in sections) {
    d
      ..attachSection(section)
      ..insertChild(idRoot, null, WebworkRef(sectionId: section.id));
  }
  if (embedInText) {
    webworkInsertReference(
      host: d.sections[idDoc]!,
      ref: const WebworkRef.section(idHost),
      newId: () => 'blk-embed',
    );
  }
  return d;
}

Future<WebworkAppState> open(
  WidgetTester tester,
  WebworkDocument d,
  String sectionId,
) async {
  tester.view.physicalSize = const Size(1600, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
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
  d.markClean();
  state.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: d),
  );
  state.workspace.openSection(locator: locator, sectionId: sectionId);
  await tester.pumpAndSettle();
  return state;
}

Finder frameOf(String id) => find.byKey(Key('webwork-embed-edit-$id'));

const unmatchedMarker = Key('webwork-script-unmatched-marker-4');
const unmarkedSlot = Key('webwork-script-unmarked-slot-0');

void expectUnchanged(WebworkDocument d) {
  final host = d.sections[idHost]!;
  expect(host.content['source'], hostSource);
  expect([for (final c in host.children) c.ref.sectionId],
      [idPlaced, idSlotOnly]);
}

void main() {
  group('WONEQR49-4 — D33 §6.3 placeholders in the script body', () {
    testWidgets(
        "WONEQR49-4e: the own editor's listing draws a placeholder for the "
        'marker without a slot and for the slot without a marker',
        (tester) async {
      final d = document();
      await open(tester, d, idHost);

      expect(tester.takeException(), isNull);
      final listing = find.byKey(const Key('webwork-script-embeds'));
      expect(listing, findsOneWidget);
      // The matched marker draws its section under its line.
      expect(
        find.descendant(
          of: find.byKey(const Key('webwork-script-embed-line-3')),
          matching: frameOf(idPlaced),
        ),
        findsOneWidget,
      );
      // The unslotted marker is a placeholder under its line, and the section
      // its reference names is not drawn: the slot resolves, not the marker.
      expect(
        find.descendant(
          of: find.byKey(const Key('webwork-script-embed-line-4')),
          matching: find.byKey(unmatchedMarker),
        ),
        findsOneWidget,
      );
      expect(frameOf(idMarkerOnly), findsNothing);
      // The unmarked slot is a placeholder in the listing, not the section.
      expect(find.descendant(of: listing, matching: find.byKey(unmarkedSlot)),
          findsOneWidget);
      expect(find.textContaining('#$idSlotOnly'), findsOneWidget);
      expect(frameOf(idSlotOnly), findsNothing);
      expect(find.byKey(const Key('webwork-embed-slots')), findsNothing,
          reason: 'the script body shows the unmarked slot; the frame does '
              'not add a copy');
      expectUnchanged(d);
    });

    testWidgets(
        'WONEQR49-4f: inside a host the unslotted marker line is a '
        'placeholder in place, and the unmarked slot follows the source',
        (tester) async {
      final d = document(embedInText: true);
      await open(tester, d, idDoc);

      expect(tester.takeException(), isNull);
      final view = find.byKey(const Key('webwork-script-source-view'));
      expect(view, findsOneWidget);
      expect(find.textContaining('webwork:embed'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('webwork-script-embed-line-3')),
          matching: frameOf(idPlaced),
        ),
        findsOneWidget,
      );
      final marker = find.descendant(
        of: find.byKey(const Key('webwork-script-embed-line-4')),
        matching: find.byKey(unmatchedMarker),
      );
      expect(marker, findsOneWidget);
      expect(frameOf(idMarkerOnly), findsNothing);
      final slot = find.descendant(of: view, matching: find.byKey(unmarkedSlot));
      expect(slot, findsOneWidget);
      expect(frameOf(idSlotOnly), findsNothing);

      // In place: between the lines around it; the slot after the source.
      final before = tester.getRect(find.textContaining("print('before')"));
      final after = tester.getRect(find.textContaining("print('after')"));
      final at = tester.getRect(marker);
      expect(before.bottom, lessThanOrEqualTo(at.top));
      expect(at.bottom, lessThanOrEqualTo(after.top));
      expect(after.bottom, lessThanOrEqualTo(tester.getRect(slot).top));
      expectUnchanged(d);
    });
  });
}
