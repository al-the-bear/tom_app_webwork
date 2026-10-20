/// wonetestb13 — side-panel headers and filters fit the panel.
///
///  (1) The D11 §8.1 annotation panel is titled by the section's headline,
///      with its three actions beside it, and says what a new annotation
///      anchors on in a line of its own — neither cut at the default
///      side-panel width.
///  (2) The D8 §9 Boards filters keep every label on one line: each control
///      is as wide as its longest choice and moves to the next line when it
///      does not fit.
///
/// What is asserted here is the structure. Whether a label is drawn whole is
/// measured with the real fonts by the golden harness
/// (`tom_webwork_app/test/goldens/support/text_fit_check.dart`), since the
/// test font here draws every glyph as a square one font size wide.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = 'b1300000-0000-4000-8000-000000000001';
const idText = 'b1300000-0000-4000-8000-000000000002';
const idTodos = 'b1300000-0000-4000-8000-000000000003';
const locator = '/docs/handbook.webwork';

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

WebworkDocument _doc() => WebworkDocument.of(rootId: idRoot, sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Handbook',
        type: WebworkSectionType.container,
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: idText)),
          WebworkChild(ref: WebworkRef(sectionId: idTodos)),
        ],
      ),
      WebworkSection(
        id: idText,
        headline: 'Quarterly plan',
        type: WebworkSectionType.text,
        content: const {
          'blocks': [
            {
              'id': 'blk-a',
              'type': 'paragraph',
              'data': {
                'delta': [
                  {'insert': 'The first paragraph of the quarterly plan'},
                ],
              },
            },
          ],
        },
      ),
      WebworkSection(
        id: idTodos,
        headline: 'Launch tasks',
        type: WebworkSectionType.todo,
        content: const {
          'items': [
            {'id': 't-1', 'title': 'Draft the budget'},
            {
              'id': 't-2',
              'title': 'Pick a name',
              'status': 'decision-needed',
            },
          ],
        },
      ),
    ]);

WebworkAppState _app() {
  final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    annotations: WebworkAnnotationController(
      settings: WebworkCollaborationSettings(),
      createStore: (scope, backend, form) => WebworkAnnotationStoreResult(store),
    ),
  );
  app.annotationEditors.todoBuilder = (context, data) =>
      Text(data.todo.title, key: Key('todo-row-${data.todo.id}'));
  app.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: _doc()),
  );
  return app;
}

Future<void> _pump(
  WidgetTester tester,
  WebworkAppState app,
  double width,
  Widget panel,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: WebworkAppScope(
        state: app,
        child: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, height: 700, child: panel),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Every [Text] under [finder] is laid out on one line.
void _expectOneLine(WidgetTester tester, Finder finder) {
  final texts = tester
      .widgetList<Text>(find.descendant(of: finder, matching: find.byType(Text)))
      .toList();
  expect(texts, isNotEmpty, reason: '$finder draws no text');
  for (final text in texts) {
    expect(text.maxLines, 1, reason: '"${text.data}" may wrap');
  }
}

void main() {
  const width = WebworkWorkspaceController.defaultSidePanelWidth;

  testWidgets('B13-1: the annotation panel is titled by the section and says '
      'its anchor on a line of its own, neither cut [1013]', (tester) async {
    final app = _app();
    addTearDown(app.dispose);
    app.setBlockSelection(const WebworkBlockSelection(
      documentLocator: locator,
      sectionId: idText,
      blockId: 'blk-a',
    ));
    await _pump(
      tester,
      app,
      width,
      const WebworkSectionAnnotationPanel(
        documentLocator: locator,
        sectionId: idText,
      ),
    );

    final title = find.byKey(const Key('webwork-annotation-title'));
    expect(tester.widget<Text>(title).data, 'Quarterly plan');
    final anchor = find.byKey(const Key('webwork-annotation-anchor'));
    expect(tester.widget<Text>(anchor).data,
        'Anchors on “The first paragraph of the quarterly plan”');
    // The anchor line is below the title and its actions, not beside them.
    final add = find.byKey(const Key('webwork-annotation-add-comment'));
    expect(tester.getTopLeft(anchor).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(add).dy - 1));
  });

  testWidgets('B13-2: a section with no headline is titled as untitled '
      '[1013]', (tester) async {
    final app = _app();
    addTearDown(app.dispose);
    app.workspace.documents[locator]!.updateHeadline(idText, '');
    await _pump(
      tester,
      app,
      width,
      const WebworkSectionAnnotationPanel(
        documentLocator: locator,
        sectionId: idText,
      ),
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('webwork-annotation-title')))
          .data,
      'Untitled section',
    );
  });

  testWidgets('B13-3: the Boards filters wrap, each choice on one line, '
      'and still filter [1013]', (tester) async {
    final app = _app();
    addTearDown(app.dispose);
    await _pump(tester, app, width, const WebworkBoardsPanel());

    final filters = find.byKey(const Key('webwork-boards-filters'));
    expect(tester.widget(filters), isA<Wrap>());
    for (final key in [
      'webwork-boards-status',
      'webwork-boards-priority',
      'webwork-boards-due',
    ]) {
      expect(find.descendant(of: filters, matching: find.byKey(Key(key))),
          findsOneWidget);
      _expectOneLine(tester, find.byKey(Key(key)));
    }
    _expectOneLine(tester, find.byKey(const Key('webwork-boards-category')));

    await tester.tap(find.byKey(const Key('webwork-boards-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('decision-needed').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-boards-todo-t-2')), findsOneWidget);
    expect(find.byKey(const Key('webwork-boards-todo-t-1')), findsNothing);
  });
}
