/// woneqr24 item 4 — annotations follow extraction, and come back on inline.
///
/// D5 §1.1: "annotations anchored to extracted blocks re-anchor to the new
/// section; section-level annotations of the host stay with the host". Until
/// this, a comment on an extracted paragraph stayed in the host's bucket,
/// naming a block the host no longer held, and showed at section level on the
/// host — beside a reference to the paragraph it was about.
///
/// What is pinned here is core's half: where each annotation goes, that each
/// move is two reversible edits one history group can hold with the
/// operation, and that a refused store write stops the follow without
/// leaving a comment half-moved. The shell's half — one undo entry for the
/// whole gesture, the failure reported — is `woneqr24_annotations_follow_test`
/// in `tom_webwork_ui`.
library;

import 'package:tom_core_calendar/tom_core_calendar.dart';
import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const idRoot = '24400000-0000-4000-8000-000000000001';
const idHost = '24400000-0000-4000-8000-000000000002';
const idNew = '24400000-0000-4000-8000-000000000003';

final t0 = DateTime.utc(2026, 10, 4, 9);
final later = DateTime.utc(2026, 10, 4, 10);

final class MemoryStore extends WebworkAnnotationStoreBase {
  MemoryStore() : scope = const WebworkAnnotationScope('/folder');

  @override
  final WebworkAnnotationScope scope;

  /// Section ids whose bucket refuses a new comment.
  final Set<String> refuseAddTo = {};

  /// Comment ids whose removal from the host's bucket is refused.
  final Set<String> refuseRemoveOf = {};

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}

  @override
  Future<void> addComment(String sectionId, WebworkComment c) {
    if (refuseAddTo.contains(sectionId)) {
      throw StateError('the backend refused the write');
    }
    return super.addComment(sectionId, c);
  }

  @override
  Future<void> removeComment(String sectionId, String commentId) {
    if (sectionId == idHost && refuseRemoveOf.contains(commentId)) {
      throw StateError('the backend refused the removal');
    }
    return super.removeComment(sectionId, commentId);
  }
}

Map<String, Object?> paragraph(String id, String text) => {
      'id': id,
      'type': 'paragraph',
      'data': {
        'delta': [
          {'insert': text},
        ],
      },
    };

WebworkDocument documentWith(WebworkSection host) =>
    WebworkDocument(rootId: idRoot)
      ..attachSection(WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: [WebworkChild(ref: WebworkRef.section(host.id))],
      ))
      ..attachSection(host);

WebworkSection textHost() => WebworkSection(
      id: idHost,
      headline: 'Host',
      type: WebworkSectionType.text,
      content: {
        'format': webworkDocFormat,
        'blocks': [
          paragraph('keep', 'Stays here'),
          paragraph('go', 'Moves out'),
          paragraph('go2', 'Moves out too'),
        ],
      },
    );

WebworkSection sheetHost() => WebworkSection(
      id: idHost,
      headline: 'Sheet',
      type: WebworkSectionType.spreadsheet,
      content: {
        'cells': {
          'A1': {'value': 'Label'},
          'B2': {'value': 1},
          'C3': {'value': 2},
          'D4': {'value': 3},
        },
      },
    );

WebworkComment comment(String id, String? blockId, {String? replyTo}) =>
    WebworkComment(
      id: id,
      created: t0,
      author: 'ada',
      blockId: blockId,
      body: 'about $id',
      replyTo: replyTo,
    );

WebworkAnnotatedTodo anchoredTodo(String id, String? blockId) =>
    WebworkAnnotatedTodo(
      todo: TomTodo(id: id, title: 'Check $id'),
      envelope: WebworkAnnotationEnvelope(
        created: t0,
        author: 'ada',
        blockId: blockId,
      ),
    );

String Function() counter() {
  var next = 0;
  return () => 'm${next++}';
}

