/// woneqr34 — D2 model integrity (items 1–6 of the todo).
///
/// 1. §2.3: a failing operation leaves nothing behind; the root cannot be
///    deleted; an id cannot be attached twice; integrate checks the host
///    first; every operation leaves a document that saves and reloads.
/// 2. §7 / §8.2: a merge edits the open document as one undoable `merge`
///    group, on the save path and the sync path alike.
/// 3. S8: the non-recording writes are confined, and the audit proves it.
/// 4. §8.2: an undone rename says `metaChanged`; a no-op record says nothing.
/// 5. §8.3: load-time structure problems are `WebworkFormatException`s that
///    name the container and the section; misuse of the API is an
///    `ArgumentError` or a `StateError`.
/// 6. §2.2: tree paths are `(parent, index)` hops, so slots stay apart.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_core_storage/testing.dart';

import '../tool/package_seams.dart';
import 'support/sync_devices.dart' as sync;

const idRoot = '34000001-0000-4000-8000-000000000001';
const idA = '3400000a-0000-4000-8000-00000000000a';
const idB = '3400000b-0000-4000-8000-00000000000b';
const idC = '3400000c-0000-4000-8000-00000000000c';
const idText = '340000d0-0000-4000-8000-0000000000d0';
const idTemplate = '340000e0-0000-4000-8000-0000000000e0';
const idExtracted = '340000f1-0000-4000-8000-0000000000f1';
const locator = 'mem:/woneqr34/doc.webwork';

/// Every id in this file differs in its first eight hex digits, which is what
/// a bundle names a section file by (format spec §5.2).

final t0 = DateTime.utc(2026, 10, 2, 9);

Map<String, Object?> paragraph(String id, String text) => {
      'id': id,
      'type': 'paragraph',
      'data': {
        'delta': [
          {'insert': text},
        ],
      },
    };

WebworkSection container(String id, String headline,
        {List<String> children = const [], List<String> categories = const []}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.container,
      categories: categories,
      created: t0,
      modified: t0,
      children: [for (final c in children) WebworkChild(ref: WebworkRef.section(c))],
    );

WebworkSection textSection(String id, String headline) => WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      created: t0,
      modified: t0,
      content: {
        'format': webworkDocFormat,
        'blocks': [paragraph('p1', 'One'), paragraph('p2', 'Two')],
      },
    );

/// Root → A → B, root → C; C is a text section.
WebworkDocument tree() => WebworkDocument.of(rootId: idRoot, sections: [
      container(idRoot, 'Root', children: [idA, idC]),
      container(idA, 'A', children: [idB]),
      container(idB, 'B'),
      textSection(idC, 'C'),
    ]);

class Recorder implements WebworkMutationRecorder {
  final recorded = <WebworkMutation>[];
  @override
  void record(WebworkMutation mutation) => recorded.add(mutation);

  @override
  void recordAnnotation(WebworkAnnotationEdit edit) =>
      throw UnsupportedError('no annotation is recorded in this test');

  @override
  Future<T> group<T>(String label, Future<T> Function() body) => body();
}

List<WebworkChangeEvent> observe(WebworkDocument doc) {
  final events = <WebworkChangeEvent>[];
  doc.changes.listen(events.add);
  return events;
}

const sectionCodec = WebworkSectionCodec();

/// The whole document as plain data, sections keyed by id.
Map<String, Object?> snapshot(WebworkDocument doc) => {
      'root': doc.rootId,
      for (final s in doc.sections.values) s.id: sectionCodec.toMap(s),
      'preferences': doc.preferences.toMap(),
      'conflicts': [
        for (final c in doc.conflicts) '${c.key}:${c.loser}',
      ],
    };

final kdbxKey = Credentials(ProtectedValue.fromString('woneqr34'));

/// Saves [doc] in both serializations and reads it back; returns the two
/// reloaded documents.
Future<List<WebworkDocument>> roundTrip(WebworkDocument doc) async {
  final medium = TomMemoryBundleMedium();
  await const WebworkBundleStore().save(doc, medium, now: t0);
  final fromBundle =
      await const WebworkBundleStore().load(medium, locator: locator);
  final kdbx = WebworkKdbxStore();
  final file = await kdbx.load(await kdbx.saveBytes(kdbx.create(doc, kdbxKey)),
      kdbxKey);
  final fromKdbx = kdbx.read(file, locator: locator);
  return [fromBundle, fromKdbx];
}

