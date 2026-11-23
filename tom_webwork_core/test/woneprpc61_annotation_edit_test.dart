/// woneprpc61 — the reversal of an annotation write, and where it is kept.
///
/// D11 §3's nine mutators return `Future<void>`. That is correct for a store
/// and useless for a history: an annotation is not in the document, so
/// `WebworkMutation` cannot describe one and the document's recorder never sees
/// it. `WebworkAnnotationEdit` is the missing half, and
/// `WebworkUndoStack.recordAnnotation` is where it goes — a **second producer**
/// into the one manager the document's own history already owns, rather than a
/// new mutation kind (a D2 §2.3 spec change) or a second stack with an
/// ordering nothing can see.
///
/// The end-to-end panel behaviour is in `tom_webwork_ui`'s WONEPRPC61 group;
/// this file is the model underneath it.
library;

import 'package:test/test.dart';
import 'package:tom_forge_core/tom_forge_undo.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';



const idRoot = 'c6100000-1111-4000-8000-000000000001';
const idText = 'c6100000-1111-4000-8000-000000000002';
const idComment = 'c6100000-1111-4000-8000-00000000000a';
const idTodo = 'c6100000-1111-4000-8000-00000000000b';

final t0 = DateTime.utc(2026, 9, 21, 10);

WebworkDocument doc() {
  final d = WebworkDocument(rootId: idRoot);
  d.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Root',
    type: WebworkSectionType.container,
    created: t0,
    children: [const WebworkChild(ref: WebworkRef(sectionId: idText))],
  ));
  d.attachSection(WebworkSection(
    id: idText,
    headline: 'Chapter 1',
    type: WebworkSectionType.text,
    created: t0,
    content: {'text': 'body'},
  ));
  return d;
}

/// The real [WebworkAnnotationStoreBase] over memory — the same nine
/// mutators, the same gates — with a persist counter, because "was this
/// flushed" is one of the properties under test.
final class _Store extends WebworkAnnotationStoreBase {
  @override
  final WebworkAnnotationScope scope = const WebworkAnnotationScope('/docs');

  int persists = 0;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async => persists++;

  @override
  Future<void> retireSource() async {}
}


// ignore: library_private_types_in_public_api
_Store store() => _Store();

WebworkComment comment({String body = 'a remark', DateTime? updated}) =>
    WebworkComment(
      id: idComment,
      created: t0,
      updated: updated,
      author: 'alexis',
      body: body,
    );

WebworkAnnotatedTodo todo({String title = 'check this'}) =>
    WebworkAnnotatedTodo(
      todo: TomItem(id: idTodo, headline: title),
      envelope: WebworkAnnotationEnvelope(created: t0, author: 'alexis'),
    );

