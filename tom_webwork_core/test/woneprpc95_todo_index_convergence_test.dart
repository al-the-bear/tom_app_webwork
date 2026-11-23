/// woneprpc95 — `WebworkTodoIndex` converges from the §8.2 stream.
///
/// Seam S4 forbids the coarse "document changed" event because it "degrades
/// every later index to full rebuild". This index was doing the full rebuild
/// anyway — built from scratch per call, re-parsing every C3 body through
/// `WebworkTodoCodec` — so the shell paid S4's cost without collecting its
/// benefit. Since the Boards panel rebuilds on every change event, that was
/// once per keystroke, over every todo section of every open document.
///
/// **The property the tests defend is not speed, it is equality.** An
/// incremental index is only worth having if it cannot drift from the index
/// you would get by building one now, so every convergence case here is
/// checked against a from-scratch build of the same document rather than
/// against a hand-written expectation. A hand-written expectation agrees with
/// whatever the incremental path happens to do.
///
/// The index also stays **derived**: convergence re-reads the section from the
/// document, and never patches an entry from the mutation that produced the
/// event. That is what keeps one representation of the fact.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const idRoot = '00000000-0000-4000-8000-000000000301';
const idTodos = '00000000-0000-4000-8000-000000000302';
const idOther = '00000000-0000-4000-8000-000000000303';

WebworkSection todoSection(String id, List<String> titles) => WebworkSection(
      id: id,
      headline: 'Tasks',
      type: WebworkSectionType.todo,
      content: {
        'items': [
          for (var i = 0; i < titles.length; i++)
            {'id': '$id-item-$i', 'title': titles[i], 'status': 'not-started'},
        ],
      },
    );

WebworkDocument documentWith(List<WebworkSection> sections) {
  final d = WebworkDocument(rootId: idRoot);
  d.attachSection(WebworkSection(
      id: idRoot, headline: 'Root', type: WebworkSectionType.container));
  for (final section in sections) {
    d.attachSection(section);
  }
  d.markClean();
  return d;
}

WebworkTodoIndex indexOf(WebworkDocument document) =>
    WebworkTodoIndex.build(sections: document.sections.values.toList());

/// What a from-scratch build of [document] would report — the oracle every
/// convergence case is measured against.
List<String> fromScratch(WebworkDocument document) =>
    indexOf(document).entries.map((e) => '${e.ownerId}/${e.payload.headline}').toList();

List<String> shapeOf(WebworkTodoIndex index) =>
    index.entries.map((e) => '${e.ownerId}/${e.payload.headline}').toList();

/// Drives [document]'s stream into [index], as the shell's one subscription
/// does — so a test exercises the wiring's shape rather than calling
/// `applyEvent` at moments a real stream would never produce.
void follow(WebworkTodoIndex index, WebworkDocument document) {
  document.changes.listen((event) => index.applyEvent(event, document));
}

final DateTime _today = DateTime.utc(2026, 10, 13);