/// Extracts [selection] from the host and follows its annotations, both in one
/// history group, as the shell does.
Future<(WebworkExtraction, WebworkAnnotationFollow)> extractAndFollow(
  WebworkDocument d,
  MemoryStore store,
  WebworkSelection selection, {
  WebworkSectionType target = WebworkSectionType.text,
  WebworkUndoStack? history,
}) async {
  final host = d.sections[idHost]!;
  final before = host.clone();
  Future<(WebworkExtraction, WebworkAnnotationFollow)> run() async {
    final result = webworkExtractSelection(
      host: host,
      selection: selection,
      target: target,
      newSectionId: idNew,
      newId: counter(),
    );
    final followed = await webworkFollowExtraction(
      store,
      hostBefore: before,
      host: host,
      selection: selection,
      extraction: result,
      author: 'grace',
      now: later,
    );
    if (history != null) followed.edits.forEach(history.recordAnnotation);
    return (result, followed);
  }

  return history == null ? run() : history.group('Extract to section', run);
}

List<String?> anchors(MemoryStore store, String sectionId) => [
      for (final c in store.annotationsFor(sectionId).comments) c.blockId,
    ];

List<String> ids(MemoryStore store, String sectionId) => [
      for (final c in store.annotationsFor(sectionId).comments) c.id,
    ];