void main() {
  group('A — the reversal itself', () {
    test('WONEPRPC61-19: an add reverses to a removal, and back again [0921]',
        () async {
      final s = store();
      final added = await WebworkCommentEdit.add(s, idText, comment());
      expect(s.annotationsFor(idText).comments, hasLength(1));

      final back = await added.undo();
      expect(s.annotationsFor(idText).comments, isEmpty);

      // The flip is what makes undo and redo one call: `undo()` returns the
      // way back rather than mutating a direction flag, so a redo of a redo
      // cannot drift from the undo it mirrors.
      final again = await back.undo();
      expect(s.annotationsFor(idText).comments.single.body, 'a remark');
      await again.undo();
      expect(s.annotationsFor(idText).comments, isEmpty);
    });

    test(
        'WONEPRPC61-20: a removal restores the annotation whole — payload and '
        'envelope together [0921]', () async {
      final s = store();
      await s.addTodo(idText, todo());
      final edited = await WebworkTodoAnnotationEdit.update(
        s,
        idText,
        todo(title: 'done differently'),
        editedAt: DateTime.utc(2026, 9, 21, 12),
        editor: 'someone-else',
      );

      await edited!.undo();
      final restored = s.annotationsFor(idText).todos.single;
      expect(restored.todo.headline, 'check this');
      // D11 §7.2 reconciles on the envelope stamp, so restoring the payload
      // and leaving a newer `updated` behind would let an undone edit win a
      // later merge against the very value it was undone back to.
      expect(restored.envelope.updated, isNull);
      expect(restored.envelope.author, 'alexis');
    });

    test(
        'WONEPRPC61-21: an update that changes nothing is not a write [0921]',
        () async {
      final s = store();
      await s.addComment(idText, comment());
      final before = s.persists;

      expect(await WebworkCommentEdit.update(s, idText, comment()), isNull);
      expect(
          await WebworkTodoAnnotationEdit.update(s, idText, todo()), isNull,
          reason: 'and an annotation that is not even there is not a write '
              'either');
      expect(s.persists, before);
    });

    test(
        'WONEPRPC61-22: the stamp is applied after the change is established, '
        'not before [0921]', () async {
      final s = store();
      await s.addComment(idText, comment());

      // A caller that stamped first would hand over a comment differing from
      // the stored one in exactly the field the stamp moved, and every
      // re-submitted body would read as a change.
      expect(
        await WebworkCommentEdit.update(s, idText, comment(),
            editedAt: DateTime.utc(2026, 9, 21, 12), editor: 'alexis'),
        isNull,
      );
      final real = await WebworkCommentEdit.update(
          s, idText, comment(body: 'changed'),
          editedAt: DateTime.utc(2026, 9, 21, 12), editor: 'alexis');
      expect(real, isNotNull);
      expect(s.annotationsFor(idText).comments.single.updated,
          DateTime.utc(2026, 9, 21, 12));
    });

    test(
        'WONEPRPC61-23: an annotation that is gone reverses to nothing, not to '
        'an exception [0921]', () async {
      final s = store();
      await s.addComment(idText, comment());
      expect(await WebworkCommentEdit.remove(s, idText, idComment), isNotNull);
      expect(await WebworkCommentEdit.remove(s, idText, idComment), isNull);
    });
  });

  group('B — where the reversal is kept', () {
    test(
        'WONEPRPC61-24: the history entry is named after the gesture, not the '
        'store call [0921]', () async {
      final stack = WebworkUndoStack(doc());
      final s = store();
      final labels = <String?>[];
      final sub = stack.manager.onUndoEvent
          .where((e) => e.type == UndoEventType.pushed)
          .listen((e) => labels.add(e.label));

      await s.addComment(idText, comment());
      stack.recordAnnotation((await WebworkCommentEdit.update(
        s,
        idText,
        comment().copyWith(resolved: true),
        label: 'Resolve comment',
      ))!);
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      // Resolve and edit are the same `updateComment`; a history that named
      // the call would show two identical entries for two different things
      // the user did.
      expect(labels, ['Resolve comment']);
      stack.dispose();
    });

    test(
        'WONEPRPC61-25: annotation and document reversals share one history, '
        'in the order they happened [0921]', () async {
      final document = doc();
      final stack = WebworkUndoStack(document);
      final s = store();

      document.updateHeadline(idText, 'Chapter One');
      stack.recordAnnotation(
          await WebworkCommentEdit.add(s, idText, comment()));

      expect(stack.undoCount, 2);
      // Newest first. Two stacks would need an ordering between them that
      // neither could see; one manager has it already.
      await stack.undo();
      expect(s.annotationsFor(idText).comments, isEmpty);
      expect(document.sections[idText]!.headline, 'Chapter One');

      await stack.undo();
      expect(document.sections[idText]!.headline, 'Chapter 1');

      await stack.redo();
      expect(document.sections[idText]!.headline, 'Chapter One');
      await stack.redo();
      expect(s.annotationsFor(idText).comments, hasLength(1));
      stack.dispose();
    });

    test(
        'WONEPRPC61-26: reversing an annotation flushes it, so an undo is as '
        'durable as the write it reverses [0921]', () async {
      final stack = WebworkUndoStack(doc());
      final s = store();
      stack.recordAnnotation(
          await WebworkCommentEdit.add(s, idText, comment()));
      await s.flush();
      final after = s.persists;

      await stack.undo();
      expect(s.persists, greaterThan(after),
          reason: 'an undo that only reached memory would come back on the '
              'next load, which is the write-behind trap the panel already '
              'guards on the forward path');
      stack.dispose();
    });
  });
}
