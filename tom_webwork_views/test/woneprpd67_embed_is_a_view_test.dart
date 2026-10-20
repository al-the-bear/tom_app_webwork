/// woneprpd67 — an embedded section is a view, edited in its own tab
/// (D6 §3.3).
///
/// The real registration, through the real shell. A host `text` section is
/// open in a tab and embeds another `text` section. What is pinned:
///
///  * the embed is drawn, with its headings rebased into the host's scope;
///  * it is not an editor: the only editor on screen is the host's;
///  * it shows the shared part, so a change to the section is seen at once;
///  * one control opens the section in a tab, where it is edited.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

const locator = 'd67.webwork';
const idRoot = 'd6700000-0000-4000-8000-000000000001';
const idHost = 'd6700000-0000-4000-8000-000000000002';
const idPart = 'd6700000-0000-4000-8000-000000000003';

Map<String, Object?> block(String id, String type, String text,
        [Map<String, Object?> more = const {}]) =>
    {
      'id': id,
      'type': type,
      'data': {
        ...more,
        'delta': [
          {'insert': text},
        ],
      },
    };

WebworkDocument doc() {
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
        'format': webworkDocFormat,
        'blocks': [block('blk-host', 'paragraph', 'Host text')],
      },
    ),
    WebworkSection(
      id: idPart,
      headline: 'Part',
      type: WebworkSectionType.text,
      content: {
        'format': webworkDocFormat,
        'blocks': [
          block('blk-h', 'heading', 'Inner heading', {'level': 2}),
          block('blk-p', 'paragraph', 'Part text'),
        ],
      },
    ),
  ]);
  d.insertChild(idRoot, null, WebworkRef(sectionId: idHost));
  d.insertChild(idRoot, null, WebworkRef(sectionId: idPart));
  webworkInsertReference(
    host: d.sections[idHost]!,
    ref: WebworkRef.section(idPart),
    newId: () => 'blk-embed',
  );
  d.markClean();
  return d;
}

typedef Rig = ({WebworkAppState state, WebworkDocument document});

Future<Rig> open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1600, 1000);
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
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: state,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    ),
  ));
  final document = doc();
  state.workspace
      .openDocument(WebworkOpenDocument(locator: locator, document: document));
  state.workspace.openSection(locator: locator, sectionId: idHost);
  await tester.pumpAndSettle();
  return (state: state, document: document);
}

WebworkHeadline headline(WidgetTester tester, String text) =>
    tester.widget<WebworkHeadline>(find.ancestor(
      of: find.text(text),
      matching: find.byType(WebworkHeadline),
    ));

void main() {
  testWidgets(
      'WONEPRPD67-1: the embed is drawn as a view, with its headings '
      'rebased, and the only editor is the host\'s [0930]', (tester) async {
    await open(tester);

    expect(find.text('Part text'), findsOneWidget);
    expect(find.byType(WebworkDocumentEditor), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(WebworkSectionView),
        matching: find.byType(WebworkDocumentEditor),
      ),
      findsNothing,
    );

    // The embed's own headline is drawn one level under the host's, and a
    // stored level-2 heading inside it that much further down.
    final frame = tester.widget<WebworkSectionView>(
        find.byType(WebworkSectionView));
    expect(headline(tester, 'Part').level, frame.depth);
    expect(headline(tester, 'Inner heading').level, frame.depth + 2);
    expect(frame.depth, greaterThan(0));
  });

  testWidgets(
      'WONEPRPD67-2: the embed shows the shared part: a change to the '
      'section is seen in the host at once [0930]', (tester) async {
    final rig = await open(tester);

    rig.document.updateContent(idPart, {
      'format': webworkDocFormat,
      'blocks': [block('blk-p', 'paragraph', 'Changed elsewhere')],
    });
    await tester.pumpAndSettle();

    expect(find.text('Changed elsewhere'), findsOneWidget);
    expect(find.text('Part text'), findsNothing);
  });

  testWidgets(
      'WONEPRPD67-3: one control opens the embedded section in a tab, and '
      'there it is the editor\'s [0930]', (tester) async {
    final rig = await open(tester);

    await tester.tap(find.byKey(const Key('webwork-embed-edit-$idPart')));
    await tester.pumpAndSettle();

    final tab = rig.state.workspace.activeTab!;
    expect(tab.sectionId, idPart);
    final editor = tester
        .widget<WebworkDocumentEditor>(find.byType(WebworkDocumentEditor));
    expect(editor.data.section.id, idPart);
    expect(editor.data.readOnly, isFalse);
    expect(editor.data.depth, 0);
  });

  testWidgets(
      'WONEPRPD67-4: with no shell to open a tab in, the frame offers no '
      'control [0930]', (tester) async {
    final rig = await open(tester);
    final scope = rig.state.renderScopeFor(rig.document);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WebworkSectionView(
          section: rig.document.sections[idPart]!,
          depth: 1,
          scope: WebworkRenderScope(
            document: scope.document,
            registry: scope.registry,
            resolver: scope.resolver,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Part text'), findsOneWidget);
    expect(find.byKey(const Key('webwork-embed-edit-$idPart')), findsNothing);
  });
}