void main() {
  late MemoryStore store;

  setUp(() async {
    store = MemoryStore();
    await store.load();
  });

  group('WONEQR24-X extraction', () {
    test('WONEQR24-X1: a comment on a moved block moves with it and keeps '
        'its anchor; the rest stay with the host [1004]', () async {
      final d = documentWith(textHost());
      await store.addComment(idHost, comment('on-go', 'go'));
      await store.addComment(idHost, comment('on-keep', 'keep'));
      await store.addComment(idHost, comment('on-section', null));
      await store.addTodo(idHost, anchoredTodo('t-go2', 'go2'));

      final (_, followed) =
          await extractAndFollow(d, store, const WebworkBlockRange(1, 2));

      expect(followed.failed, isFalse);
      expect(followed.moved, 2);
      expect(ids(store, idNew), ['on-go']);
      expect(anchors(store, idNew), ['go']);
      expect(store.annotationsFor(idNew).todos.single.envelope.blockId, 'go2');
      expect(ids(store, idHost), ['on-keep', 'on-section'],
          reason: 'a kept block and the section itself stay (§1.1)');
      expect(store.annotationsFor(idHost).todos, isEmpty);
    });

    test('WONEQR24-X2: a moved annotation is stamped, so a merge does not '
        'lose the move to a stale copy (D11 §7.2) [1004]', () async {
      final d = documentWith(textHost());
      await store.addComment(idHost, comment('on-go', 'go'));
      await store.addTodo(idHost, anchoredTodo('t-go', 'go'));
      await extractAndFollow(d, store, const WebworkBlockRange(1, 1));

      final moved = store.annotationsFor(idNew).comments.single;
      expect(moved.updated, later);
      expect(moved.editedBy, 'grace',
          reason: 'the move is an edit, so it names its editor (§8.1 rule 7)');
      final todo = store.annotationsFor(idNew).todos.single;
      expect(todo.envelope.updated, later);
      expect(todo.envelope.editedBy, 'grace');
      expect(todo.envelope.author, isNot('grace'),
          reason: 'and the author stays who wrote it');
    });

    test('WONEQR24-X3: a reply goes where its thread root goes [1004]',
        () async {
      final d = documentWith(textHost());
      await store.addComment(idHost, comment('root', 'go'));
      await store.addComment(idHost, comment('reply', null, replyTo: 'root'));
      await extractAndFollow(d, store, const WebworkBlockRange(1, 1));

      expect(ids(store, idNew), ['root', 'reply']);
      expect(anchors(store, idNew), ['go', 'go']);
      expect(ids(store, idHost), isEmpty);
    });

    test('WONEQR24-X4: undo returns block and comment in one step; redo moves '
        'both again [1004]', () async {
      final d = documentWith(textHost());
      final history = WebworkUndoStack(d);
      addTearDown(history.dispose);
      await store.addComment(idHost, comment('on-go', 'go'));

      await extractAndFollow(d, store, const WebworkBlockRange(1, 1),
          history: history);
      expect(history.undoCount, 1, reason: 'one entry for the gesture');

      await history.undo();
      expect(d.sections.containsKey(idNew), isFalse);
      expect(
          (d.sections[idHost]!.content['blocks'] as List)
              .map((b) => (b as Map)['id']),
          ['keep', 'go', 'go2']);
      expect(ids(store, idHost), ['on-go']);
      expect(anchors(store, idHost), ['go']);
      expect(store.annotationsFor(idNew).isEmpty, isTrue);

      await history.redo();
      expect(d.sections.containsKey(idNew), isTrue);
      expect(ids(store, idNew), ['on-go']);
      expect(ids(store, idHost), isEmpty);
    });

    test('WONEQR24-X5: a sheet anchor moves by the range offset [1004]',
        () async {
      final d = documentWith(sheetHost());
      await store.addComment(idHost, comment('on-c3', 'C3'));
      await store.addComment(idHost, comment('on-b2', 'B2'));
      await store.addComment(idHost, comment('on-d4', 'D4'));
      await store.addComment(idHost, comment('on-a1', 'A1'));

      await extractAndFollow(
        d,
        store,
        WebworkCellRange(CellRect.parse('B2:C3')),
        target: WebworkSectionType.spreadsheet,
      );

      // B2 is the range's top-left and lands on A1.
      expect({
        for (final c in store.annotationsFor(idNew).comments) c.id: c.blockId,
      }, {'on-c3': 'B2', 'on-b2': 'A1'});
      expect(ids(store, idHost), ['on-d4', 'on-a1'],
          reason: 'cells outside the range stay, the section cell included');
      for (final c in store.annotationsFor(idNew).comments) {
        expect(webworkSectionHasBlock(d.sections[idNew]!, c.blockId!), isTrue,
            reason: '${c.id} names a cell the new sheet holds');
      }
    });

    test('WONEQR24-X6: a unit that changes type anchors on the new section '
        'as a whole [1004]', () async {
      final d = documentWith(textHost());
      await store.addComment(idHost, comment('on-go', 'go'));
      await extractAndFollow(d, store, const WebworkBlockRange(1, 1),
          target: WebworkSectionType.todo);
      expect(ids(store, idNew), ['on-go']);
      expect(anchors(store, idNew), [null],
          reason: 'the block became an item under a new id');

      final sheet = documentWith(sheetHost());
      final other = MemoryStore();
      await other.load();
      await other.addComment(idHost, comment('on-c3', 'C3'));
      await extractAndFollow(
        sheet,
        other,
        WebworkCellRange(CellRect.parse('B2:C3')),
        target: WebworkSectionType.text,
      );
      expect(anchors(other, idNew), [null], reason: 'a table has no cells');
    });

    test('WONEQR24-X7: into a container, the comment lands on the text child '
        'that holds the blocks [1004]', () async {
      final d = documentWith(textHost());
      await store.addComment(idHost, comment('on-go', 'go'));
      await extractAndFollow(d, store, const WebworkBlockRange(1, 1),
          target: WebworkSectionType.container);
      final child = d.sections[idNew]!.children.single.ref.sectionId;
      expect(ids(store, child), ['on-go']);
      expect(anchors(store, child), ['go']);
    });

    test('WONEQR24-X8: a refused write stops the follow, reports it, and '
        'leaves no comment half-moved [1004]', () async {
      final d = documentWith(textHost());
      await store.addComment(idHost, comment('first', 'go'));
      await store.addComment(idHost, comment('second', 'go2'));
      store.refuseRemoveOf.add('second');

      final (result, followed) =
          await extractAndFollow(d, store, const WebworkBlockRange(1, 2));

      expect(d.sections[idNew], same(result.section),
          reason: 'the extraction stands');
      expect(followed.failed, isTrue);
      expect(followed.error, isA<StateError>());
      expect(followed.failedSectionId, idHost);
      expect(followed.moved, 1);
      expect(ids(store, idNew), ['first'],
          reason: 'the copy of "second" was taken back out');
      expect(ids(store, idHost), ['second']);

      final notice = webworkAnnotationFollowNotice(
        scope: store.scope.folder,
        sectionId: followed.failedSectionId!,
        label: 'Extract to section',
        moved: followed.moved,
        error: followed.error!,
      );
      expect(notice.message, contains('1 annotation was moved'));
      expect(notice.message, isNot(contains('about second')),
          reason: 'D3 §7.1: no annotation content in a log');
    });

    test('WONEQR24-X9: a refused first write moves nothing [1004]', () async {
      final d = documentWith(textHost());
      await store.addComment(idHost, comment('first', 'go'));
      store.refuseAddTo.add(idNew);
      final (_, followed) =
          await extractAndFollow(d, store, const WebworkBlockRange(1, 1));
      expect(followed.failed, isTrue);
      expect(followed.failedSectionId, idNew);
      expect(followed.edits, isEmpty);
      expect(ids(store, idHost), ['first']);
    });
  });

  group('WONEQR24-X inline', () {
    Future<WebworkAnnotationFollow> inline(
      WebworkDocument d, {
      WebworkInlineMode mode = WebworkInlineMode.move,
    }) async {
      final host = d.sections[idHost]!;
      final before = host.clone();
      final part = d.sections[idNew]!.clone();
      final result = webworkInlineEmbedded(
        host: host,
        ref: const WebworkRef.section(idNew),
        newId: counter(),
        mode: mode,
      );
      return webworkFollowInline(
        store,
        part: part,
        hostBefore: before,
        host: host,
        ref: const WebworkRef.section(idNew),
        result: result,
        author: 'grace',
        now: later,
      );
    }

    test('WONEQR24-X10: inline brings the comments home, anchors and '
        'section-level ones alike [1004]', () async {
      final d = documentWith(textHost());
      await store.addComment(idHost, comment('on-go', 'go'));
      await extractAndFollow(d, store, const WebworkBlockRange(1, 1));
      await store.addComment(idNew, comment('on-part', null));
      await store.addAppointment(
        idNew,
        CalendarAppointment(
          id: 'ap',
          title: 'Review',
          allDay: true,
          start: DateTime.utc(2026, 10, 5),
          end: DateTime.utc(2026, 10, 5),
        ),
      );

      final followed = await inline(d);

      expect(followed.failed, isFalse);
      expect(d.sections.containsKey(idNew), isFalse);
      expect({
        for (final c in store.annotationsFor(idHost).comments) c.id: c.blockId,
      }, {'on-go': 'go', 'on-part': null});
      expect(store.annotationsFor(idHost).appointments.single.id, 'ap',
          reason: 'the section it was on is gone');
      expect(store.annotationsFor(idNew).isEmpty, isTrue);
    });

    test('WONEQR24-X11: a part that stays keeps its annotations [1004]',
        () async {
      final d = documentWith(textHost());
      await store.addComment(idHost, comment('on-go', 'go'));
      await extractAndFollow(d, store, const WebworkBlockRange(1, 1));
      final followed = await inline(d, mode: WebworkInlineMode.copy);
      expect(followed.edits, isEmpty);
      expect(ids(store, idNew), ['on-go']);
    });

    test('WONEQR24-X12: a sheet anchor comes back by the offset of the cell '
        'that held the place [1004]', () async {
      final d = documentWith(sheetHost());
      await store.addComment(idHost, comment('on-c3', 'C3'));
      await extractAndFollow(
        d,
        store,
        WebworkCellRange(CellRect.parse('B2:C3')),
        target: WebworkSectionType.spreadsheet,
      );
      expect(anchors(store, idNew), ['B2']);

      await inline(d);
      expect(anchors(store, idHost), ['C3']);
      expect(webworkSectionHasBlock(d.sections[idHost]!, 'C3'), isTrue);
    });
  });
}
