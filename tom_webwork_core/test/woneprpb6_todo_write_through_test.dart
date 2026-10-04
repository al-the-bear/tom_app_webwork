/// woneprpb6 — the D8 §3.3 write-through: `WebworkTodoIndex` stops being
/// read-only and becomes the **one** write path for a todo whose origin the
/// caller should not have to know.
///
/// Both routes are driven through their real store, not a double: a section
/// item lands in a real `WebworkSection` body via the real `WebworkTodoCodec`,
/// and an anchored todo goes through a real `WebworkSidecarAnnotationStore`
/// over a `WebworkMemoryBundleMedium` — so a bug in the write-behind or in the
/// envelope handling shows up here rather than being mocked away.
///
/// The load-bearing claims:
///
/// * a write reaches the *origin* store — the section body for a C3 item, the
///   collaboration sidecar (and, after a flush, its file) for an anchored one;
/// * each write returns an inverse that restores the pre-write value **in that
///   same store** — including the D11 §1.3 envelope, because `updated` is what
///   §7.2 merges on;
/// * the index is **derived**: the snapshot that performed the write is never
///   patched, and `rebuild()` is the only way the write becomes visible;
/// * an origin the index can no longer reach is a `StateError`, not a silent
///   no-op — a write that quietly vanishes is the failure mode this whole
///   routing exists to prevent.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idTasks = 'e6a10000-0000-4a5b-8c6d-000000000001';
const idIntro = 'e6a10000-0000-4a5b-8c6d-000000000002';

const idItemA = 'e6a11111-0000-4000-8000-000000000001';
const idItemB = 'e6a11111-0000-4000-8000-000000000002';
const idAnchored = 'e6a12222-0000-4000-8000-000000000001';

final t0 = DateTime.utc(2026, 8, 3, 9);
final tWrite = DateTime.utc(2026, 8, 3, 11, 30);

const codec = WebworkTodoCodec();

WebworkSection todoSection() {
  final section = WebworkSection(
    id: idTasks,
    headline: 'Open Tasks',
    type: WebworkSectionType.todo,
    created: t0,
    modified: t0,
  );
  codec.storeListInSection(
    section,
    WebworkTodoList(items: [
      WebworkTodo(
        id: idItemA,
        title: 'Draft the migration note',
        status: WebworkTodoStatus.blocked,
        priority: WebworkTodoPriority.medium,
        due: DateTime.utc(2026, 8, 10),
        estimate: 'PT2H',
        tags: const ['docs'],
      ),
      WebworkTodo(id: idItemB, title: 'Review the diff'),
    ]),
  );
  return section;
}

WebworkAnnotatedTodo anchoredTodo({
  WebworkTodoStatus status = WebworkTodoStatus.inProgress,
}) =>
    WebworkAnnotatedTodo(
      todo: WebworkTodo(
        id: idAnchored,
        title: 'Chase the review',
        status: status,
        priority: WebworkTodoPriority.high,
        estimate: 'PT30M',
      ),
      envelope: WebworkAnnotationEnvelope(
        created: t0,
        author: 'alexis',
        blockId: 'block-7',
      ),
    );

Future<WebworkSidecarAnnotationStore> sidecarWithTodo(
  WebworkMemoryBundleMedium medium,
) async {
  final store = WebworkSidecarAnnotationStore(
    medium: medium,
    scope: const WebworkAnnotationScope('/folder'),
  );
  await store.load();
  await store.addTodo(idIntro, anchoredTodo());
  await store.flush();
  return store;
}

/// The item as the *section body* currently holds it — read back through the
/// codec, never off the index, so every assertion below is about what was
/// persisted rather than what was remembered.
WebworkTodo storedItem(WebworkSection section, String id) =>
    codec.listFromSection(section).byId(id)!;

/// The annotation as the *store* currently holds it.
WebworkAnnotatedTodo storedAnnotation(
        WebworkAnnotationStore store, String sectionId, String id) =>
    store.annotationsFor(sectionId).todos.firstWhere((t) => t.id == id);

