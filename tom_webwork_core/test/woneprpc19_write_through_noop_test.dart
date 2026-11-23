/// woneprpc19 — a write that changed nothing is not a write.
///
/// The D8 §3.3 write-through used to promise an edit object per call, and kept
/// that promise for a **no-op** by synthesising a `WebworkSectionEdit` outside
/// the D2 §2.3 mutation API. Two things were wrong with it, and only the second
/// is visible from outside.
///
/// The API already answers "nothing changed" with null — `updateContent` and
/// every sibling return a nullable inverse — so synthesising one was a second
/// encoding of an inverse in the same package, which is the duplication
/// D-ARC-15 rejects. And the object it produced was an undo entry for a write
/// that never happened: handing a caller something to record when the recorder
/// itself recorded nothing.
///
/// The **collaboration** side was worse than untidy. It had no no-op guard at
/// all, so setting an anchored todo to the value it already had rewrote the
/// envelope and moved `updated` — the stamp D11 §7.2 reconciles on. A device
/// could win a merge it should have lost by touching a todo and changing
/// nothing, and the store's change event would then cost a sync cycle for a
/// write with no content.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const _idRoot = '00000000-0000-4000-8000-000000000001';
const _idSection = '11111111-1111-4111-8111-111111111111';

final class _MemoryStore extends WebworkAnnotationStoreBase {
  _MemoryStore(this.scope);

  @override
  final WebworkAnnotationScope scope;

  int persists = 0;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {
    persists++;
  }

  @override
  Future<void> retireSource() async {}
}

WebworkSection _todoSection() => WebworkSection(
      id: _idSection,
      headline: 'Sprint',
      type: WebworkSectionType.todo,
      content: const {
        'items': [
          {'id': 'body-1', 'title': 'In the body', 'status': 'not-started'},
        ],
      },
    );

/// A document owning [section], so writes route through the §2.3 API rather
/// than the draft path.
WebworkDocument _documentWith(WebworkSection section) {
  final d = WebworkDocument(rootId: _idRoot)
    ..attachSection(WebworkSection(
      id: _idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ))
    ..attachSection(section);
  return d;
}

Future<_MemoryStore> _storeWithAnchored() async {
  final store = _MemoryStore(const WebworkAnnotationScope('/docs'));
  await store.load();
  await store.addTodo(
    _idSection,
    WebworkAnnotatedTodo(
      todo: TomItem(
        id: 'anch-1',
        headline: 'Anchored',
        status: TomTodoStatus.notStarted,
      ),
      envelope: WebworkAnnotationEnvelope(
        author: 'alexis',
        created: DateTime.utc(2026, 9, 1),
      ),
    ),
  );
  return store;
}

final DateTime _today = DateTime.utc(2026, 10, 13);

void main() {
  group('woneprpc19 the section route', () {
    test('WONEPRPC19-1: a real write goes through the §2.3 API — inverse, '
        'stamp, dirty flag and event [0918]', () async {
      final section = _todoSection();
      final document = _documentWith(section);
      final events = <WebworkChangeEvent>[];
      document.changes.listen(events.add);
      document.markClean();
      final before = section.modified;
      await Future<void>.delayed(const Duration(milliseconds: 2));

      final edit = await WebworkTodoIndex.build(sections: [section])
          .setStatus('body-1', TomTodoStatus.completed, on: _today);

      expect(edit, isNotNull);
      expect(edit!.contentEdit, isNotNull);
      // The four things the API owns, and the reason the index must not do any
      // of them itself: each is computed once, where the write happens.
      expect(section.modified.isAfter(before), isTrue);
      expect(document.dirty, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(events.map((e) => e.kind), contains(WebworkChangeKind.contentChanged));
    });

    test('WONEPRPC19-2: a write that changed nothing returns null and touches '
        'nothing [0918]', () async {
      final section = _todoSection();
      final document = _documentWith(section);
      final events = <WebworkChangeEvent>[];
      document.changes.listen(events.add);
      document.markClean();
      final before = section.modified;
      await Future<void>.delayed(const Duration(milliseconds: 2));

      final edit = await WebworkTodoIndex.build(sections: [section])
          .setStatus('body-1', TomTodoStatus.notStarted, on: _today);

      expect(edit, isNull,
          reason: 'the API answers "nothing changed" with null, and the '
              'write-through passes that through rather than synthesising an '
              'inverse for a write nobody made');
      expect(section.modified, before);
      expect(document.dirty, isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(events, isEmpty);
    });

    test('WONEPRPC19-3: the document recorder sees exactly the real write '
        '[0918]', () async {
      final section = _todoSection();
      final document = _documentWith(section);
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);
      final index = WebworkTodoIndex.build(sections: [section]);

      await index.setStatus('body-1', TomTodoStatus.notStarted, on: _today);
      expect(stack.undoCount, 0, reason: 'a no-op is not history');

      await index.setStatus('body-1', TomTodoStatus.completed, on: _today);
      expect(stack.undoCount, 1);

      // Undone through the D2 stack, not through the returned edit — the
      // inverse the index hands back and the one the stack holds are the
      // *same* object, which is the property that stops them drifting.
      await stack.undo();
      expect(WebworkTodoIndex.build(sections: [section]).byId('body-1')!.payload
          .status, TomTodoStatus.notStarted);
    });
  });

  group('woneprpc19 the collaboration route', () {
    test('WONEPRPC19-4: a real write moves the §7.2 stamp [0918]', () async {
      final store = await _storeWithAnchored();
      final index = WebworkTodoIndex.build(
        sections: [_todoSection()],
        annotations: store,
        author: 'alexis',
        clock: () => DateTime.utc(2026, 9, 18, 12),
      );

      final edit = await index.setStatus('anch-1', TomTodoStatus.completed, on: _today);

      expect(edit, isNotNull);
      expect(store.annotationsFor(_idSection).todos.single.envelope.updated,
          DateTime.utc(2026, 9, 18, 12));
    });

    test('WONEPRPC19-5: a write that changed nothing leaves the stamp alone '
        '[0918]', () async {
      final store = await _storeWithAnchored();
      final index = WebworkTodoIndex.build(
        sections: [_todoSection()],
        annotations: store,
        author: 'alexis',
        clock: () => DateTime.utc(2026, 9, 18, 12),
      );

      final edit =
          await index.setStatus('anch-1', TomTodoStatus.notStarted, on: _today);

      expect(edit, isNull);
      // The one that matters. §7.2 reconciles on `updated`, so bumping it for a
      // write with no content would move this device ahead of a remote edit it
      // never saw — a merge won by touching something and changing nothing.
      expect(store.annotationsFor(_idSection).todos.single.envelope.updated,
          isNull);
    });

    test('WONEPRPC19-6: and does not dirty the store, so it costs no sync '
        'cycle [0918]', () async {
      final store = await _storeWithAnchored();
      await store.flush();
      final persistsBefore = store.persists;
      final changes = <WebworkAnnotationChange>[];
      store.changes.listen(changes.add);

      await ((WebworkTodoIndex.build(
        sections: [_todoSection()],
        annotations: store,
        author: 'alexis',
      ))).setStatus('anch-1', TomTodoStatus.notStarted, on: _today);

      await store.flush();
      await Future<void>.delayed(Duration.zero);
      expect(store.persists, persistsBefore,
          reason: 'nothing was dirtied, so there was nothing to persist');
      expect(changes, isEmpty,
          reason: 'the change event is what wakes the D28 §9 sync unit');
    });
  });
}
