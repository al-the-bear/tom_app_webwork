/// woneprpb27 — the D2 §2.3 section-mutation API on the §8.2 change stream.
///
/// The todo's DONE-WHEN has four clauses and this file covers three of them;
/// the first — "no code outside the mutation API writes a section map, a child
/// list or a `content` map" — is a property of the *tree* rather than of a
/// document, so it is enforced by the S8 audit in
/// `woneprpb16_package_seams_test.dart` and by
/// `tool/check_package_seams.dart` in CI. The three here are:
///
/// * every [WebworkChangeKind] value is observed on the stream, with the right
///   `sectionId` and `origin`;
/// * a section index converges **from events**, with no rebuild — the §5 search
///   index bound through [WebworkSearch.follow];
/// * the undo of a composed group restores the exact pre-mutation state.
///
/// The third is the one worth being pedantic about. "Exact" includes
/// `modified`: a restored body under a fresh stamp is a section that still
/// looks edited, and the next §8.3 merge believes stamps.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:async';

import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:test/test.dart';

/// Collects every event a document emits, in order.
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

List<WebworkChangeEvent> observe(WebworkDocument document) {
  final events = <WebworkChangeEvent>[];
  document.changes.listen(events.add);
  return events;
}

WebworkDocument documentWithRoot({String rootId = 'root'}) {
  final doc = WebworkDocument(rootId: rootId);
  doc.attachSection(WebworkSection(
    id: rootId,
    headline: 'Root',
    type: WebworkSectionType.container,
  ));
  doc.markClean();
  return doc;
}