void main() {
  group('WONEPRPC95 the todo index converges from the stream', () {
    test('WONEPRPC95-1: a body edit converges with no rebuild() [0922]',
        () async {
      final document = documentWith([todoSection(idTodos, ['Alpha', 'Beta'])]);
      final index = indexOf(document);
      follow(index, document);
      expect(shapeOf(index), ['$idTodos/Alpha', '$idTodos/Beta']);

      document.updateContent(idTodos, {
        'items': [
          {'id': '$idTodos-item-0', 'title': 'Renamed', 'status': 'completed'},
          {'id': '$idTodos-item-1', 'title': 'Beta', 'status': 'not-started'},
        ],
      });
      await pumpEventQueue();

      expect(shapeOf(index), fromScratch(document));
      expect(shapeOf(index), ['$idTodos/Renamed', '$idTodos/Beta']);
    });

    test('WONEPRPC95-2: adding and removing a todo section converges [0922]',
        () async {
      final document = documentWith([todoSection(idTodos, ['Alpha'])]);
      final index = indexOf(document);
      follow(index, document);

      document.attachSection(todoSection(idOther, ['Gamma']));
      await pumpEventQueue();
      expect(shapeOf(index), fromScratch(document));
      expect(shapeOf(index), ['$idTodos/Alpha', '$idOther/Gamma']);

      document.deleteSection(idTodos);
      await pumpEventQueue();
      expect(shapeOf(index), fromScratch(document));
      expect(shapeOf(index), ['$idOther/Gamma']);
    });

    test('WONEPRPC95-3: a type change in either direction converges [0922]',
        () async {
      // The case a convergence that inspected the *mutation* would miss, and
      // that re-reading the section gets for free: nothing about a
      // `metaChanged` event says the section stopped being a todo list.
      final document = documentWith([todoSection(idTodos, ['Alpha'])]);
      final index = indexOf(document);
      follow(index, document);
      expect(shapeOf(index), isNotEmpty);

      document.updateType(idTodos, WebworkSectionType.text);
      await pumpEventQueue();
      expect(shapeOf(index), fromScratch(document));
      expect(shapeOf(index), isEmpty);

      document.updateType(idTodos, WebworkSectionType.todo);
      await pumpEventQueue();
      expect(shapeOf(index), fromScratch(document));
      expect(shapeOf(index), ['$idTodos/Alpha'],
          reason: 'the body never went away, so coming back as a todo section '
              'must restore its items');
    });

    test('WONEPRPC95-4: events that cannot move a todo are not re-parsed '
        '[0922]', () {
      // `childrenChanged` is the event a large document emits most, and C3
      // items live in `content` rather than `children` (D1 §3.2). Asserted
      // through the return value rather than by counting parses, because the
      // claim is "this index did not change", which is the observable one.
      final document = documentWith([todoSection(idTodos, ['Alpha'])]);
      final index = indexOf(document);

      expect(
        index.applyEvent(
          const WebworkChangeEvent(
            sectionId: idTodos,
            kind: WebworkChangeKind.childrenChanged,
            origin: WebworkChangeOrigin.user,
          ),
          document,
        ),
        isFalse,
      );
      expect(
        index.applyEvent(
          const WebworkChangeEvent(
            kind: WebworkChangeKind.preferencesChanged,
            origin: WebworkChangeOrigin.user,
            group: 'scripting',
          ),
          document,
        ),
        isFalse,
        reason: 'a document-scoped kind changes no section at all',
      );
      // `conflictsChanged` is the one that needs the partition asked rather
      // than the section id tested: it is document-scoped AND it names a
      // section, because a §8.4 record is anchored on one while changing
      // nothing about it (D2 §8.2). A guard that read `sectionId == null`
      // would re-parse that section and report a change nobody made.
      expect(
        index.applyEvent(
          const WebworkChangeEvent(
            sectionId: idTodos,
            kind: WebworkChangeKind.conflictsChanged,
            origin: WebworkChangeOrigin.merge,
          ),
          document,
        ),
        isFalse,
      );
      expect(shapeOf(index), ['$idTodos/Alpha']);
    });

    test('WONEPRPC95-5: a write through §3.3 converges the index that is '
        'following it, with no rebuild() [0922]', () async {
      // The end the todo names: an edit to a todo-bearing section updates the
      // index with no `rebuild()` call. The write goes through the write-through
      // — which routes to the section body — and the index learns about it the
      // only way it is allowed to: from the event the write produced.
      final document = documentWith([todoSection(idTodos, ['Alpha'])]);
      final index = indexOf(document);
      follow(index, document);

      await index.setStatus('$idTodos-item-0', TomTodoStatus.completed, on: _today);
      await pumpEventQueue();

      expect(index.byId('$idTodos-item-0')!.payload.status,
          TomTodoStatus.completed);
      expect(shapeOf(index), fromScratch(document));
    });

    test('WONEPRPC95-6: order follows the document, not arrival [0922]', () {
      // Stored order is the user's display order, so a converged section must
      // not jump to the end of the list. Two sections, the *first* rewritten.
      final document = documentWith([
        todoSection(idTodos, ['Alpha']),
        todoSection(idOther, ['Gamma']),
      ]);
      final index = indexOf(document);

      index.applyEvent(
        const WebworkChangeEvent(
          sectionId: idTodos,
          kind: WebworkChangeKind.contentChanged,
          origin: WebworkChangeOrigin.user,
        ),
        document,
      );

      expect(shapeOf(index), fromScratch(document));
      expect(shapeOf(index), ['$idTodos/Alpha', '$idOther/Gamma']);
    });
  });
}