void main() {
  // ── Route 1: a C3 section item (D8 §3.3) ────────────────────────────────

  group('woneprpb6 section-item write-through (D8 §3.3)', () {
    test(
        'WONEPRPB6-01: ticking a section item persists into the section body '
        '[0803]', () async {
      final section = todoSection();
      final index = WebworkTodoIndex.build(sections: [section]);

      final edit = (await index.toggleDone(idItemA))!;

      expect(storedItem(section, idItemA).status, WebworkTodoStatus.completed,
          reason: 'the write landed in the body, not merely in the index');
      expect(edit.source, WebworkIndexSource.section);
      expect(edit.sectionId, idTasks);
      expect(edit.todoId, idItemA);
    });

    test(
        'WONEPRPB6-02: the section write is undoable, and its inverse is the '
        'same WebworkSectionEdit every in-place editor emits [0803]', () async {
      final section = todoSection();
      final before = codec.listFromSection(section).items.map((i) => i.toMap());
      final index = WebworkTodoIndex.build(sections: [section]);

      final edit = (await index.setPriority(idItemA, WebworkTodoPriority.critical))!;
      expect(storedItem(section, idItemA).priority,
          WebworkTodoPriority.critical);

      // The union hands the existing encoding straight back, so a caller
      // that needs to know a write reached a *body* reads exactly what it read
      // before.
      expect(edit.contentEdit, isA<WebworkSectionEdit>());
      expect(edit.contentEdit!.label, 'Set priority');

      await edit.undo();
      expect(codec.listFromSection(section).items.map((i) => i.toMap()),
          before,
          reason: 'the whole body is restored, field order included');
    });

    test(
        'WONEPRPB6-03: one apply() call is one undo group even when it changes '
        'two facets [0803]', () async {
      final section = todoSection();
      final index = WebworkTodoIndex.build(sections: [section]);

      final edit = (await index.apply(
        idItemA,
        (draft) {
          draft.status = WebworkTodoStatus.inProgress;
          draft.priority = WebworkTodoPriority.low;
        },
        label: 'Move card',
      ))!;

      expect(storedItem(section, idItemA).status, WebworkTodoStatus.inProgress);
      expect(storedItem(section, idItemA).priority, WebworkTodoPriority.low);
      expect(edit.label, 'Move card');

      await edit.undo();
      expect(storedItem(section, idItemA).status, WebworkTodoStatus.blocked);
      expect(storedItem(section, idItemA).priority, WebworkTodoPriority.medium,
          reason: 'both facets come back from the single inverse');
    });

    test(
        'WONEPRPB6-04: toggleDone is the checkbox action only — it completes a '
        'blocked item and reopens a done one as not-started [0803]', () async {
      final section = todoSection();
      var index = WebworkTodoIndex.build(sections: [section]);

      final complete = (await index.toggleDone(idItemA))!;
      expect(complete.label, 'Complete todo');
      expect(storedItem(section, idItemA).status, WebworkTodoStatus.completed);

      index = index.rebuild();
      final reopen = (await index.toggleDone(idItemA))!;
      expect(reopen.label, 'Reopen todo');
      expect(storedItem(section, idItemA).status,
          WebworkTodoStatus.notStarted,
          reason: 'un-ticking never restores `blocked` — that is a row-menu '
              'status, not a checkbox one');
    });

    test(
        'WONEPRPB6-05: a write touches only its own item, leaving the rest of '
        'the body byte-identical [0803]', () async {
      final section = todoSection();
      final otherBefore = storedItem(section, idItemB).toMap();
      final index = WebworkTodoIndex.build(sections: [section]);

      await index.setStatus(idItemA, WebworkTodoStatus.cancelled);

      expect(storedItem(section, idItemB).toMap(), otherBefore);
    });
  });

  // ── Route 2: a §6.1 sidecar-anchored todo (D11 §3) ──────────────────────

  group('woneprpb6 collaboration write-through (D8 §3.3 / D11 §3)', () {
    test(
        'WONEPRPB6-06: ticking an anchored todo persists through the '
        'annotation store and reaches the sidecar file on flush [0803]',
        () async {
      final medium = WebworkMemoryBundleMedium();
      final store = await sidecarWithTodo(medium);
      final index = WebworkTodoIndex.build(
        annotations: store,
        author: 'alexis',
        clock: () => tWrite,
      );

      final edit = (await index.toggleDone(idAnchored))!;

      expect(edit.source, WebworkIndexSource.collaboration);
      expect(edit.sectionId, idIntro);
      expect(storedAnnotation(store, idIntro, idAnchored).todo.status,
          WebworkTodoStatus.completed);
      expect(edit.contentEdit, isNull,
          reason: 'an anchored todo has no section body to invert');

      await store.flush();
      expect(await medium.readString(WebworkCollaborationFiles.yaml),
          contains('completed'));
      await store.dispose();
    });

    test(
        'WONEPRPB6-07: the write stamps the D11 §1.3 envelope with the index '
        'clock and records the index author as the editor, keeping `author` '
        'and `created` [0803]', () async {
      final store = await sidecarWithTodo(WebworkMemoryBundleMedium());
      final index = WebworkTodoIndex.build(
        annotations: store,
        author: 'bea',
        clock: () => tWrite,
      );

      await index.setStatus(idAnchored, WebworkTodoStatus.blocked);

      final envelope = storedAnnotation(store, idIntro, idAnchored).envelope;
      expect(envelope.updated, tWrite);
      expect(envelope.editedBy, 'bea');
      expect(envelope.author, 'alexis',
          reason: 'D11 §8.1 rule 7: an edit names its editor and keeps the '
              'author');
      expect(envelope.created, t0, reason: 'created is provenance, not a stamp');
      expect(envelope.blockId, 'block-7');
      await store.dispose();
    });

    test(
        'WONEPRPB6-08: a null author records the edit as unattributed and keeps '
        'the annotation\'s author [0803]', () async {
      final store = await sidecarWithTodo(WebworkMemoryBundleMedium());
      final index =
          WebworkTodoIndex.build(annotations: store, clock: () => tWrite);

      await index.setStatus(idAnchored, WebworkTodoStatus.cancelled);

      final envelope = storedAnnotation(store, idIntro, idAnchored).envelope;
      expect(envelope.author, 'alexis');
      expect(envelope.editedBy, isNull);
      await store.dispose();
    });

    test(
        'WONEPRPB6-09: the collaboration inverse restores payload AND envelope, '
        'so an undone edit cannot win a later §7.2 merge [0803]', () async {
      final store = await sidecarWithTodo(WebworkMemoryBundleMedium());
      final before = storedAnnotation(store, idIntro, idAnchored);
      final index = WebworkTodoIndex.build(
        annotations: store,
        author: 'bea',
        clock: () => tWrite,
      );

      final edit =
          (await index.setStatus(idAnchored, WebworkTodoStatus.blocked))!;
      expect(storedAnnotation(store, idIntro, idAnchored).envelope.mergeStamp,
          tWrite);

      await edit.undo();

      final after = storedAnnotation(store, idIntro, idAnchored);
      expect(after, before, reason: 'payload and envelope both restored');
      expect(after.envelope.updated, isNull);
      expect(after.envelope.mergeStamp, t0,
          reason: 'the merge stamp must go back too, or the undo loses the '
              'race it just un-ran');
      await store.dispose();
    });

    test(
        'WONEPRPB6-10: the write goes through the store\'s mutation API, so it '
        'emits one identity-only change event [0803]', () async {
      final store = await sidecarWithTodo(WebworkMemoryBundleMedium());
      final seen = <WebworkAnnotationChange>[];
      final sub = store.changes.listen(seen.add);
      final index =
          WebworkTodoIndex.build(annotations: store, clock: () => tWrite);

      await index.setStatus(idAnchored, WebworkTodoStatus.completed);
      await Future<void>.delayed(Duration.zero);

      expect(seen, [
        const WebworkAnnotationChange(
          sectionId: idIntro,
          kind: WebworkAnnotationKind.todo,
          change: WebworkAnnotationChangeKind.updated,
          id: idAnchored,
        ),
      ]);
      await sub.cancel();
      await store.dispose();
    });

    test(
        'WONEPRPB6-11: the store\'s frozen snapshot is not edited in place — '
        'the pre-write annotation object survives the write [0803]', () async {
      final store = await sidecarWithTodo(WebworkMemoryBundleMedium());
      final snapshot = storedAnnotation(store, idIntro, idAnchored);
      final index =
          WebworkTodoIndex.build(annotations: store, clock: () => tWrite);

      await index.setStatus(idAnchored, WebworkTodoStatus.completed);

      // `annotationsFor` freezes the lists, not the items in them, so a
      // write that mutated the payload would have destroyed the very value the
      // inverse is made of.
      expect(snapshot.todo.status, WebworkTodoStatus.inProgress);
      await store.dispose();
    });
  });

  // ── The index stays derived ─────────────────────────────────────────────

  group('woneprpb6 derived index (D8 §3.3)', () {
    test(
        'WONEPRPB6-12: a section write is invisible until rebuild(), and the '
        'pre-write snapshot is never patched [0803]', () async {
      final section = todoSection();
      final index = WebworkTodoIndex.build(sections: [section]);

      await index.setStatus(idItemA, WebworkTodoStatus.completed);

      expect(index.byId(idItemA)!.payload.status, WebworkTodoStatus.blocked,
          reason: 'the snapshot that performed the write is not patched');
      expect(index.rebuild().byId(idItemA)!.payload.status,
          WebworkTodoStatus.completed,
          reason: 're-reading the origin is the only way a write shows up');
    });

    test(
        'WONEPRPB6-13: a collaboration write behaves the same way, and rebuild '
        'carries the write-side inputs forward [0803]', () async {
      final store = await sidecarWithTodo(WebworkMemoryBundleMedium());
      final index = WebworkTodoIndex.build(
        annotations: store,
        author: 'bea',
        clock: () => tWrite,
      );

      await index.setStatus(idAnchored, WebworkTodoStatus.completed);
      expect(index.byId(idAnchored)!.payload.status, WebworkTodoStatus.inProgress);

      final rebuilt = index.rebuild();
      expect(rebuilt.byId(idAnchored)!.payload.status,
          WebworkTodoStatus.completed);

      // The rebuilt index must still be able to write — and with the same
      // identity — or "rebuild after every write" would degrade the store on
      // the second edit.
      await rebuilt.setPriority(idAnchored, WebworkTodoPriority.low);
      expect(storedAnnotation(store, idIntro, idAnchored).envelope.editedBy,
          'bea');
      await store.dispose();
    });

    test(
        'WONEPRPB6-14: one index routes both kinds by origin, with identical '
        'call shape [0803]', () async {
      final section = todoSection();
      final store = await sidecarWithTodo(WebworkMemoryBundleMedium());
      final index = WebworkTodoIndex.build(
        sections: [section],
        annotations: store,
        clock: () => tWrite,
      );

      final a = await index.toggleDone(idItemA);
      final b = await index.toggleDone(idAnchored);

      expect(a, isA<WebworkSectionTodoEdit>());
      expect(b, isA<WebworkCollaborationTodoEdit>());
      expect(storedItem(section, idItemA).status, WebworkTodoStatus.completed);
      expect(storedAnnotation(store, idIntro, idAnchored).todo.status,
          WebworkTodoStatus.completed);

      final rebuilt = index.rebuild();
      expect(rebuilt.done.map((e) => e.payload.id), [idItemA, idAnchored]);
      await store.dispose();
    });
  });

  // ── Unreachable origins are errors, never silent no-ops ─────────────────

  group('woneprpb6 unreachable origins (D8 §3.3)', () {
    test('WONEPRPB6-15: an unknown todo id is a StateError [0803]', () {
      final index = WebworkTodoIndex.build(sections: [todoSection()]);
      expect(
        () => index.setStatus('nope', WebworkTodoStatus.completed),
        throwsA(isA<StateError>()
            .having((e) => e.message, 'message', contains('nope'))),
      );
    });

    test(
        'WONEPRPB6-16: an index built without a store has no collaboration '
        'entries at all, so it cannot be asked to write one [0803]', () async {
      final store = await sidecarWithTodo(WebworkMemoryBundleMedium());
      final withStore = WebworkTodoIndex.build(annotations: store);
      final withoutStore = WebworkTodoIndex.build(sections: [todoSection()]);

      // Why this is asserted rather than the null-store `StateError`: the two
      // are the same guarantee seen from opposite ends. The index's write side
      // must still handle a null store — the field is nullable and the switch
      // is total — but the aggregation is what makes that branch unreachable,
      // and *that* is the property worth pinning down.
      expect(withStore.byId(idAnchored), isNotNull);
      expect(withoutStore.byId(idAnchored), isNull);
      await store.dispose();
    });

    test(
        'WONEPRPB6-17: a section that has left the index cannot be written '
        'through it [0803]', () async {
      final section = todoSection();
      final index = WebworkTodoIndex.build(sections: [section]);

      // The item is removed from the body behind the index's back — exactly
      // what a concurrent checklist edit does.
      final list = codec.listFromSection(section);
      list.items.removeWhere((i) => i.id == idItemA);
      codec.storeListInSection(section, list);

      await expectLater(
        index.setStatus(idItemA, WebworkTodoStatus.completed),
        throwsA(isA<StateError>()
            .having((e) => e.message, 'message', contains('no longer'))),
      );
    });

    test(
        'WONEPRPB6-18: an anchored todo removed behind the index\'s back is a '
        'StateError [0803]', () async {
      final store = await sidecarWithTodo(WebworkMemoryBundleMedium());
      final index =
          WebworkTodoIndex.build(annotations: store, clock: () => tWrite);

      await store.removeTodo(idIntro, idAnchored);

      await expectLater(
        index.setStatus(idAnchored, WebworkTodoStatus.completed),
        throwsA(isA<StateError>()
            .having((e) => e.message, 'message', contains('no longer'))),
      );
      await store.dispose();
    });
  });
}