/// Asserts that [doc] saves and reloads to the same sections in both modes.
Future<void> expectSerializable(WebworkDocument doc, String after) async {
  for (final reloaded in await roundTrip(doc)) {
    expect(reloaded.rootId, doc.rootId, reason: after);
    expect(reloaded.sections.keys.toSet(), doc.sections.keys.toSet(),
        reason: after);
    for (final s in doc.sections.values) {
      final back = sectionCodec.toMap(reloaded.sections[s.id]!)
        ..remove('modified')
        ..remove('created');
      final here = sectionCodec.toMap(s)
        ..remove('modified')
        ..remove('created');
      expect(back, here, reason: '$after: section ${s.id}');
    }
  }
}

void main() {
  // ── 1. §2.3 operations run as groups ────────────────────────────────────

  group('item 1 — §2.3 operations are whole or not at all', () {
    test(
        'WONEQR34-1: createSection under a parent that does not exist leaves '
        'no orphan, no dirty flag, no unsaved id and no undo entry [1002]',
        () {
      final doc = tree();
      final recorder = Recorder();
      doc.recorder = recorder;
      final before = snapshot(doc);

      expect(
        () => doc.createSection(
          id: '340000ff-0000-4000-8000-0000000000ff',
          type: WebworkSectionType.text,
          parentId: '3400dead-0000-4000-8000-00000000dead',
        ),
        throwsArgumentError,
      );

      expect(snapshot(doc), before);
      expect(doc.dirty, isFalse);
      expect(doc.unsavedSectionIds, isEmpty);
      expect(recorder.recorded, isEmpty);
    });

    test(
        'WONEQR34-2: createSection with a held id is refused before anything is '
        'applied [1002]', () {
      final doc = tree();
      final events = observe(doc);
      expect(
        () => doc.createSection(
            id: idB, type: WebworkSectionType.text, parentId: idRoot),
        throwsArgumentError,
      );
      expect(events, isEmpty);
      expect(doc.sections[idB]!.type, WebworkSectionType.container);
    });

    test('WONEQR34-3: the root cannot be deleted or detached [1002]', () {
      final doc = tree();
      final recorder = Recorder();
      doc.recorder = recorder;
      expect(() => doc.deleteSection(idRoot), throwsArgumentError);
      expect(() => doc.detachSection(idRoot), throwsArgumentError);
      expect(doc.sections.containsKey(idRoot), isTrue);
      expect(doc.dirty, isFalse);
      expect(recorder.recorded, isEmpty);
    });

    test(
        'WONEQR34-4: deleteSection and a cross-parent moveChild are one undo '
        'entry each, and an undo restores every slot [1002]', () async {
      final doc = tree();
      final stack = WebworkUndoStack(doc);
      addTearDown(stack.dispose);

      doc.moveChild(idA, 0, idRoot, 0);
      expect(stack.undoCount, 1);
      expect(doc.sections[idRoot]!.children.first.ref.sectionId, idB);

      doc.deleteSection(idB);
      expect(stack.undoCount, 2);
      expect(doc.sections.containsKey(idB), isFalse);

      await stack.undo();
      await stack.undo();
      expect(snapshot(doc)..remove(idRoot)..remove(idA),
          snapshot(tree())..remove(idRoot)..remove(idA));
      expect(doc.sections[idA]!.children.single.ref.sectionId, idB);
      expect(doc.sections[idRoot]!.children.map((c) => c.ref.sectionId),
          [idA, idC]);
    });

    test(
        'WONEQR34-5: a moveChild that names a missing slot or parent changes '
        'nothing and records nothing [1002]', () {
      final doc = tree();
      final recorder = Recorder();
      doc.recorder = recorder;
      final before = snapshot(doc);
      expect(() => doc.moveChild(idA, 5, idRoot, 0), throwsRangeError);
      expect(() => doc.moveChild(idA, 0, idText, 0), throwsArgumentError);
      expect(snapshot(doc), before);
      expect(recorder.recorded, isEmpty);
      expect(doc.dirty, isFalse);
    });

    test(
        'WONEQR34-6: attachSection refuses an id the document already holds, '
        'and the held section is untouched [1002]', () {
      final doc = tree();
      final held = doc.sections[idB]!;
      expect(
        () => doc.attachSection(textSection(idB, 'Impostor')),
        throwsArgumentError,
      );
      expect(identical(doc.sections[idB], held), isTrue);
      expect(held.headline, 'B');
      expect(doc.dirty, isFalse);
    });

    test(
        'WONEQR34-7: webworkIntegrateReferences keeps a section the host '
        'already holds and never overwrites it [1002]', () {
      const other = 'mem:/woneqr34/other.webwork';
      const here = 'mem:/woneqr34/host.webwork';
      final external = WebworkDocument.of(rootId: idRoot, sections: [
        container(idRoot, 'Other root', children: [idB]),
        container(idB, 'Their B'),
      ]);
      final host = WebworkDocument.of(rootId: idA, sections: [
        WebworkSection(
          id: idA,
          headline: 'Host',
          type: WebworkSectionType.container,
          created: t0,
          modified: t0,
          children: [
            const WebworkChild(
                ref: WebworkRef(documentLocator: other, sectionId: idC)),
            const WebworkChild(
                ref: WebworkRef(documentLocator: other, sectionId: idB)),
          ],
        ),
        container(idB, 'Our B'),
      ]);
      external.attachSection(container(idC, 'Their C'));
      final held = host.sections[idB];

      final result = webworkIntegrateReferences(
        host: host,
        integrations: const [
          WebworkIntegration(
              sourceLocator: other, mode: WebworkIntegrationMode.deep),
        ],
        resolver: WebworkOpenDocuments({here: host, other: external}),
        hostEncrypted: false,
      );
      expect(result.integratedIds, [idC]);
      expect(result.dedupedIds, [idB]);
      expect(identical(host.sections[idB], held), isTrue);
      expect(host.sections[idB]!.headline, 'Our B');
      // Same UUID, same section: the reference resolves to the host's copy.
      expect(host.sections[idA]!.children.map((c) => c.ref).toList(),
          [WebworkRef.section(idC), WebworkRef.section(idB)]);
    });

    test(
        'WONEQR34-8: every §2.3 operation leaves a document that saves and '
        'reloads, in both serializations [1002]', () async {
      final doc = WebworkDocument.of(rootId: idRoot, sections: [
        container(idRoot, 'Root', children: [idA, idText]),
        container(idA, 'A', children: [idB]),
        container(idB, 'B'),
        textSection(idText, 'Notes'),
        container(idTemplate, 'Meeting template').clone(),
      ]);
      doc.updateTemplate(idTemplate, true);
      await expectSerializable(doc, 'updateTemplate');

      final steps = <String, void Function()>{
        'createSection': () => doc.createSection(
            id: idC,
            type: WebworkSectionType.container,
            headline: 'C',
            parentId: idRoot),
        'insertChild': () => doc.insertChild(idC, null, WebworkRef.section(idB)),
        'removeChild': () => doc.removeChild(idC, 0),
        'moveChild (one parent)': () => doc.moveChild(idRoot, 0, idRoot, 2),
        'moveChild (two parents)': () => doc.moveChild(idA, 0, idC, 0),
        'setChildren': () => doc.setChildren(idA, [
              const WebworkChild(ref: WebworkRef.section(idB), alias: 'Bee'),
            ]),
        'updateHeadline': () => doc.updateHeadline(idB, 'Renamed'),
        'updateCategories': () =>
            doc.updateCategories(idB, ['docs', '+api']),
        'updateContent': () => doc.updateContent(idText, {
              'format': webworkDocFormat,
              'blocks': [
                paragraph('p1', 'One'),
                paragraph('p2', 'Two'),
                paragraph('p3', 'Three'),
              ],
            }),
        'updatePresentation': () => doc.updatePresentation(
            idB, const WebworkPresentation(slide: true, notes: 'n')),
        'updateType': () => doc.updateType(idC, WebworkSectionType.text),
        'extractToSection': () => webworkExtractSelection(
              host: doc.sections[idText]!,
              selection: const WebworkBlockRange(0, 1),
              target: WebworkSectionType.text,
              newSectionId: idExtracted,
              newId: () => 'x${doc.sections.length}',
            ),
        'inlineSection': () => webworkInlineEmbedded(
              host: doc.sections[idText]!,
              ref: const WebworkRef.section(
                  idExtracted),
              newId: () => 'y${doc.sections.length}',
            ),
        'instantiateTemplate': () {
          var n = 0;
          webworkInstantiateTemplate(
            document: doc,
            templateId: idTemplate,
            parentId: idRoot,
            newId: () =>
                '341${(n++).toString().padLeft(5, '0')}-0000-4000-8000-000000000100',
            now: t0,
          );
        },
        'updatePreferences': () => doc.updatePreferences('scripting', {
              'profile': 'none',
            }),
        'recordConflict': () => doc.recordConflict(
            TomConflictRecord<WebworkSection>(key: idB, retained: container(idB, 'Old B'))),
        'resolveConflict': () => doc.resolveConflict(idB),
        'deleteSection': () => doc.deleteSection(idB),
        'attachSection': () => doc.attachSection(container(idB, 'B again')),
        'detachSection': () => doc.detachSection(idB),
      };
      for (final step in steps.entries) {
        step.value();
        await expectSerializable(doc, step.key);
      }
    });
  });

  // ── 2. a merge edits the open document ──────────────────────────────────

  group('item 2 — a merge is one undoable group on the open document', () {
    test(
        'WONEQR34-9: a save that loses its race merges into the document it '
        'was given, as one "merge" entry an undo reverses in one step [1002]',
        () async {
      final remote = TomMemoryRemote();
      final a = await sync.seedRemote(remote);
      final b = await sync.joinRemote(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);
      final doc = b.open.document;
      final stack = WebworkUndoStack(doc);
      addTearDown(stack.dispose);

      a.edit(sync.idTasks, 'theirs', when: sync.at(4));
      await a.store.save(a.open);
      b.edit(sync.idIntro, 'ours', when: sync.at(5));
      expect(stack.undoCount, 1);

      final events = observe(doc);
      final result = await b.store.save(b.open);

      expect(result.attempts, 2, reason: 'precondition: the save lost a race');
      expect(identical(b.open.document, doc), isTrue);
      expect(doc.sections[sync.idTasks]!.content['text'], 'theirs');
      expect(doc.sections[sync.idIntro]!.content['text'], 'ours');
      expect(events.map((e) => e.origin).toSet(), {WebworkChangeOrigin.merge});
      expect(events.where((e) => e.sectionId == sync.idTasks), isNotEmpty);
      expect(stack.undoCount, 2, reason: 'one entry for the merge');
      expect(stack.manager.nextUndoLabel, webworkMergeLabel);

      await stack.undo();
      expect(doc.sections[sync.idTasks]!.content['text'], 'original tasks',
          reason: 'one undo restores the pre-merge document');
      expect(doc.sections[sync.idIntro]!.content['text'], 'ours',
          reason: 'and leaves the edit before it alone');
      expect(stack.undoCount, 1);
    });

    test(
        'WONEQR34-10: a sync pull merges into the open document, keeps the '
        'history, leaves a level document clean, and is undone in one step '
        '[1002]', () async {
      final remote = TomMemoryRemote();
      final a = await sync.seedRemote(remote);
      final b = await sync.joinRemote(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);
      final doc = b.document;
      final stack = WebworkUndoStack(doc);
      addTearDown(stack.dispose);
      final events = observe(doc);

      a.edit(sync.idIntro, 'from a', when: sync.at(1));
      await a.engine.syncNow();
      await b.engine.syncNow();

      expect(identical(b.document, doc), isTrue);
      expect(doc.sections[sync.idIntro]!.content['text'], 'from a');
      expect(events, isNotEmpty);
      expect(events.every((e) => e.origin == WebworkChangeOrigin.merge),
          isTrue);
      expect(doc.dirty, isFalse,
          reason: 'it holds nothing the container does not');
      expect(b.engine.state, TomSyncState.clean);
      expect(stack.undoCount, 1);
      expect(stack.manager.nextUndoLabel, webworkMergeLabel);

      await stack.undo();
      expect(doc.sections[sync.idIntro]!.content['text'], 'original intro');
      expect(doc.dirty, isTrue, reason: 'undoing a merge is a local change');
    });

    test(
        'WONEQR34-11: a merge that settles a conflict records it in the same '
        'group, and the undo takes the record away with the section [1002]',
        () async {
      final base = sync.seedDoc();
      final ours = sync.seedDoc();
      final stack = WebworkUndoStack(ours);
      addTearDown(stack.dispose);
      ours.updateContent(sync.idIntro, {'text': 'ours'});
      final theirs = WebworkDocument.of(rootId: sync.idRoot, sections: [
        sync.rootSection([sync.idIntro, sync.idTasks]),
        sync.text(sync.idIntro, 'theirs', modified: DateTime.utc(2100)),
        sync.text(sync.idTasks, 'original tasks'),
      ]);

      final result = webworkMergeInto(ours, theirs, base: base);

      expect(result.conflicts.single.key, sync.idIntro);
      expect(ours.sections[sync.idIntro]!.content['text'], 'theirs');
      expect(ours.conflictFor(sync.idIntro), isNotNull);
      expect(stack.undoCount, 2);

      await stack.undo();
      expect(ours.sections[sync.idIntro]!.content['text'], 'ours');
      expect(ours.conflictFor(sync.idIntro), isNull);
    });

    test(
        'WONEQR34-12: a merge brings a preference group this build does not '
        'know, whole, and its undo takes it away again [1002]', () async {
      final ours = sync.seedDoc();
      final stack = WebworkUndoStack(ours);
      addTearDown(stack.dispose);
      final theirs = WebworkDocument.of(
        rootId: sync.idRoot,
        sections: [
          for (final s in sync.seedDoc().sections.values) s.clone(),
        ],
        preferences: WebworkPreferences.fromMap({
          'someFutureGroup': {'k': 1},
        }),
      )..version = 9;

      webworkMergeInto(ours, theirs, base: sync.seedDoc());
      expect(ours.preferences['someFutureGroup'], {'k': 1});
      expect(ours.version, 9);

      await stack.undo();
      expect(ours.preferences['someFutureGroup'], isNull);
    });

    test(
        'WONEQR34-13: a merge result for another root is refused before '
        'anything is applied [1002]', () {
      final ours = tree();
      final other = WebworkDocument.of(
          rootId: idB, sections: [container(idB, 'B')]);
      expect(() => webworkMergeInto(ours, other, base: tree()),
          throwsA(isA<TomMergeRefusedException>()));
      expect(ours.dirty, isFalse);
    });
  });

  // ── 3. S8: no public non-recording writes ───────────────────────────────

  group('item 3 — the non-recording writes are confined', () {
    final webworkRoot = resolveWebworkRoot(Directory.current.path);
    final scratch = Directory(
        p.join(resolveWorkspaceRoot(webworkRoot), 'ztmp', 'woneqr34'));
    var counter = 0;
    String fixture(Map<String, String> files) {
      final root = p.join(scratch.path, 'f${counter++}');
      final dir = Directory(root);
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      for (final entry in files.entries) {
        final file = File(p.join(root, entry.key));
        file.parent.createSync(recursive: true);
        file.writeAsStringSync(entry.value);
      }
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      return root;
    }

    String pubspec(String name) =>
        'name: $name\nenvironment:\n  sdk: ^3.10.8\n';
    // Spelled in pieces, so this file names none of them as a call.
    final adopt = 'adopt' 'Section';
    final adoptConflicts = 'adopt' 'Conflicts';
    final restoreChildren = 'restore' 'Children';
    final declarer = [
      for (final member in nonRecordingWriteAllowList.keys)
        '  @internal\n  void $member() {}\n',
    ].join();
    List<SeamViolation> ruleOf(List<SeamViolation> all) => [
          for (final v in all)
            if (v.message.contains('records nothing') ||
                v.message.contains('WebworkOpenDocument.document') ||
                v.message.contains('as @internal'))
              v,
        ];

    test('WONEQR34-14: the real tree confines every one of them [1002]', () {
      expect(ruleOf(auditWritePath(webworkRoot)), isEmpty);
    });

    test(
        'WONEQR34-15: a call or a tear-off outside the allowed files fires, in '
        'lib and test alike; the allowed files and comments do not [1002]', () {
      final root = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/src/model/document.dart': declarer,
        'tom_webwork_core/lib/src/store/bundle_store.dart':
            'void f(d, s) { d.$adopt(s); d.$adoptConflicts([]); }\n',
        'tom_webwork_core/test/support/section_fixtures.dart':
            'void f(d, e) { d.$restoreChildren(e); d.$adopt(e); }\n',
        'tom_webwork_core/test/some_test.dart':
            'void main() { final f = d.$restoreChildren; }\n',
        'tom_webwork_ui/pubspec.yaml': pubspec('tom_webwork_ui'),
        'tom_webwork_ui/lib/src/importer.dart':
            '// Never calls d.$adopt(s).\nvoid f(d) { d.$adoptConflicts([]); }\n',
      });
      final found = ruleOf(auditWritePath(root));
      final messages = found.map((v) => v.message).join('\n');
      expect(found.map((v) => v.seam), everyElement('S8'));
      expect(found, hasLength(3));
      expect(messages, contains('importer.dart'));
      expect(messages, contains('some_test.dart'));
      expect(
          found.singleWhere((v) => v.message.contains('section_fixtures.dart'))
              .message,
          contains('(1: $adopt)'),
          reason: 'the fixture file is allowed the restore path, not the load '
              'path');
      expect(messages, isNot(contains('bundle_store.dart')));
    });

    test(
        'WONEQR34-16: a member that is renamed or published, and a handle '
        'whose document can be swapped, fail the audit [1002]', () {
      final root = fixture({
        'tom_webwork_core/pubspec.yaml': pubspec('tom_webwork_core'),
        'tom_webwork_core/lib/src/model/document.dart':
            declarer.replaceFirst('  @internal\n  void $adopt', '  void $adopt'),
        'tom_webwork_core/lib/src/storage/document_store.dart':
            'class WebworkOpenDocument {\n  WebworkDocument document;\n}\n',
      });
      final messages =
          ruleOf(auditWritePath(root)).map((v) => v.message).join('\n');
      expect(messages, contains('"$adopt" as @internal'));
      expect(messages, contains('WebworkOpenDocument.document is not a final'));
    });

    test(
        'WONEQR34-17: the load path refuses an id the document already holds '
        '[1002]', () {
      final doc = tree();
      expect(() => doc.adoptSection(container(idB, 'Twice')),
          throwsA(isA<StateError>()));
      expect(doc.sections[idB]!.headline, 'B');
    });

    test('WONEQR34-18: construction refuses two sections with one id [1002]',
        () {
      expect(
        () => WebworkDocument.of(
            rootId: idRoot,
            sections: [container(idRoot, 'R'), container(idRoot, 'R')]),
        throwsArgumentError,
      );
      expect(tree().dirty, isFalse, reason: 'construction is not a write');
    });
  });

  // ── 4. §8.2 events ──────────────────────────────────────────────────────

  group('item 4 — events say what changed', () {
    test(
        'WONEQR34-19: undoing a rename or a category edit emits metaChanged, '
        'undoing a body edit contentChanged [1002]', () async {
      final doc = tree();
      final stack = WebworkUndoStack(doc);
      addTearDown(stack.dispose);
      doc.updateHeadline(idB, 'Renamed');
      doc.updateCategories(idA, ['docs']);
      doc.updateContent(idC, {'format': webworkDocFormat, 'blocks': []});
      final events = observe(doc);

      await stack.undo();
      await stack.undo();
      await stack.undo();

      expect(
        [for (final e in events) (e.sectionId, e.kind, e.origin)],
        [
          (idC, WebworkChangeKind.contentChanged, WebworkChangeOrigin.undo),
          (idA, WebworkChangeKind.metaChanged, WebworkChangeOrigin.undo),
          (idB, WebworkChangeKind.metaChanged, WebworkChangeOrigin.undo),
        ],
      );
    });

    test(
        'WONEQR34-20: recording a conflict record equal to the held one '
        'returns null, emits nothing, records nothing and does not dirty '
        '[1002]', () {
      final doc = tree();
      doc.recordConflict(TomConflictRecord<WebworkSection>(
          key: idB, loser: 'l', retained: container(idB, 'Old')));
      doc.markClean();
      final recorder = Recorder();
      doc.recorder = recorder;
      final events = observe(doc);

      final inverse = doc.recordConflict(TomConflictRecord<WebworkSection>(
          key: idB, loser: 'l', retained: container(idB, 'Old')));

      expect(inverse, isNull);
      expect(events, isEmpty);
      expect(recorder.recorded, isEmpty);
      expect(doc.dirty, isFalse);

      expect(
        doc.recordConflict(TomConflictRecord<WebworkSection>(
            key: idB, loser: 'l', retained: container(idB, 'Older'))),
        isNotNull,
        reason: 'a different retained state is a change',
      );
    });
  });

  // ── 5. §8.3 error classes ───────────────────────────────────────────────

  group('item 5 — format exceptions on load, program errors at runtime', () {
    const bundles = WebworkBundleStore();

    Matcher formatError({String? sectionId, Pattern message = ''}) =>
        isA<WebworkFormatException>()
            .having((e) => e.location, 'location', locator)
            .having((e) => e.sectionId, 'sectionId', sectionId)
            .having((e) => e.message, 'message', contains(message));

    Future<TomMemoryBundleMedium> saved() async {
      final medium = TomMemoryBundleMedium();
      await bundles.save(tree(), medium, now: t0);
      return medium;
    }

    Future<String> fileOf(TomMemoryBundleMedium medium, String id) async {
      final manifest =
          await medium.readString(WebworkBundleStore.manifestFileName);
      final line = manifest
          .split('\n')
          .firstWhere((l) => l.trim().startsWith('$id:'));
      return line.split(':').last.trim();
    }

    test('WONEQR34-21: a bundle with no manifest [1002]', () async {
      final medium = TomMemoryBundleMedium();
      await medium.writeString('stray.webwork.yaml', 'id: x\n');
      await expectLater(bundles.load(medium, locator: locator),
          throwsA(formatError(message: 'manifest')));
    });

    test(
        'WONEQR34-22: a section file whose id is not the one the manifest '
        'maps it to [1002]', () async {
      final medium = await saved();
      final file = await fileOf(medium, idB);
      final text = await medium.readString(file);
      await medium.writeString(file, text.replaceFirst('id: $idB', 'id: $idC'));
      await expectLater(bundles.load(medium, locator: locator),
          throwsA(formatError(sectionId: idB, message: idC)));
    });

    test('WONEQR34-23: a fragment with no type field [1002]', () async {
      final medium = await saved();
      final file = await fileOf(medium, idB);
      final text = await medium.readString(file);
      await medium.writeString(file,
          text.split('\n').where((l) => !l.startsWith('type:')).join('\n'));
      await expectLater(bundles.load(medium, locator: locator),
          throwsA(formatError(sectionId: idB, message: '"type"')));
    });

    test('WONEQR34-24: bad reference syntax inside a fragment [1002]',
        () async {
      final medium = await saved();
      final file = await fileOf(medium, idA);
      final text = await medium.readString(file);
      await medium.writeString(file, text.replaceFirst('#$idB', idB));
      await expectLater(bundles.load(medium, locator: locator),
          throwsA(formatError(sectionId: idA, message: '"#"')));
    });

    test('WONEQR34-25: a manifest that names no root [1002]', () async {
      final medium = await saved();
      final manifest =
          await medium.readString(WebworkBundleStore.manifestFileName);
      await medium.writeString(
        WebworkBundleStore.manifestFileName,
        manifest.split('\n').where((l) => !l.contains('root:')).join('\n'),
      );
      await expectLater(bundles.load(medium, locator: locator),
          throwsA(formatError(message: 'root')));
    });

    test(
        'WONEQR34-26: a KDBX container with no webwork.rootEntry, and an entry '
        'with no webwork.content [1002]', () async {
      final kdbx = WebworkKdbxStore();
      Future<KdbxFile> sealed() async => kdbx.load(
          await kdbx.saveBytes(kdbx.create(tree(), kdbxKey)), kdbxKey);

      final noRoot = await sealed();
      noRoot.body.meta.customData.remove(WebworkKdbxStore.keyRootEntry);
      expect(() => kdbx.read(noRoot, locator: locator),
          throwsA(formatError(message: 'rootEntry')));

      final noContent = await sealed();
      final entry = noContent.body.rootGroup.entries
          .firstWhere((e) => tomCanonicalFromKdbxUuid(e.uuid) == idB);
      entry.removeString(WebworkKdbxStore.keyContent);
      expect(() => kdbx.read(noContent, locator: locator),
          throwsA(formatError(sectionId: idB, message: 'webwork.content')));
    });

    test(
        'WONEQR34-27: misuse of the mutation API is an ArgumentError or a '
        'StateError, never a format exception [1002]', () {
      final doc = tree();
      const missing = '3400beef-0000-4000-8000-00000000beef';
      final argumentErrors = <String, void Function()>{
        'updateContent of an unknown id': () =>
            doc.updateContent(missing, const {}),
        'updateHeadline of an unknown id': () =>
            doc.updateHeadline(missing, 'x'),
        'insertChild into an unknown parent': () =>
            doc.insertChild(missing, 0, const WebworkRef.section(idB)),
        'setChildren of an unknown parent': () =>
            doc.setChildren(missing, const []),
        'createSection with a held id': () =>
            doc.createSection(id: idB, type: WebworkSectionType.text),
        'attachSection with a held id': () =>
            doc.attachSection(container(idB, 'x')),
        'deleteSection of the root': () => doc.deleteSection(idRoot),
        'updatePreferences of an unknown group': () =>
            doc.updatePreferences('noSuchGroup', const {}),
      };
      for (final call in argumentErrors.entries) {
        expect(call.value, throwsArgumentError, reason: call.key);
      }
      expect(doc.endGroup, throwsStateError);
      expect(doc.dirty, isFalse);
    });
  });

  // ── 6. §2.2 tree paths ──────────────────────────────────────────────────

  group('item 6 — a path is (parent, index) hops', () {
    /// Root holds A twice and B once; A and B both hold C. A is `docs`, B is
    /// `ops`, C adds `+shared`.
    WebworkDocument multiParent() => WebworkDocument.of(rootId: idRoot, sections: [
          container(idRoot, 'Root', children: [idA, idA, idB]),
          container(idA, 'A', children: [idC], categories: ['docs']),
          container(idB, 'B', children: [idC], categories: ['ops']),
          container(idC, 'C', categories: ['+shared']),
        ]);

    test(
        'WONEQR34-28: the TOC gives a section reached through two slots of one '
        'parent two entries with two paths [1002]', () {
      final toc = const WebworkTocVisitor().headlines(multiParent());
      final aEntries = [for (final e in toc) if (e.sectionId == idA) e];
      expect(aEntries, hasLength(2));
      expect(aEntries[0].path, WebworkTreePath.start(idRoot).child(idRoot, 0));
      expect(aEntries[1].path, WebworkTreePath.start(idRoot).child(idRoot, 1));
      expect(aEntries[0].path, isNot(aEntries[1].path));
    });

    test(
        'WONEQR34-29: the TOC gives a multi-parent section one entry per '
        'parent, each path through its own parent [1002]', () {
      final toc = const WebworkTocVisitor().headlines(multiParent());
      final cPaths = [for (final e in toc) if (e.sectionId == idC) e.path];
      final root = WebworkTreePath.start(idRoot);
      expect(cPaths, [
        root.child(idRoot, 0).child(idA, 0),
        root.child(idRoot, 1).child(idA, 0),
        root.child(idRoot, 2).child(idB, 0),
      ]);
      expect(cPaths.toSet(), hasLength(3));
      expect(cPaths.map((p) => p.depth).toSet(), {2});
    });

    test(
        'WONEQR34-30: categories resolve per path — differently under each '
        'parent, and through either of one parent\'s two slots [1002]', () {
      final doc = multiParent();
      const resolver = WebworkCategoryResolver();
      final root = WebworkTreePath.start(idRoot);
      Set<String> at(WebworkTreePath path) =>
          resolver.effectiveForPath(doc, path, documentDefaults: {'base'});

      expect(at(root), {'base'});
      expect(at(root.child(idRoot, 0).child(idA, 0)), {'docs', 'shared'});
      expect(at(root.child(idRoot, 1).child(idA, 0)), {'docs', 'shared'});
      expect(at(root.child(idRoot, 2).child(idB, 0)), {'ops', 'shared'});
    });

    test('WONEQR34-31: a path that does not fit the document is refused '
        '[1002]', () {
      final doc = multiParent();
      const resolver = WebworkCategoryResolver();
      final root = WebworkTreePath.start(idRoot);
      expect(() => resolver.effectiveForPath(doc, root.child(idRoot, 9)),
          throwsArgumentError);
      expect(() => resolver.effectiveForPath(doc, root.child(idB, 0)),
          throwsArgumentError,
          reason: 'the hop does not start where the path is');
      expect(
          () => resolver.effectiveForPath(
              doc, WebworkTreePath.start('34000999-0000-4000-8000-000000000999')),
          throwsArgumentError);
    });
  });
}
