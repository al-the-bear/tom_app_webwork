/// woneprpc10 — D8 §3.4 item promotion, and the D5 §2 matrix row behind it.
///
/// `webworkExtractToEmbedded` had no callers at all: the §2 type matrix was a table
/// with no implementation behind any row. This is the first one, and the tests
/// are about the three things that make it an *extraction* rather than a
/// bespoke copy — the items move, the host gains an embedded `$ref`, and both
/// arrive as one undo entry — plus the one place the spec asks for something
/// the model cannot express.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idTodos = '11111111-1111-4111-8111-111111111111';
const idNew = '22222222-2222-4222-8222-222222222222';

const codec = WebworkTodoCodec();

WebworkDocument documentWith({List<Map<String, Object?>>? items}) {
  final document = WebworkDocument(rootId: idRoot)
    ..attachSection(WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [const WebworkChild(ref: WebworkRef(sectionId: idTodos))],
    ))
    ..attachSection(WebworkSection(
      id: idTodos,
      headline: 'Sprint',
      type: WebworkSectionType.todo,
      content: {
        'items': items ??
            [
              {'id': 'i1', 'title': 'Write the spec', 'status': 'not-started'},
              {
                'id': 'i2',
                'title': 'Ship it',
                'status': 'completed',
                'priority': 'high',
                'due': '2026-08-10',
                'estimate': 'PT2H',
              },
              {'id': 'i3', 'title': 'Celebrate', 'status': 'not-started'},
            ],
      },
    ));
  return document;
}

WebworkSection hostOf(WebworkDocument d) => d.sections[idTodos]!;
List<TomItem> itemsOf(WebworkSection s) => codec.listFromSection(s).items;

/// The seam this operation exists to reuse (D5 §2), reduced to a counter.
class _Recorder implements WebworkMutationRecorder {
  final List<WebworkMutation> recorded = [];

  @override
  void record(WebworkMutation mutation) => recorded.add(mutation);

  @override
  void recordAnnotation(WebworkAnnotationEdit edit) =>
      throw UnsupportedError('no annotation is recorded in this test');

  @override
  Future<T> group<T>(String label, Future<T> Function() body) => body();
}

