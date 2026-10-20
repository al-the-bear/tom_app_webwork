/// woneqr24 item 4 — the shell half: an extraction and the annotations that
/// follow it are **one** history entry, and a store that refuses a move is
/// reported without undoing the extraction.
///
/// Where each annotation goes is pinned in core
/// (`woneqr24_annotations_follow_extraction_test`). What only the shell has
/// is the gesture: the icon bar's Extract runs the operation and the follow
/// inside the document's `WebworkUndoStack.group`, so Undo returns block and
/// comment together; and the failure reaches the folder's notice queue, the
/// surface every other annotation write failure uses.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '24410000-0000-4000-8000-000000000001';
const idText = '24410000-0000-4000-8000-000000000002';
const locator = '/docs/woneqr24.webwork';

final class _MemoryStore extends WebworkAnnotationStoreBase {
  _MemoryStore(this.scope);

  @override
  final WebworkAnnotationScope scope;

  /// When set, a comment may be written only to the host's bucket.
  bool refuseOthers = false;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}

  @override
  Future<void> addComment(String sectionId, WebworkComment c) {
    if (refuseOthers && sectionId != idText) {
      throw StateError('the backend refused the write');
    }
    return super.addComment(sectionId, c);
  }
}

Map<String, Object?> _paragraph(String id, String text) => {
      'id': id,
      'type': 'paragraph',
      'data': {
        'delta': [
          {'insert': text},
        ],
      },
    };

WebworkDocument _doc() => WebworkDocument.of(rootId: idRoot, sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Handbook',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef.section(idText))],
      ),
      WebworkSection(
        id: idText,
        headline: 'Chapter 1',
        type: WebworkSectionType.text,
        content: {
          'format': webworkDocFormat,
          'blocks': [
            _paragraph('b1', 'Kickoff'),
            _paragraph('b2', 'Middle'),
          ],
        },
      ),
    ]);

WebworkComment _comment(String id, String? blockId) => WebworkComment(
      id: id,
      created: DateTime.utc(2026, 10, 4),
      author: 'ada',
      body: 'about $id',
      blockId: blockId,
    );

Future<
    ({
      WebworkAppState app,
      _MemoryStore store,
      WebworkDocument doc,
      TomInMemoryDiagnostics log,
    })> _open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1600, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
  final log = TomInMemoryDiagnostics();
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
      diagnostics: log,
      createStore: (scope, backend, form) =>
          WebworkAnnotationStoreResult(store),
    ),
  );
  addTearDown(app.dispose);
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: app,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    ),
  ));
  final doc = _doc();
  app.workspace
      .openDocument(WebworkOpenDocument(locator: locator, document: doc));
  app.workspace.openSection(locator: locator, sectionId: idText);
  await app.annotations!.retain(locator);
  await store.addComment(idText, _comment('on-b1', 'b1'));
  await store.addComment(idText, _comment('on-section', null));
  await tester.pumpAndSettle();
  return (app: app, store: store, doc: doc, log: log);
}

/// Extracts the first block — the one the dialog starts on.
Future<String> _extract(WidgetTester t, WebworkDocument doc) async {
  final button = find.byKey(const Key('webwork-action-webwork.extract'));
  await t.ensureVisible(button);
  await t.pumpAndSettle();
  await t.tap(button);
  await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('webwork-extract-confirm')));
  await t.pumpAndSettle();
  return doc.sections[idText]!.children.single.ref.sectionId;
}

List<String> _ids(_MemoryStore store, String sectionId) => [
      for (final c in store.annotationsFor(sectionId).comments) c.id,
    ];

void main() {
  testWidgets('WONEQR24-X13: Extract moves the comment on the block with it, '
      'and one Undo returns both [1004]', (tester) async {
    final h = await _open(tester);
    final created = await _extract(tester, h.doc);

    expect(_ids(h.store, created), ['on-b1']);
    expect(h.store.annotationsFor(created).comments.single.blockId, 'b1');
    expect(_ids(h.store, idText), ['on-section'],
        reason: 'a section-level annotation stays with the host (§1.1)');
    expect(h.app.undoFor(locator)!.undoCount, 1,
        reason: 'one entry for the extraction and the move');

    await h.app.undo(locator);
    await tester.pumpAndSettle();

    expect(h.doc.sections.containsKey(created), isFalse);
    expect(
        (h.doc.sections[idText]!.content['blocks'] as List)
            .map((b) => (b as Map)['id']),
        ['b1', 'b2']);
    expect(_ids(h.store, idText), unorderedEquals(['on-b1', 'on-section']));
    expect(h.store.annotationsFor(created).isEmpty, isTrue);

    await h.app.redo(locator);
    await tester.pumpAndSettle();
    expect(h.doc.sections.containsKey(created), isTrue);
    expect(_ids(h.store, created), ['on-b1']);
  });

  testWidgets('WONEQR24-X14: a store that refuses the move is reported, and '
      'the extraction stands [1004]', (tester) async {
    final h = await _open(tester);
    h.store.refuseOthers = true;

    final created = await _extract(tester, h.doc);

    expect(h.doc.sections.containsKey(created), isTrue,
        reason: 'the extraction is not undone by a store failure');
    expect((h.doc.sections[idText]!.content['blocks'] as List).first,
        containsPair('type', webworkEmbedBlockType));
    expect(_ids(h.store, idText), ['on-b1', 'on-section'],
        reason: 'the comment is kept where it was');
    expect(h.store.annotationsFor(created).isEmpty, isTrue);

    // Reported where every annotation write failure is: the folder's log
    // and notice queue, which the shell shows as a snack bar once the
    // extraction's own notice has gone.
    final follow = [
      for (final event in h.log.events)
        if (event.operation == 'annotation.follow') event,
    ];
    expect(follow, hasLength(1));
    expect(follow.single.fields['section'], created);
    tester
        .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))
        .hideCurrentSnackBar();
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key('webwork-annotation-notice')),
        matching: find.textContaining('refused to move an annotation'),
      ),
      findsOneWidget,
    );

    // The step is still one entry, and undoing it undoes the extraction.
    expect(h.app.undoFor(locator)!.undoCount, 1);
    await h.app.undo(locator);
    await tester.pumpAndSettle();
    expect(h.doc.sections.containsKey(created), isFalse);
  });

  testWidgets('WONEQR24-X15: Inline brings the comment home in one entry '
      '[1004]', (tester) async {
    final h = await _open(tester);
    final created = await _extract(tester, h.doc);
    expect(_ids(h.store, created), ['on-b1']);

    final button = find.byKey(const Key('webwork-action-webwork.inline'));
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-inline-move')));
    await tester.pumpAndSettle();

    expect(h.doc.sections.containsKey(created), isFalse);
    expect(_ids(h.store, idText), unorderedEquals(['on-b1', 'on-section']));
    expect(
        h.store.annotationsFor(idText).comments
            .firstWhere((c) => c.id == 'on-b1')
            .blockId,
        'b1');
    expect(h.app.undoFor(locator)!.undoCount, 2,
        reason: 'the extraction and the inline, one entry each');
  });
}
