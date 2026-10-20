/// woneqr24 item 3 — every host draws the embedded sections its body does not
/// place, and a body that places one is not drawn a second copy.
///
/// D5 §1.1: an extraction leaves the host visually unchanged. Only a text body
/// (its `webwork-embed` block) and a sheet (a section cell) used to draw an
/// embedded child at all, so a promoted todo item, an extracted calendar range
/// or a container's extracted child vanished from the host it came out of. A
/// script places its embeds at the D33 §6.3 marker line.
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

const locator = 'qr24.webwork';
const idRoot = 'e2400000-0000-4000-8000-000000000001';
const idHost = 'e2400000-0000-4000-8000-000000000002';
const idPart = 'e2400000-0000-4000-8000-000000000003';
const idOther = 'e2400000-0000-4000-8000-000000000004';
const idDoc = 'e2400000-0000-4000-8000-000000000005';

Map<String, Object?> paragraph(String id, String text) => {
  'id': id,
  'type': 'paragraph',
  'data': {
    'delta': [
      {'insert': text},
    ],
  },
};

WebworkSection textSection(String id, String headline, String text) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      content: {
        'blocks': [paragraph('blk-$id', text)],
      },
    );

/// A document whose root holds [sections] as ordinary children.
WebworkDocument document(List<WebworkSection> sections) {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ),
  ]);
  for (final section in sections) {
    d
      ..attachSection(section)
      ..insertChild(idRoot, null, WebworkRef(sectionId: section.id));
  }
  return d;
}