void main() {
  group('WONEPRPC10 — the items MOVE, and the host references them', () {
    test('WONEPRPC10-1: the promoted item leaves the list and arrives intact',
        () {
      final document = documentWith();
      final host = hostOf(document);

      final result = webworkPromoteTodoItems(
        host: host,
        itemIds: const ['i2'],
        newSectionId: idNew,
      );

      expect(itemsOf(host).map((i) => i.id), ['i1', 'i3'],
          reason: '§3.4: extraction MOVES the items — a stub left behind would '
              'be a second copy of the same todo');
      final promoted = itemsOf(result.section).single;
      expect(promoted.id, 'i2',
          reason: 'ids are retained, which is what keeps every anchor and '
              'annotation pointing at it still valid');
      expect(promoted.headline, 'Ship it');
      expect(promoted.priority, TomTodoPriority.high);
      expect(promoted.due, DateTime.utc(2026, 8, 10));
      expect(promoted.estimate, 'PT2H');
      expect(promoted.status, TomTodoStatus.completed);
    });

    test('WONEPRPC10-2: the host gains an EMBEDDED ref to the new section', () {
      final document = documentWith();
      webworkPromoteTodoItems(
        host: hostOf(document),
        itemIds: const ['i1'],
        newSectionId: idNew,
      );

      final child = hostOf(document).children.single;
      expect(child.ref.sectionId, idNew);
      expect(child.ref.isInternal, isTrue);
      expect(child.embedded, isTrue,
          reason: 'D5 §2: the result stays in place as an *embedded* section — '
              'a plain reference would make it a transclusion instead');
      expect(document.sections[idNew], isNotNull);
    });

    test('WONEPRPC10-3: the headline is the first item\'s title, capped at 80',
        () {
      final long = 'x' * 120;
      final document = documentWith(items: [
        {'id': 'i1', 'title': long},
        {'id': 'i2', 'title': 'Second'},
      ]);

      final result = webworkPromoteTodoItems(
        host: hostOf(document),
        itemIds: const ['i2', 'i1'],
        newSectionId: idNew,
      );

      expect(result.section.headline.length, 80);
      expect(result.section.headline, 'x' * 80,
          reason: '"the first item" is first in BODY order, not in whatever '
              'order the caller passed the ids');
    });

    test('WONEPRPC10-4: promoting several items keeps their body order', () {
      final document = documentWith();
      final result = webworkPromoteTodoItems(
        host: hostOf(document),
        itemIds: const ['i3', 'i1'],
        newSectionId: idNew,
      );

      expect(itemsOf(result.section).map((i) => i.id), ['i1', 'i3']);
      expect(itemsOf(hostOf(document)).map((i) => i.id), ['i2'],
          reason: 'the selection "need not be contiguous" (D5 §1.2)');
    });
  });

  group('WONEPRPC10 — one undo entry, through the D5 §2 path', () {
    test('WONEPRPC10-5: the recorder receives exactly one entry', () {
      final document = documentWith();
      final recorder = _Recorder();
      document.recorder = recorder;

      webworkPromoteTodoItems(
        host: hostOf(document),
        itemIds: const ['i2'],
        newSectionId: idNew,
      );

      expect(recorder.recorded, hasLength(1),
          reason: 'three writes — the removal, the new section, the host slot '
              '— and one gesture');
    });

    test('WONEPRPC10-6: undoing it restores the list, the slot and the section',
        () async {
      final document = documentWith();
      final host = hostOf(document);
      final before = Map<String, Object?>.of(host.content);
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);

      webworkPromoteTodoItems(
        host: host,
        itemIds: const ['i2'],
        newSectionId: idNew,
      );
      expect(stack.undoCount, 1);

      await stack.undo();

      expect(host.content, before,
          reason: 'the item is back where it was, in the order it was in');
      expect(host.children, isEmpty, reason: 'and the slot is gone');
      expect(document.sections.containsKey(idNew), isFalse,
          reason: 'and so is the section — a partial undo would leave an '
              'orphan nothing references');
    });
  });

  group('WONEPRPC10 — the §2 matrix row', () {
    test('WONEPRPC10-7: todo → todo is verbatim', () {
      final document = documentWith();
      final result = webworkPromoteTodoItems(
        host: hostOf(document),
        itemIds: const ['i2'],
        newSectionId: idNew,
      );

      expect(result.section.type, WebworkSectionType.todo);
      expect(result.lossyItems, isEmpty);
    });

    test('WONEPRPC10-8: todo → text is one CHECKBOX block per item, carrying '
        'the §3.1 projection', () {
      final document = documentWith();
      final result = webworkPromoteTodoItems(
        host: hostOf(document),
        itemIds: const ['i1', 'i2'],
        newSectionId: idNew,
        target: WebworkTodoExtractionTarget.text,
        newBlockId: () => 'b',
      );

      expect(result.section.type, WebworkSectionType.text);
      final blocks = result.section.content['blocks'] as List;
      expect(blocks, hasLength(2));
      expect((blocks.first as Map)['type'], 'todo_list',
          reason: 'D5 §2 says checkbox block; D6 §2.2 names it todo_list');
      expect(((blocks[1] as Map)['data'] as Map)['checked'], isTrue,
          reason: 'the done state survives as the box, not as prose');

      // The facets a paragraph cannot hold structurally are still *rendered*,
      // by the one function that decides how a todo reads.
      final text = webworkSectionPlainText(result.section);
      expect(text, contains('Ship it (high, due 2026-08-10, PT2H)'));
      expect(result.lossyItems, isEmpty,
          reason: '§3.1 is the normative lossy path and it renders every facet '
              'there is — nothing was dropped in silence');
    });

    test('WONEPRPC10-9: todo → calendar dates each appointment from its due',
        () {
      final document = documentWith();
      final result = webworkPromoteTodoItems(
        host: hostOf(document),
        itemIds: const ['i2'],
        newSectionId: idNew,
        target: WebworkTodoExtractionTarget.calendar,
      );

      expect(result.section.type, WebworkSectionType.calendar);
      final appointment = const WebworkCalendarCodec()
          .appointmentsFromSection(result.section)
          .single;
      expect(appointment.id, 'i2');
      expect(appointment.allDay, isTrue);
      expect(appointment.start, DateTime.utc(2026, 8, 10));
      expect(appointment.end, DateTime.utc(2026, 8, 10),
          reason: 'D9 §9: start = end = due for an all-day appointment');
    });

    test('WONEPRPC10-10: an undated item refuses the whole calendar promotion',
        () {
      final document = documentWith();
      final host = hostOf(document);
      final before = Map<String, Object?>.of(host.content);

      expect(
        () => webworkPromoteTodoItems(
          host: host,
          itemIds: const ['i1', 'i2'],
          newSectionId: idNew,
          target: WebworkTodoExtractionTarget.calendar,
        ),
        throwsA(isA<WebworkExtractionRefused>()
            .having((e) => e.itemIds, 'itemIds', ['i1'])),
        reason: 'D5 §2 forbids inventing data, an appointment requires a date, '
            'and extracting only the dated half would be a partial operation',
      );
      expect(host.content, before,
          reason: 'the refusal is decided before anything is written');
      expect(document.sections.containsKey(idNew), isFalse);
    });
  });

  group('WONEPRPC10 — refusals', () {
    test('WONEPRPC10-11: a non-todo host is refused', () {
      final document = documentWith();
      document.attachSection(WebworkSection(
        id: idNew,
        headline: 'Notes',
        type: WebworkSectionType.text,
      ));

      expect(
        () => webworkPromoteTodoItems(
          host: document.sections[idNew]!,
          itemIds: const ['i1'],
          newSectionId: 'x',
        ),
        throwsArgumentError,
      );
    });

    test('WONEPRPC10-12: an unknown item id is refused, and named', () {
      final document = documentWith();

      expect(
        () => webworkPromoteTodoItems(
          host: hostOf(document),
          itemIds: const ['i1', 'nope'],
          newSectionId: idNew,
        ),
        throwsA(isA<ArgumentError>()
            .having((e) => e.message.toString(), 'message', contains('nope'))),
      );
    });

    test('WONEPRPC10-13: an empty selection is refused', () {
      final document = documentWith();

      expect(
        () => webworkPromoteTodoItems(
          host: hostOf(document),
          itemIds: const [],
          newSectionId: idNew,
        ),
        throwsArgumentError,
      );
    });
  });

  group('WONEPRPC10 — the cross-cutting views follow the item', () {
    test('WONEPRPC10-14: a promoted todo still reaches the todo index', () {
      final document = documentWith();
      webworkPromoteTodoItems(
        host: hostOf(document),
        itemIds: const ['i2'],
        newSectionId: idNew,
      );

      final index = WebworkTodoIndex.build(
        sections: document.sections.values.toList(),
      );
      final entry = index.byId('i2');
      expect(entry, isNotNull,
          reason: 'D5 §2: the result surfaces in the matching cross-cutting '
              'views because they key off section type + id');
      expect(entry!.ownerId, idNew,
          reason: 'from its new section, which is where it now lives');
    });

    test('WONEPRPC10-15: promoting to text takes it OUT of the todo index', () {
      final document = documentWith();
      webworkPromoteTodoItems(
        host: hostOf(document),
        itemIds: const ['i2'],
        newSectionId: idNew,
        target: WebworkTodoExtractionTarget.text,
      );

      final index = WebworkTodoIndex.build(
        sections: document.sections.values.toList(),
      );
      expect(index.byId('i2'), isNull,
          reason: 'a type-changing promotion changes what the thing IS; a '
              'checkbox block is a D6 §2.2 visual, not a C3 item');
    });
  });
}
