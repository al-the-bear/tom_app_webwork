/// woneprpc18 — who a D11 annotation says wrote it.
///
/// `author` is REQUIRED in every annotation envelope (D11 §1.2, §1.3) and it is
/// what §7.2's merge shows a human when two devices disagree. The hole this
/// closes is that `WebworkTodoIndex` took the identity as an **optional**
/// parameter and nothing filled it, so a write-through to an anchored todo went
/// out under whatever author the annotation already carried.
///
/// The failure that produces is not a missing value but a **wrong** one, which
/// is why it is worth a test rather than a default: `editedAt` keeps the
/// previous author when handed none, so an edit made by one person is silently
/// attributed to whoever wrote it last. A merge view reading that answers the
/// question "who changed this" with the name of somebody who did not.
library;

import 'package:test/test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const _idSection = '11111111-1111-4111-8111-111111111111';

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

Future<_MemoryStore> _storeWith(String author) async {
  final store = _MemoryStore(const WebworkAnnotationScope('/docs'));
  await store.load();
  await store.addTodo(
    _idSection,
    WebworkAnnotatedTodo(
      todo: TomTodo(id: 'anch-1', title: 'Anchored'),
      envelope: WebworkAnnotationEnvelope(
        author: author,
        created: DateTime.utc(2026, 9, 1),
      ),
    ),
  );
  return store;
}

WebworkTodoIndex _index(
  _MemoryStore store, {
  String? author,
}) =>
    WebworkTodoIndex.build(
      sections: [_todoSection()],
      annotations: store,
      author: author,
      clock: () => DateTime.utc(2026, 9, 18, 12),
    );

WebworkAnnotationEnvelope _envelopeOf(_MemoryStore store) =>
    store.annotationsFor(_idSection).todos.single.envelope;

final DateTime _today = DateTime.utc(2026, 10, 13);

void main() {
  group('woneprpc18 the write-through stamps who wrote it', () {
    test('WONEPRPC18-1: an edit carries the index\'s author as its editor, '
        'and the annotation keeps its own author [0918]', () async {
      final store = await _storeWith('someone-else');
      await _index(store, author: 'alexis')
          .setStatus('anch-1', TomTodoStatus.completed, on: _today);

      final envelope = _envelopeOf(store);
      expect(envelope.editedBy, 'alexis');
      expect(envelope.author, 'someone-else',
          reason: 'D11 §8.1 rule 7: the person who wrote it stays its author');
      expect(envelope.updated, DateTime.utc(2026, 9, 18, 12),
          reason: '§7.2 merges on this stamp, so it moves with the author');
      expect(envelope.created, DateTime.utc(2026, 9, 1),
          reason: 'an edit is not a creation');
    });

    test('WONEPRPC18-2: with no author the edit is unattributed, never '
        'credited to somebody else [0918]', () async {
      final store = await _storeWith('someone-else');
      await _index(store).setStatus('anch-1', TomTodoStatus.completed, on: _today);

      // An unattributed index clears `editedBy` rather than leaving a previous
      // editor's name on an edit they did not make. The shell still supplies
      // an identity, so "unknown" is the spelling it writes (WONEPRPC18-4).
      expect(_envelopeOf(store).author, 'someone-else');
      expect(_envelopeOf(store).editedBy, isNull);
      expect(_envelopeOf(store).updated, isNotNull,
          reason: 'the edit happened; only the attribution was wrong');
    });

    test('WONEPRPC18-3: a body item is untouched by the identity [0918]',
        () async {
      // A C3 item carries no envelope, so there is nothing to stamp. The index
      // must not invent one, and the two origins must not diverge in what a
      // caller has to pass.
      final store = await _storeWith('someone-else');
      final edit = (await _index(store, author: 'alexis')
          .setStatus('body-1', TomTodoStatus.completed, on: _today))!;

      expect(edit.source, WebworkIndexSource.section);
      expect(edit.contentEdit, isNotNull);
      expect(_envelopeOf(store).author, 'someone-else',
          reason: 'the anchored todo was not the one edited');
    });
  });

  group('woneprpc18 the sentinel is a value, not an absence', () {
    test('WONEPRPC18-4: an unconfigured identity stamps `unknown` rather than '
        'an empty string [0918]', () async {
      final store = await _storeWith('someone-else');
      await _index(store, author: TomIdentity.unknownAuthorId)
          .setStatus('anch-1', TomTodoStatus.completed, on: _today);

      // D11 §1.2 makes `author` REQUIRED, so "nobody said" needs a spelling.
      // One spelling: an empty string beside a sentinel would give a §7.2
      // merge two ways to say the same thing.
      expect(_envelopeOf(store).editedBy, 'unknown');
      expect(TomIdentity.unknown.authorId, 'unknown');
      expect(TomIdentity.unknown.isUnknown, isTrue);
    });

    test('WONEPRPC18-5: the id and the display name are separate, and only the '
        'id travels [0918]', () {
      const before =
          TomIdentity(displayName: 'Alexis K', authorId: 'alexis');
      final renamed = before.copyWith(displayName: 'A. Kyaw');

      // The whole reason the group has two fields: a rename must not orphan
      // what the person already wrote, so the stamped value is the stable one.
      expect(renamed.authorId, before.authorId);
      expect(renamed.displayName, isNot(before.displayName));
    });
  });
}