/// Opens [d] in the real shell with [sectionId] as the active tab.
Future<WebworkAppState> open(
  WidgetTester tester,
  WebworkDocument d,
  String sectionId,
) async {
  tester.view.physicalSize = const Size(1600, 1200);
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

/// The frame drawing [id] — one per place it is embedded.
Finder frameOf(String id) => find.byKey(Key('webwork-embed-edit-$id'));

/// [text] drawn inside some embedded frame.
Finder embedded(String text) => find.descendant(
  of: find.byType(WebworkSectionView),
  matching: find.textContaining(text),
);

void main() {
  testWidgets('WONEQR24-E1: a promoted task-list item stays in its host '
      'list, drawn as the section it became [1002]', (tester) async {
    final host = WebworkSection(
      id: idHost,
      headline: 'Sprint',
      type: WebworkSectionType.todo,
      content: {
        'items': [
          {'id': 'i1', 'title': 'Keep me here', 'status': 'not-started'},
          {'id': 'i2', 'title': 'Promote me', 'status': 'not-started'},
        ],
      },
    );
    final d = document([host]);
    webworkPromoteTodoItems(
      host: host,
      itemIds: const ['i2'],
      newSectionId: idPart,
    );
    expect(host.children.single.embedded, isTrue);

    await open(tester, d, idHost);

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Keep me here'), findsWidgets);
    expect(frameOf(idPart), findsOneWidget);
    expect(embedded('Promote me'), findsWidgets,
        reason: 'D5 §1.1: the host looks as it did before the promotion');
  });

  testWidgets('WONEQR24-E2: a text host still draws its embed once, at its '
      'block, and nothing below [1002]', (tester) async {
    final host = textSection(idHost, 'Host', 'Host text');
    final d = document([host, textSection(idPart, 'Part', 'Part text')]);
    webworkInsertReference(
      host: host,
      ref: WebworkRef.section(idPart),
      newId: () => 'blk-embed',
    );
    expect(host.children.single.embedded, isTrue);

    await open(tester, d, idHost);

    expect(tester.takeException(), isNull);
    expect(find.byType(WebworkSectionView), findsOneWidget);
    expect(frameOf(idPart), findsOneWidget);
    expect(find.byKey(const Key('webwork-embed-slots')), findsNothing,
        reason: 'the body placed it; a second copy below would be a '
            'second embed');
  });

  testWidgets('WONEQR24-E3: a container host draws its embedded child '
      '[1002]', (tester) async {
    final host = WebworkSection(
      id: idHost,
      headline: 'Chapter',
      type: WebworkSectionType.container,
    );
    final d = document([host])
      ..attachSection(textSection(idPart, 'Extracted', 'Contained text'));
    d.insertChild(
      idHost,
      null,
      const WebworkRef(sectionId: idPart),
      embedded: true,
    );

    await open(tester, d, idHost);

    expect(tester.takeException(), isNull);
    expect(frameOf(idPart), findsOneWidget);
    expect(embedded('Contained text'), findsWidgets);
  });

  testWidgets('WONEQR24-E4: a calendar host draws its embedded child '
      '[1002]', (tester) async {
    final host = WebworkSection(
      id: idHost,
      headline: 'Planner',
      type: WebworkSectionType.calendar,
      content: const {'appointments': []},
    );
    final d = document([host])
      ..attachSection(textSection(idPart, 'Notes', 'Calendar note'));
    d.insertChild(
      idHost,
      null,
      const WebworkRef(sectionId: idPart),
      embedded: true,
    );

    await open(tester, d, idHost);

    expect(tester.takeException(), isNull);
    expect(frameOf(idPart), findsOneWidget);
    expect(embedded('Calendar note'), findsWidgets);
  });

  group('WONEQR24-E5: a script host places its embed at the marker', () {
    WebworkDocument scriptDoc({bool embedInText = false}) {
      final host = WebworkSection(
        id: idHost,
        headline: 'Program',
        type: WebworkSectionType.script,
        content: {
          'language': 'dart',
          'source':
              "void main() {\n  print('before');\n  print('moved');\n"
              "  print('after');\n}\n",
        },
      );
      final d = document([
        host,
        if (embedInText) textSection(idDoc, 'Doc', 'Doc text'),
      ]);
      webworkExtractSelection(
        host: host,
        selection: const WebworkLineRange(3, 1),
        target: WebworkSectionType.script,
        newSectionId: idPart,
        newId: () => 'unused',
      );
      expect(
        (host.content['source'] as String).split('\n')[2],
        webworkScriptEmbedMarkerLine(WebworkRef.section(idPart), indent: '  '),
      );
      if (embedInText) {
        webworkInsertReference(
          host: d.sections[idDoc]!,
          ref: WebworkRef.section(idHost),
          newId: () => 'blk-embed',
        );
      }
      return d;
    }

    testWidgets('WONEQR24-E5a: its own editor draws the section under the '
        "marker's line, once [1002]", (tester) async {
      await open(tester, scriptDoc(), idHost);

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('webwork-script-embeds')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('webwork-script-embed-line-3')),
          matching: frameOf(idPart),
        ),
        findsOneWidget,
      );
      expect(find.byType(WebworkSectionView), findsOneWidget,
          reason: 'the marker placed it; the frame does not add a copy');
      expect(find.byKey(const Key('webwork-embed-slots')), findsNothing);
    });

    testWidgets('WONEQR24-E5b: inside a host the marker line is replaced by '
        'the section, between the lines around it [1002]', (tester) async {
      await open(tester, scriptDoc(embedInText: true), idDoc);

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('webwork-script-source-view')),
          findsOneWidget);
      final at = find.byKey(const Key('webwork-script-embed-line-3'));
      expect(
        find.descendant(of: at, matching: frameOf(idPart)),
        findsOneWidget,
      );
      expect(find.textContaining('webwork:embed'), findsNothing,
          reason: 'the renderer replaces the marker line (D33 §6.3)');
      final before = tester.getRect(find.textContaining("print('before')"));
      final after = tester.getRect(find.textContaining("print('after')"));
      final embed = tester.getRect(at);
      expect(before.bottom, lessThanOrEqualTo(embed.top));
      expect(embed.bottom, lessThanOrEqualTo(after.top));
      expect(frameOf(idHost), findsOneWidget);
      expect(frameOf(idPart), findsOneWidget);
    });
  });

  testWidgets('WONEQR24-E6: a body that places one embed and not another '
      'draws each exactly once [1002]', (tester) async {
    final host = textSection(idHost, 'Host', 'Host text');
    final d = document([
      host,
      textSection(idPart, 'Placed', 'Placed text'),
      textSection(idOther, 'Unplaced', 'Unplaced text'),
    ]);
    webworkInsertReference(
      host: host,
      ref: WebworkRef.section(idPart),
      newId: () => 'blk-embed',
    );
    d.insertChild(
      idHost,
      null,
      const WebworkRef(sectionId: idOther),
      embedded: true,
    );
    expect(webworkUnplacedEmbeds(host).map((c) => c.ref.sectionId), [idOther]);

    await open(tester, d, idHost);

    expect(tester.takeException(), isNull);
    expect(find.byType(WebworkSectionView), findsNWidgets(2));
    expect(frameOf(idPart), findsOneWidget);
    expect(frameOf(idOther), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('webwork-embed-slots')),
        matching: frameOf(idOther),
      ),
      findsOneWidget,
    );
  });

  testWidgets('WONEQR24-E7: a todo host embedded in a text host draws its '
      'promoted section inside the frame, one level deeper [1002]', (
    tester,
  ) async {
    final host = WebworkSection(
      id: idHost,
      headline: 'Sprint',
      type: WebworkSectionType.todo,
      content: {
        'items': [
          {'id': 'i1', 'title': 'Keep me here', 'status': 'not-started'},
          {'id': 'i2', 'title': 'Promote me', 'status': 'not-started'},
        ],
      },
    );
    final d = document([host, textSection(idDoc, 'Doc', 'Doc text')]);
    webworkPromoteTodoItems(
      host: host,
      itemIds: const ['i2'],
      newSectionId: idPart,
    );
    webworkInsertReference(
      host: d.sections[idDoc]!,
      ref: WebworkRef.section(idHost),
      newId: () => 'blk-embed',
    );

    await open(tester, d, idDoc);

    expect(tester.takeException(), isNull);
    final outer = find.ancestor(
      of: frameOf(idHost),
      matching: find.byType(WebworkSectionView),
    );
    expect(
      find.descendant(of: outer.first, matching: frameOf(idPart)),
      findsOneWidget,
    );
    final inner = tester.widget<WebworkSectionView>(
      find.ancestor(
        of: frameOf(idPart),
        matching: find.byType(WebworkSectionView),
      ).first,
    );
    final outerFrame = tester.widget<WebworkSectionView>(outer.first);
    expect(inner.depth, outerFrame.depth + 1,
        reason: 'D5 §6: one level below its host');
  });
}
