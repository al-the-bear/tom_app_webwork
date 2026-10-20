/// woneqr35 item 3 — the annotation panel's orphan check is
/// `webworkSectionHasBlock`, exhaustive over the section types.
///
/// The panel used to ask a second resolver that had no `dataset` entry and
/// read a missing type as "anchors nothing", so a comment on a dataset record
/// that was still there showed as orphaned. And an annotation on a section
/// that has been deleted stays in the store and in the panel, degraded (D2
/// §4.2: stores never auto-delete).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = 'a3500000-0000-4000-8000-000000000101';
const idText = 'a3500000-0000-4000-8000-000000000102';
const idDataset = 'a3500000-0000-4000-8000-000000000103';
const locator = '/docs/woneqr35.webwork.kdbx';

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
        headline: 'Root',
        type: WebworkSectionType.container,
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: idText)),
          WebworkChild(ref: WebworkRef(sectionId: idDataset)),
        ],
      ),
      WebworkSection(
        id: idText,
        headline: 'Chapter',
        type: WebworkSectionType.text,
        content: {
          'format': webworkDocFormat,
          'blocks': [
            {
              'type': 'paragraph',
              'id': 'blk-1',
              'data': {
                'delta': [
                  {'insert': 'a paragraph'},
                ],
              },
            },
          ],
        },
      ),
      WebworkSection(
        id: idDataset,
        headline: 'Customers',
        type: WebworkSectionType.dataset,
        content: {
          'schema': [
            {'name': 'name', 'type': 'text'},
          ],
          'records': [
            {'id': '00000000-0000-4000-8000-0000000000e1', 'name': 'Acme'},
            {'id': '00000000-0000-4000-8000-0000000000e3'},
          ],
        },
      ),
    ]);

({WebworkAppState app, _MemoryStore store, WebworkDocument doc}) _harness() {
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
      createStore: (scope, backend, form) =>
          WebworkAnnotationStoreResult(store),
    ),
  );
  final doc = _doc();
  app.workspace
      .openDocument(WebworkOpenDocument(locator: locator, document: doc));
  return (app: app, store: store, doc: doc);
}

Future<void> _open(
    WidgetTester tester, WebworkAppState app, String sectionId) async {
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: app,
      child: Scaffold(
        body: SizedBox(
          width: 360,
          child: WebworkSectionAnnotationPanel(
            documentLocator: locator,
            sectionId: sectionId,
          ),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

WebworkComment _comment(String id, String blockId) => WebworkComment(
      id: id,
      created: DateTime.utc(2026, 10, 2),
      author: 'alexis',
      body: 'remark $id',
      blockId: blockId,
    );

void main() {
  testWidgets(
      'WONEQR35-UI-1: a comment on a dataset record that is there is '
      'anchored, one on a record that is gone is orphaned [1002]',
      (tester) async {
    final h = _harness();
    await h.store.addComment(idDataset, _comment('c-there', '00000000-0000-4000-8000-0000000000e1'));
    await h.store.addComment(idDataset, _comment('c-empty', '00000000-0000-4000-8000-0000000000e3'));
    await h.store.addComment(idDataset, _comment('c-gone', 'r-gone'));
    await _open(tester, h.app, idDataset);

    for (final id in ['c-there', 'c-empty']) {
      expect(find.byKey(Key('webwork-anchor-block-$id')), findsOneWidget,
          reason: id);
      expect(find.byKey(Key('webwork-anchor-orphaned-$id')), findsNothing,
          reason: id);
    }
    expect(find.byKey(const Key('webwork-anchor-orphaned-c-gone')),
        findsOneWidget);
    expect(find.text('remark c-gone'), findsOneWidget);
    h.app.dispose();
  });

  testWidgets(
      'WONEQR35-UI-2: deleting the section keeps its annotation in the store '
      'and in the panel, degraded [1002]', (tester) async {
    final h = _harness();
    await h.store.addComment(idText, _comment('c1', 'blk-1'));
    await _open(tester, h.app, idText);
    expect(find.byKey(const Key('webwork-anchor-block-c1')), findsOneWidget);

    h.doc.deleteSection(idText);
    await _open(tester, h.app, idText);

    expect(h.store.annotationsFor(idText).comments.single.blockId, 'blk-1');
    expect(find.text('remark c1'), findsOneWidget);
    expect(
        find.byKey(const Key('webwork-anchor-orphaned-c1')), findsOneWidget);
    h.app.dispose();
  });
}