void main() {
  group('WONEPRPB27 §8.2 — every change kind reaches the stream', () {
    test('WONEPRPB27-1: added, on both creation paths [0810]', () {
      final doc = documentWithRoot();
      final events = observe(doc);

      doc.createSection(id: 's1', type: WebworkSectionType.text);
      doc.attachSection(WebworkSection(
          id: 's2', headline: '', type: WebworkSectionType.text));

      final added =
          events.where((e) => e.kind == WebworkChangeKind.added).toList();
      expect(added.map((e) => e.sectionId), ['s1', 's2']);
      expect(added.every((e) => e.origin == WebworkChangeOrigin.user), isTrue);
    });

    test('WONEPRPB27-2: removed, and the child slots that pointed at it '
        '[0810]', () {
      final doc = documentWithRoot();
      doc.createSection(id: 's1', type: WebworkSectionType.text, parentId: 'root');
      final events = observe(doc);

      doc.deleteSection('s1');

      // The parent's slot list is rewritten first, then the section leaves —
      // deleteSection is one group, so undo puts both back in one step.
      expect(events.map((e) => e.kind), [
        WebworkChangeKind.childrenChanged,
        WebworkChangeKind.removed,
      ]);
      expect(events.map((e) => e.sectionId), ['root', 's1']);
    });

    test('WONEPRPB27-3: contentChanged [0810]', () {
      final doc = documentWithRoot();
      doc.createSection(id: 's1', type: WebworkSectionType.text);
      final events = observe(doc);

      doc.updateContent('s1', {'blocks': <Object?>[]});

      expect(events, hasLength(1));
      expect(events.single.kind, WebworkChangeKind.contentChanged);
      expect(events.single.sectionId, 's1');
    });

    test('WONEPRPB27-4: metaChanged, from every field that carries it [0810]',
        () {
      final doc = documentWithRoot();
      doc.createSection(id: 's1', type: WebworkSectionType.text);
      final events = observe(doc);

      doc.updateHeadline('s1', 'Renamed');
      doc.updateCategories('s1', ['docs']);
      doc.updateType('s1', WebworkSectionType.todo);
      doc.updateTemplate('s1', true);

      expect(events, hasLength(4));
      expect(
        events.every((e) =>
            e.kind == WebworkChangeKind.metaChanged && e.sectionId == 's1'),
        isTrue,
      );
    });

    test('WONEPRPB27-5: childrenChanged, on the parent and not the child '
        '[0810]', () {
      final doc = documentWithRoot();
      doc.attachSection(WebworkSection(
          id: 's1', headline: '', type: WebworkSectionType.text));
      final events = observe(doc);

      doc.insertChild('root', null, const WebworkRef(sectionId: 's1'));

      expect(events, hasLength(1));
      expect(events.single.kind, WebworkChangeKind.childrenChanged);
      expect(events.single.sectionId, 'root',
          reason: 'the slot list belongs to the parent; the child did not '
              'change at all');
    });

    test('WONEPRPB27-6: preferencesChanged carries the group and no section '
        '[0810]', () {
      final doc = documentWithRoot();
      final events = observe(doc);

      doc.updatePreferences(
          WebworkPreferences.scriptingGroup, {'profile': 'agent'});

      expect(events, hasLength(1));
      expect(events.single.kind, WebworkChangeKind.preferencesChanged);
      expect(events.single.sectionId, isNull);
      expect(events.single.group, WebworkPreferences.scriptingGroup);
      expect(events.single.isSectionScoped, isFalse);
    });

    test('WONEPRPB27-7: conflictsChanged, on record and on resolve [0810]', () {
      final doc = documentWithRoot();
      doc.createSection(id: 's1', type: WebworkSectionType.text);
      final events = observe(doc);

      doc.recordConflict(TomConflictRecord<WebworkSection>(key: 's1'));
      expect(doc.hasConflicts, isTrue);
      expect(doc.resolveConflict('s1'), isNotNull);

      expect(events.map((e) => e.kind), [
        WebworkChangeKind.conflictsChanged,
        WebworkChangeKind.conflictsChanged,
      ]);
      expect(events.map((e) => e.origin),
          [WebworkChangeOrigin.merge, WebworkChangeOrigin.user]);
      expect(events.every((e) => e.sectionId == 's1'), isTrue,
          reason: 'a conflict record is always anchored on a section, even '
              'though no section changed');
      expect(events.every((e) => e.isSectionScoped), isFalse);
    });

    test('WONEPRPB27-8: the enum is covered — no kind is unobservable [0810]',
        () {
      final doc = documentWithRoot();
      final events = observe(doc);

      doc.createSection(id: 's1', type: WebworkSectionType.text); // added
      doc.updateContent('s1', {'blocks': <Object?>[]}); // contentChanged
      doc.updateHeadline('s1', 'One'); // metaChanged
      doc.insertChild(
          'root', null, const WebworkRef(sectionId: 's1')); // childrenChanged
      doc.updatePreferences(
          WebworkPreferences.scriptingGroup, {'profile': 'full'});
      doc.recordConflict(TomConflictRecord<WebworkSection>(key: 's1'));
      doc.deleteSection('s1'); // removed

      expect(events.map((e) => e.kind).toSet(),
          WebworkChangeKind.values.toSet(),
          reason: 'every WebworkChangeKind value has to be reachable from the '
              'mutation API, or it is a kind no consumer can ever be tested '
              'against');
    });

    test('WONEPRPB27-9: an undo emits with origin undo, not user [0810]', () {
      final doc = documentWithRoot();
      final recorder = _Recorder();
      doc.recorder = recorder;
      doc.createSection(id: 's1', type: WebworkSectionType.text);
      doc.updateHeadline('s1', 'Renamed');
      final events = observe(doc);

      recorder.recorded.last.undo(doc);

      expect(events.single.origin, WebworkChangeOrigin.undo);
      expect(doc.sections['s1']!.headline, '');
    });

    test('WONEPRPB27-10: a no-op write emits nothing and records nothing '
        '[0810]', () {
      final doc = documentWithRoot();
      doc.createSection(
          id: 's1', type: WebworkSectionType.text, headline: 'Same');
      final recorder = _Recorder();
      doc.recorder = recorder;
      final events = observe(doc);

      expect(doc.updateHeadline('s1', 'Same'), isNull);
      doc.setChildren('root', const []);

      expect(events, isEmpty);
      expect(recorder.recorded, isEmpty,
          reason: 'an undo entry that undoes nothing costs the user a keypress '
              'to discover');
    });

    test('WONEPRPB27-11: a load adopts without dirtying [0810]', () async {
      // The load path is the stores' own (S8 confines `adoptSection` to
      // them), so it is exercised through one: a construction and a load are
      // both stored state, and neither may look unsaved.
      const root = '27000000-0000-4000-8000-000000000001';
      const s1 = '27000000-0000-4000-8000-000000000002';
      final built = WebworkDocument.of(rootId: root, sections: [
        WebworkSection(
            id: root, headline: 'Root', type: WebworkSectionType.container),
        WebworkSection(id: s1, headline: '', type: WebworkSectionType.text),
      ]);
      expect(built.dirty, isFalse);

      final medium = TomMemoryBundleMedium();
      await const WebworkBundleStore().save(built, medium);
      final loaded = await const WebworkBundleStore().load(medium);

      expect(loaded.sections.keys, containsAll([root, s1]));
      expect(loaded.dirty, isFalse,
          reason: 'a load that dirtied the document would make every open look '
              'unsaved');
      expect(loaded.unsavedSectionIds, isEmpty);
    });

    test('WONEPRPB27-12: a field mutation stamps modified; preferences do not '
        '[0810]', () {
      final doc = documentWithRoot();
      // Stamped a minute ago, not by the clock: the write must move `modified`
      // off a stamp the clock has passed. A section created a statement
      // before the write can carry the write's own clock reading where the
      // clock ticks coarsely (Windows, ~16 ms), which says nothing about the
      // write.
      doc.attachSection(WebworkSection(
        id: 's1',
        headline: '',
        type: WebworkSectionType.text,
        created: DateTime.now().subtract(const Duration(minutes: 1)),
      ));
      final before = doc.sections['s1']!.modified;
      final rootBefore = doc.sections['root']!.modified;

      doc.updateHeadline('s1', 'Renamed');
      doc.updatePreferences(
          WebworkPreferences.scriptingGroup, {'profile': 'agent'});

      expect(doc.sections['s1']!.modified.isAfter(before) ||
          doc.sections['s1']!.modified == before, isTrue);
      expect(doc.sections['s1']!.modified, isNot(equals(before)),
          reason: 'a field write is what `modified` measures');
      expect(doc.sections['root']!.modified, rootBefore,
          reason: 'preferences belong to the document; no section changed');
      expect(doc.dirty, isTrue);
    });
  });

  group('WONEPRPB27 §5 — the index converges from events, not a rebuild', () {
    test('WONEPRPB27-13: a body edit reaches the index with no addDocument '
        '[0810]', () {
      final doc = documentWithRoot();
      final search = WebworkSearch();
      final sub = search.follow('doc', doc);
      addTearDown(sub.cancel);

      doc.createSection(
        id: 's1',
        type: WebworkSectionType.text,
        headline: 'Notes',
        parentId: 'root',
      );
      doc.updateContent('s1', {
        'blocks': [
          {
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'shibboleth'}
              ]
            }
          }
        ],
      });

      final hits = search.query(const WebworkSearchQuery(text: 'shibboleth'));
      expect(hits.map((e) => e.sectionId), ['s1'],
          reason: 'the index is a function of the change stream; nothing here '
              'called addDocument a second time');
    });

    test('WONEPRPB27-14: a deletion leaves the index [0810]', () {
      final doc = documentWithRoot();
      doc.createSection(
        id: 's1',
        type: WebworkSectionType.text,
        headline: 'Ephemeral',
        parentId: 'root',
      );
      final search = WebworkSearch();
      final sub = search.follow('doc', doc);
      addTearDown(sub.cancel);

      expect(search.query(const WebworkSearchQuery(text: 'Ephemeral')),
          hasLength(1));
      doc.deleteSection('s1');
      expect(search.query(const WebworkSearchQuery(text: 'Ephemeral')),
          isEmpty);
    });

    test('WONEPRPB27-15: re-categorizing a parent moves its descendants '
        '[0810]', () {
      final doc = documentWithRoot();
      doc.createSection(
        id: 'parent',
        type: WebworkSectionType.container,
        headline: 'Chapter',
        parentId: 'root',
      );
      doc.createSection(
        id: 'child',
        type: WebworkSectionType.text,
        headline: 'Leaf',
        parentId: 'parent',
      );
      final search = WebworkSearch();
      final sub = search.follow('doc', doc);
      addTearDown(sub.cancel);

      expect(search.query(const WebworkSearchQuery(category: 'alpha')),
          isEmpty);

      // One `metaChanged` on the parent. The child's own list is untouched, so
      // an index that reindexed only the event's section would keep answering
      // "no" here — which is the failure mode the §3 sweep exists for.
      doc.updateCategories('parent', ['alpha']);

      final hits = search.query(const WebworkSearchQuery(category: 'alpha'));
      expect(hits.map((e) => e.sectionId).toSet(), {'parent', 'child'});
    });

    test('WONEPRPB27-16: re-parenting moves inheritance without touching any '
        "section's own list [0810]", () {
      final doc = documentWithRoot();
      doc.createSection(
        id: 'a',
        type: WebworkSectionType.container,
        categories: ['alpha'],
        parentId: 'root',
      );
      doc.createSection(
        id: 'b',
        type: WebworkSectionType.container,
        categories: ['beta'],
        parentId: 'root',
      );
      doc.createSection(
        id: 'leaf',
        type: WebworkSectionType.text,
        headline: 'Leaf',
        parentId: 'a',
      );
      final search = WebworkSearch();
      final sub = search.follow('doc', doc);
      addTearDown(sub.cancel);

      expect(
          search
              .query(const WebworkSearchQuery(category: 'alpha'))
              .map((e) => e.sectionId),
          contains('leaf'));

      // A pure structural move: one `childrenChanged` on each parent, and no
      // event at all on `leaf`.
      doc.moveChild('a', 0, 'b', 0);

      expect(
          search
              .query(const WebworkSearchQuery(category: 'alpha'))
              .map((e) => e.sectionId),
          isNot(contains('leaf')));
      expect(
          search
              .query(const WebworkSearchQuery(category: 'beta'))
              .map((e) => e.sectionId),
          contains('leaf'));
    });

    test('WONEPRPB27-17: an undo converges the index the same way an edit does '
        '[0810]', () {
      final doc = documentWithRoot();
      doc.createSection(
        id: 's1',
        type: WebworkSectionType.text,
        headline: 'Original',
        parentId: 'root',
      );
      final recorder = _Recorder();
      doc.recorder = recorder;
      final search = WebworkSearch();
      final sub = search.follow('doc', doc);
      addTearDown(sub.cancel);

      doc.updateHeadline('s1', 'Rewritten');
      expect(search.query(const WebworkSearchQuery(text: 'Rewritten')),
          hasLength(1));

      recorder.recorded.single.undo(doc);

      expect(search.query(const WebworkSearchQuery(text: 'Rewritten')),
          isEmpty);
      expect(search.query(const WebworkSearchQuery(text: 'Original')),
          hasLength(1),
          reason: 'an undo is a mutation; an index that needed to know the '
              'difference would have a second, untested code path');
    });

    test('WONEPRPB27-18: preferences and conflicts leave the index alone '
        '[0810]', () {
      final doc = documentWithRoot();
      doc.createSection(
        id: 's1',
        type: WebworkSectionType.text,
        headline: 'Stable',
        parentId: 'root',
      );
      final search = WebworkSearch();
      final sub = search.follow('doc', doc);
      addTearDown(sub.cancel);
      final before = search.entries.map((e) => e.sectionId).toList();

      doc.updatePreferences(
          WebworkPreferences.scriptingGroup, {'profile': 'agent'});
      doc.recordConflict(TomConflictRecord<WebworkSection>(key: 's1'));

      expect(search.entries.map((e) => e.sectionId).toList(), before);
    });

    test('WONEPRPB27-19: cancelling the subscription stops convergence [0810]',
        () {
      final doc = documentWithRoot();
      final search = WebworkSearch();
      unawaited(search.follow('doc', doc).cancel());

      doc.createSection(
        id: 's1',
        type: WebworkSectionType.text,
        headline: 'Late',
        parentId: 'root',
      );

      expect(search.query(const WebworkSearchQuery(text: 'Late')), isEmpty,
          reason: 'a closed document must not keep an index alive');
    });
  });

  group('WONEPRPB27 §7 — a group undoes to the exact pre-mutation state', () {
    test('WONEPRPB27-20: fields and stamps are restored exactly [0810]', () {
      final doc = documentWithRoot();
      doc.createSection(
        id: 's1',
        type: WebworkSectionType.text,
        headline: 'Before',
        categories: ['docs'],
        content: {'blocks': <Object?>[]},
        parentId: 'root',
      );
      final recorder = _Recorder();
      doc.recorder = recorder;

      final section = doc.sections['s1']!;
      final beforeHeadline = section.headline;
      final beforeType = section.type;
      final beforeCategories = [...section.categories];
      final beforeContent = {...section.content};
      final beforeModified = section.modified;
      final beforeRootChildren = [...doc.sections['root']!.children];
      final beforeRootModified = doc.sections['root']!.modified;

      doc.runGroup('Restructure', () {
        doc.updateHeadline('s1', 'After');
        doc.updateCategories('s1', ['+api']);
        doc.updateType('s1', WebworkSectionType.todo);
        doc.updateContent('s1', {
          'items': [
            {'id': 't1', 'title': 'x', 'status': 'not-started'}
          ]
        });
        doc.createSection(id: 's2', type: WebworkSectionType.text, parentId: 'root');
      });

      expect(recorder.recorded, hasLength(1),
          reason: 'a group is one undo entry, however many steps it took');
      recorder.recorded.single.undo(doc);

      final after = doc.sections['s1']!;
      expect(after.headline, beforeHeadline);
      expect(after.type, beforeType);
      expect(after.categories, beforeCategories);
      expect(after.content, beforeContent);
      expect(after.modified, beforeModified,
          reason: 'a restored body under a fresh stamp is a section that still '
              'looks edited, and the next §8.3 merge believes stamps');
      expect(doc.sections.containsKey('s2'), isFalse);
      expect(doc.sections['root']!.children, beforeRootChildren);
      expect(doc.sections['root']!.modified, beforeRootModified);
    });

    test('WONEPRPB27-21: a group is undone newest-first [0810]', () {
      final doc = documentWithRoot();
      doc.createSection(id: 's1', type: WebworkSectionType.text);
      final recorder = _Recorder();
      doc.recorder = recorder;

      doc.runGroup('Three renames', () {
        doc.updateHeadline('s1', 'one');
        doc.updateHeadline('s1', 'two');
        doc.updateHeadline('s1', 'three');
      });
      expect(doc.sections['s1']!.headline, 'three');

      recorder.recorded.single.undo(doc);

      expect(doc.sections['s1']!.headline, '',
          reason: 'replaying inverses oldest-first would leave "two" behind — '
              'each inverse restores the state its own step replaced');
    });

    test('WONEPRPB27-22: a failed run rolls back and records nothing [0810]',
        () {
      final doc = documentWithRoot();
      doc.createSection(
        id: 's1',
        type: WebworkSectionType.text,
        headline: 'Intact',
        parentId: 'root',
      );
      final recorder = _Recorder();
      doc.recorder = recorder;
      final beforeChildren = [...doc.sections['root']!.children];
      final beforeModified = doc.sections['s1']!.modified;

      expect(
        () => doc.runGroup<void>('Script run', () {
          doc.updateHeadline('s1', 'Half-written');
          doc.createSection(
              id: 's2', type: WebworkSectionType.text, parentId: 'root');
          throw StateError('script threw');
        }),
        throwsA(isA<StateError>()),
      );

      expect(doc.sections['s1']!.headline, 'Intact');
      expect(doc.sections['s1']!.modified, beforeModified);
      expect(doc.sections.containsKey('s2'), isFalse);
      expect(doc.sections['root']!.children, beforeChildren);
      expect(recorder.recorded, isEmpty,
          reason: 'D32 §3.1: a run that fails leaves the document exactly as '
              'it found it and pushes no undo entry');
    });

    test('WONEPRPB27-23: a failed run leaves the group stack balanced [0810]',
        () {
      final doc = documentWithRoot();
      doc.createSection(id: 's1', type: WebworkSectionType.text);
      final recorder = _Recorder();
      doc.recorder = recorder;

      expect(
        () => doc.runGroup<void>('Outer', () {
          doc.beginGroup('Inner never closed');
          doc.updateHeadline('s1', 'x');
          throw StateError('threw inside a nested group');
        }),
        throwsA(isA<StateError>()),
      );

      // If the stack were still holding the abandoned inner group, this write
      // would land in it and never reach the recorder.
      doc.updateHeadline('s1', 'after');
      expect(recorder.recorded, hasLength(1));
      expect(doc.sections['s1']!.headline, 'after');
    });

    test('WONEPRPB27-24: an empty group is dropped [0810]', () {
      final doc = documentWithRoot();
      final recorder = _Recorder();
      doc.recorder = recorder;

      doc.runGroup('Nothing happened', () {});

      expect(recorder.recorded, isEmpty);
    });

    test('WONEPRPB27-25: undoing a deletion restores the section and the slot '
        '[0810]', () {
      final doc = documentWithRoot();
      doc.createSection(
        id: 's1',
        type: WebworkSectionType.text,
        headline: 'Deleted',
        parentId: 'root',
      );
      final recorder = _Recorder();
      doc.recorder = recorder;
      final beforeChildren = [...doc.sections['root']!.children];

      doc.deleteSection('s1');
      expect(doc.sections.containsKey('s1'), isFalse);
      expect(doc.sections['root']!.children, isEmpty);

      recorder.recorded.single.undo(doc);

      expect(doc.sections['s1']!.headline, 'Deleted');
      expect(doc.sections['root']!.children, beforeChildren,
          reason: 'deleteSection is one group: the section and every slot that '
              'pointed at it come back in one step');
    });

    test('WONEPRPB27-26: a restored section is owned again, so its next write '
        'goes through the document [0810]', () {
      final doc = documentWithRoot();
      doc.createSection(id: 's1', type: WebworkSectionType.text);
      final recorder = _Recorder();
      doc.recorder = recorder;

      doc.deleteSection('s1');
      recorder.recorded.single.undo(doc);

      final restored = doc.sections['s1']!;
      expect(restored.document, same(doc));

      final events = observe(doc);
      webworkWriteContent(restored, {'blocks': <Object?>[]});
      expect(events.single.kind, WebworkChangeKind.contentChanged,
          reason: 'a detach that did not re-own on restore would turn the '
              'section into a silent draft — the one write path S8 forbids '
              'growing a second of');
    });
  });
}
