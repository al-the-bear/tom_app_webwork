/// woneqr52 — D32's DOM, complete, over a **host-side** DOM.
///
/// The members §2.1–§2.3 name and the rules §2.4, §3.3 and §7.4 attach to
/// them, each asserted on the in-process DOM a host Dart caller holds. The
/// same surface inside a script run is `tom_webwork_scripts`'
/// `woneqr52_dom_completeness_script_test.dart`.
library;

import 'dart:async';

import 'package:test/test.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = '00000000-0000-4000-8000-000000005201';
const idA = '00000000-0000-4000-8000-000000005202';
const idB = '00000000-0000-4000-8000-000000005203';
const idShared = '00000000-0000-4000-8000-000000005204';
const idSheet = '00000000-0000-4000-8000-000000005205';
const idPassword = '00000000-0000-4000-8000-000000005206';
const idProse = '00000000-0000-4000-8000-000000005207';
const idMissing = '00000000-0000-4000-8000-0000000052ff';

final t0 = DateTime.utc(2026, 10, 5, 9);

/// Root (`team`) → A (`alpha`, replace) and B (`beta`, replace), both of
/// which hold the one shared section; the root also holds a sheet, a password
/// entry and some prose.
WebworkDocument fixture() => WebworkDocument.of(rootId: idRoot, sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        categories: const ['team'],
        created: t0,
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: idA)),
          WebworkChild(ref: WebworkRef(sectionId: idB)),
          WebworkChild(ref: WebworkRef(sectionId: idSheet)),
          WebworkChild(ref: WebworkRef(sectionId: idPassword)),
          WebworkChild(ref: WebworkRef(sectionId: idProse)),
        ],
      ),
      WebworkSection(
        id: idA,
        headline: 'beta-headed A',
        type: WebworkSectionType.container,
        categories: const ['alpha'],
        created: t0.add(const Duration(hours: 1)),
        children: const [WebworkChild(ref: WebworkRef(sectionId: idShared))],
      ),
      WebworkSection(
        id: idB,
        headline: 'Alpha-headed B',
        type: WebworkSectionType.container,
        categories: const ['beta'],
        created: t0.add(const Duration(hours: 2)),
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: idShared), alias: 'Shared'),
        ],
      ),
      WebworkSection(
        id: idShared,
        headline: 'Shared',
        type: WebworkSectionType.text,
        created: t0.add(const Duration(hours: 3)),
      ),
      WebworkSection(
        id: idSheet,
        headline: 'Sheet',
        type: WebworkSectionType.spreadsheet,
        created: t0.add(const Duration(hours: 4)),
      ),
      WebworkSection(
        id: idPassword,
        headline: 'Bank',
        type: WebworkSectionType.password,
        created: t0.add(const Duration(hours: 5)),
        content: {'username': 'alexis', 'password': TomProtectedValue.of('hunter2')},
      ),
      WebworkSection(
        id: idProse,
        headline: 'Prose',
        type: WebworkSectionType.text,
        created: t0.add(const Duration(hours: 6)),
      ),
    ]);

WebworkDom domOver(
  WebworkDocument document, {
  WebworkDomContext context = const WebworkDomContext(),
}) =>
    WebworkDom(document, WebworkLocalDomSink(document), context: context);

const savedResult = WebworkSaveResult(
  version: 2,
  head: 'rev-2',
  warnings: [],
  conflicts: [],
  attempts: 1,
);

/// What a document serializes to, section by section, in id order — the
/// fragments the bundle writer emits.
String serialize(WebworkDocument document) => [
      for (final id in document.sections.keys.toList()..sort())
        const WebworkSectionCodec().encode(document.sections[id]!),
    ].join('\n---\n');

void main() {
  group('WONEQR52-1 save() goes through the owner and obeys allowSave', () {
    test('WONEQR52-1a: allowed and bound, it reaches the owner\'s save with '
        'the document\'s locator', () async {
      final calls = <String>[];
      final dom = domOver(
        fixture(),
        context: WebworkDomContext(
          locator: 'notes.webwork',
          allowSave: true,
          save: (locator) async {
            calls.add(locator);
            return savedResult;
          },
        ),
      );
      final result = await dom.currentDocument.save();
      expect(calls, ['notes.webwork']);
      expect(result, same(savedResult));
    });

    test('WONEQR52-1b: refused without allowSave, refused with nothing bound, '
        'and refused by the agent proxy\'s sink', () {
      var called = false;
      Future<WebworkSaveResult?> save(String _) async {
        called = true;
        return savedResult;
      }

      final denied = domOver(fixture(),
          context: WebworkDomContext(locator: 'n.webwork', save: save));
      expect(() => denied.currentDocument.save(),
          throwsA(isA<WebworkDomException>()));
      final unbound = domOver(fixture(),
          context: const WebworkDomContext(allowSave: true));
      expect(() => unbound.currentDocument.save(),
          throwsA(isA<WebworkDomException>()));
      expect(called, isFalse);

      // The owner-side re-check: an agent's proxy refuses the save command
      // whatever reached it, so a worker that sent one gets nowhere.
      final document = fixture();
      final local = WebworkLocalDomSink(document);
      final scoped = WebworkScopedDomSink(document, local);
      expect(
        () => scoped.apply(const WebworkDomCommand(
            WebworkDomCommandKind.save, <String, Object?>{})),
        throwsA(isA<WebworkDomException>()),
      );
      expect(local.saveRequested, isFalse);
    });

    test('WONEQR52-1c: a save command is recorded by the owner\'s sink, '
        'changes nothing and is not a mutation', () {
      final document = fixture();
      final before = serialize(document);
      final sink = WebworkLocalDomSink(document, budget: 0);
      sink.apply(const WebworkDomCommand(
          WebworkDomCommandKind.save, <String, Object?>{}));
      expect(sink.saveRequested, isTrue);
      expect(sink.mutationCount, 0, reason: 'a budget of 0 still saves');
      expect(serialize(document), before);
      expect(document.dirty, isFalse);
    });
  });

  group('WONEQR52-2 a rolled-back run restores dirty and the bytes', () {
    test('WONEQR52-2a: a failed group on a clean document leaves it clean and '
        'byte-identical', () async {
      final document = fixture();
      final before = serialize(document);
      expect(document.dirty, isFalse);
      await expectLater(
        document.runGroupAsync('Run "x"', () async {
          document.updateHeadline(idProse, 'Changed');
          document.createSection(
              id: idMissing,
              type: WebworkSectionType.text,
              parentId: idRoot);
          await Future<void>.delayed(Duration.zero);
          throw StateError('the script failed');
        }),
        throwsStateError,
      );
      expect(document.dirty, isFalse);
      expect(document.unsavedSectionIds, isEmpty);
      expect(serialize(document), before);
    });

    test('WONEQR52-2b: a dirty document stays dirty, with its unsaved set as '
        'it was', () async {
      final document = fixture();
      document.updateHeadline(idShared, 'Edited before the run');
      final unsaved = document.unsavedSectionIds;
      final before = serialize(document);
      await expectLater(
        document.runGroupAsync('Run', () async {
          document.updateHeadline(idProse, 'Changed');
          throw StateError('failed');
        }),
        throwsStateError,
      );
      expect(document.dirty, isTrue);
      expect(document.unsavedSectionIds, unsaved);
      expect(serialize(document), before);
    });

    test('WONEQR52-2c: a write made by someone else meanwhile keeps the '
        'document dirty — counted, not assumed', () async {
      final document = fixture();
      final gate = Completer<void>();
      final run = document.runGroupAsync('Run', () async {
        document.updateHeadline(idProse, 'Changed');
        await gate.future;
        throw StateError('failed');
      });
      // Outside the run's zone: another actor's edit.
      document.updateHeadline(idShared, 'Somebody else');
      gate.complete();
      await expectLater(run, throwsStateError);
      expect(document.sections[idProse]!.headline, 'Prose');
      expect(document.dirty, isTrue);
      expect(document.unsavedSectionIds, contains(idShared));
    });
  });

  group('WONEQR52-3 a password body is withheld on every DOM', () {
    test('WONEQR52-3a: content and rawSection withhold it on an unscoped DOM '
        'of a loaded document; the view names fields, never values', () {
      final document = fixture();
      final handle = domOver(document).currentDocument.require(idPassword);
      expect(handle.content, isEmpty);
      expect(handle.rawSection.content, isEmpty);
      expect(handle.rawSection.document, isNull,
          reason: 'an unowned copy, not the model section');
      expect(handle.headline, 'Bank');
      final view = handle.view as WebworkPasswordContentView;
      expect(view.plainText, 'Bank', reason: 'D32 §2.4: the Title only');
      expect(view.title, 'Bank');
      expect(view.fieldNames, {'username', 'password'});
      // The model is untouched: the withholding is the surface's.
      expect(document.sections[idPassword]!.content['password'],
          TomProtectedValue.of('hunter2'));
    });

    test('WONEQR52-3b: through every route an unscoped DOM offers — the list, '
        'a child slot, find — and absent from the scoped one', () {
      final document = fixture();
      final dom = domOver(document);
      final viaList = dom.currentDocument.sections
          .singleWhere((s) => s.id == idPassword);
      final viaSlot = dom.currentDocument.root.children[3].target!;
      final viaFind = dom.currentDocument
          .find({'type': 'password'}).single;
      for (final handle in [viaList, viaSlot, viaFind]) {
        expect(handle.content, isEmpty);
        expect(handle.rawSection.content, isEmpty);
      }
      final scoped = WebworkScopedDom(document, WebworkLocalDomSink(document));
      expect(scoped.currentDocument.section(idPassword), isNull);
      expect(scoped.currentDocument.root.children[3].isOpaque, isTrue);
    });
  });

  group('WONEQR52-4 a handle to a deleted section throws on read and write',
      () {
    test('WONEQR52-4a: every accessor is a StateError once the section is '
        'gone, and an undo makes the handle good again', () async {
      final document = fixture();
      final undo = WebworkUndoStack(document);
      final dom = domOver(document);
      final prose = dom.currentDocument.require(idProse);
      final slot = dom.currentDocument.root.children[4];
      dom.currentDocument.deleteSection(idProse);
      expect(document.sections[idProse], isNull);

      final reads = <String, Object? Function()>{
        'headline': () => prose.headline,
        'type': () => prose.type,
        'categories': () => prose.categories,
        'content': () => prose.content,
        'rawSection': () => prose.rawSection,
        'view': () => prose.view,
        'created': () => prose.created,
        'modified': () => prose.modified,
        'template': () => prose.template,
        'children': () => prose.children.length,
        'effectiveCategories': () => prose.effectiveCategories,
        'parent': () => prose.parent,
      };
      for (final read in reads.entries) {
        expect(read.value, throwsStateError, reason: read.key);
      }
      expect(() => prose.headline = 'x', throwsStateError);
      expect(() => prose.setContent(const {}), throwsStateError);
      expect(() => prose.setCategories(const ['x']), throwsStateError);
      expect(() => prose.delete(), throwsStateError);
      expect(() => slot.ref, throwsStateError,
          reason: 'the slot it was reached through is gone too');

      await undo.undo();
      expect(prose.headline, 'Prose');
    });
  });

  group('WONEQR52-5 the §2.1–§2.3 members', () {
    test('WONEQR52-5a: WebworkDom — documents, currentDocument, '
        'document(locator), parseRef', () {
      final document = fixture();
      final other = fixture();
      final loaded = fixture();
      final dom = domOver(
        document,
        context: WebworkDomContext(
          locator: 'notes.webwork',
          openDocuments: const ['notes.webwork', 'other.webwork', 'far.webwork'],
          documentAt: (l) => l == 'other.webwork' ? other : null,
          open: (l) => l == 'cached.webwork' ? loaded : null,
        ),
      );
      expect(dom.documents, ['notes.webwork', 'other.webwork', 'far.webwork']);
      expect(dom.document('notes.webwork'), same(dom.currentDocument));
      final reached = dom.document('other.webwork')!;
      expect(reached.locator, 'other.webwork');
      reached.require(idProse).headline = 'Written in the other one';
      expect(other.sections[idProse]!.headline, 'Written in the other one');
      expect(document.sections[idProse]!.headline, 'Prose');
      // Listed as open, lent no route: refused, never null.
      expect(() => dom.document('far.webwork'),
          throwsA(isA<WebworkDomException>()));
      // Not open: null, unless asked to open — then through the opener.
      expect(dom.document('cached.webwork'), isNull);
      expect(dom.document('cached.webwork', openIfNeeded: true)!.locator,
          'cached.webwork');
      expect(dom.document('nowhere.webwork', openIfNeeded: true), isNull);

      final ref = dom.parseRef('../guide.webwork#${idA.toUpperCase()}');
      expect(ref.documentLocator, '../guide.webwork');
      expect(ref.sectionId, idA, reason: 'the one parser canonicalizes');
      expect(() => dom.parseRef('no-fragment'), throwsFormatException);
    });

    test('WONEQR52-5b: openIfNeeded with no opener bound is refused', () {
      final dom = domOver(fixture(),
          context: const WebworkDomContext(locator: 'n.webwork'));
      expect(dom.documents, ['n.webwork']);
      expect(dom.document('x.webwork'), isNull);
      expect(() => dom.document('x.webwork', openIfNeeded: true),
          throwsA(isA<WebworkDomException>()));
    });

    test('WONEQR52-5c: DocumentHandle — locator, version, metadata, '
        'deleteSection', () {
      final document = fixture()..version = 7;
      final handle = domOver(document,
              context: const WebworkDomContext(locator: 'a/notes.webwork.kdbx'))
          .currentDocument;
      expect(handle.locator, 'a/notes.webwork.kdbx');
      expect(handle.version, 7);
      var metadata = handle.metadata;
      expect(metadata.formatVersion, WebworkDocument.currentFormatVersion);
      expect(metadata.rootId, idRoot);
      expect(metadata.containerForm, WebworkDocumentFormat.kdbx);
      expect(metadata.dirty, isFalse);
      expect(metadata.lifecycleState, 'open·clean');

      handle.deleteSection(idProse);
      expect(document.sections[idProse], isNull);
      expect(document.sections[idRoot]!.children, hasLength(4));
      metadata = handle.metadata;
      expect(metadata.dirty, isTrue);
      expect(metadata.lifecycleState, 'open·dirty');
      expect(domOver(document).currentDocument.metadata.containerForm, isNull,
          reason: 'no locator, no container form');
    });

    test('WONEQR52-5d: SectionHandle — path, parent and effectiveCategories '
        'belong to the handle, not the section', () {
      final document = fixture();
      final root = domOver(document).currentDocument.root;
      final viaA = root.children[0].target!.children[0].target!;
      final viaB = root.children[1].target!.children[0].target!;
      expect(viaA.id, idShared);
      expect(viaB.id, idShared);

      expect(viaA.path,
          WebworkTreePath.start(idRoot).child(idRoot, 0).child(idA, 0));
      expect(viaB.path,
          WebworkTreePath.start(idRoot).child(idRoot, 1).child(idB, 0));
      expect(viaA.effectiveCategories, {'alpha'});
      expect(viaB.effectiveCategories, {'beta'});
      expect(viaA.parent!.id, idA);
      expect(viaB.parent!.id, idB);
      expect(viaB.parent!.parent!.id, idRoot);
      expect(root.parent, isNull);
      expect(root.path, WebworkTreePath.start(idRoot));
      expect(root.effectiveCategories, {'team'});

      // section(uuid) answers on the primary path: the first reached.
      final primary = domOver(document).currentDocument.section(idShared)!;
      expect(primary.path, viaA.path);
      expect(primary.parent!.id, idA);
    });

    test('WONEQR52-5e: contentAs<T>() is the view as T, or an ArgumentError',
        () {
      final handle = domOver(fixture()).currentDocument.require(idSheet);
      expect(handle.contentAs<WebworkSheetContentView>(),
          isA<WebworkSheetContentView>());
      expect(handle.contentAs<WebworkContentView>(),
          isA<WebworkSheetContentView>());
      expect(() => handle.contentAs<WebworkTextContentView>(),
          throwsArgumentError);
    });
  });

  group('WONEQR52-6 find(match, {sort}) in D8 §5.3 order', () {
    List<String> ids(List<WebworkSectionHandle> hits) =>
        [for (final h in hits) h.id];

    test('WONEQR52-6a: no sort is source order — tree order', () {
      final hits = domOver(fixture()).currentDocument.find({});
      expect(ids(hits),
          [idRoot, idA, idShared, idB, idSheet, idPassword, idProse]);
    });

    test('WONEQR52-6b: headline is case-insensitive ascending; created and '
        'modified newest first', () {
      final document = domOver(fixture()).currentDocument;
      expect(ids(document.find({'type': 'container'}, sort: ['headline'])),
          [idB, idA, idRoot]);
      expect(ids(document.find({'type': 'text'}, sort: ['created'])),
          [idProse, idShared]);
    });

    test('WONEQR52-6c: an item facet is unset on a section, so the order '
        'falls to the next key and then to the UUID', () {
      final document = domOver(fixture()).currentDocument;
      expect(ids(document.find({'type': 'container'}, sort: ['due'])),
          [idRoot, idA, idB]);
      expect(
          ids(document
              .find({'type': 'container'}, sort: ['priority', 'created'])),
          [idB, idA, idRoot]);
    });

    test('WONEQR52-6d: ties break by UUID ascending, and an unknown key is '
        'refused', () {
      final document = fixture();
      // Same headline and same creation time on three sections.
      for (final id in [idProse, idShared, idSheet]) {
        document.updateHeadline(id, 'Same');
      }
      final handle = domOver(document).currentDocument;
      expect(ids(handle.find({}, sort: ['headline'])), [
        idB, // alpha-headed b
        idPassword, // bank
        idA, // beta-headed a
        idRoot, // root
        idShared, idSheet, idProse, // same, by UUID
      ]);
      expect(() => handle.find({}, sort: ['size']), throwsFormatException);
    });
  });

  group('WONEQR52-8 the closed block set and category names', () {
    test('WONEQR52-8a: insertBlock refuses a type outside D6 §2.2, and a '
        'reserved one', () {
      final document = fixture();
      final prose = domOver(document)
          .currentDocument
          .require(idProse)
          .contentAs<WebworkTextContentView>();
      expect(() => prose.insertBlock(0, 'video'),
          throwsA(isA<WebworkDomException>()));
      expect(() => prose.insertBlock(0, 'webwork_image'),
          throwsA(isA<WebworkDomException>()));
      expect(() => prose.insertBlock(0, 'web_embed'),
          throwsA(isA<WebworkDomException>()));
      expect(document.sections[idProse]!.content, isEmpty);
      prose.insertBlock(0, 'heading', attributes: {'level': 2}, text: 'Hi');
      expect(prose.blocks.single.type, 'heading');
    });

    test('WONEQR52-8b: setCategories refuses a name D2 §3.2 forbids, and '
        'stores a valid list verbatim', () {
      final document = fixture();
      final handle = domOver(document).currentDocument.require(idProse);
      for (final bad in [
        [''],
        ['a,b'],
        ['a;b'],
        [' padded'],
        ['+-double'],
        ['+'],
      ]) {
        expect(() => handle.setCategories(bad),
            throwsA(isA<WebworkDomException>()),
            reason: '$bad');
      }
      expect(() => domOver(document).currentDocument.createSection(
              id: idMissing,
              type: WebworkSectionType.text,
              categories: const ['bad,name']),
          throwsA(isA<WebworkDomException>()));
      expect(document.sections[idMissing], isNull);
      handle.setCategories(const ['+urgent', '-team', 'plain']);
      expect(document.sections[idProse]!.categories,
          ['+urgent', '-team', 'plain']);
    });
  });

  group('WONEQR52-9 child slots: embedded, alias, broken', () {
    test('WONEQR52-9a: a slot reports its own embedded flag and alias', () {
      final document = fixture();
      final root = domOver(document).currentDocument.root;
      root.children.insert(idShared, embedded: true, alias: 'Inline');
      final slot = root.children[5];
      expect(slot.embedded, isTrue);
      expect(slot.alias, 'Inline');
      expect(slot.target!.id, idShared);
      final plain = root.children[0];
      expect(plain.embedded, isFalse);
      expect(plain.alias, isNull);
      final aliased = root.children[1].target!.children[0];
      expect(aliased.alias, 'Shared');
    });

    test('WONEQR52-9b: a broken reference keeps its ref and has a null '
        'target — never dropped, never repaired', () {
      final document = WebworkDocument.of(rootId: idRoot, sections: [
        WebworkSection(
          id: idRoot,
          headline: 'Root',
          type: WebworkSectionType.container,
          children: const [
            WebworkChild(ref: WebworkRef(sectionId: idMissing)),
            WebworkChild(
                ref: WebworkRef(
                    documentLocator: 'other.webwork', sectionId: idA)),
          ],
        ),
      ]);
      final children = domOver(document).currentDocument.root.children;
      expect(children.length, 2);
      expect(children[0].target, isNull);
      expect(children[0].ref, const WebworkRef(sectionId: idMissing));
      expect(children[1].target, isNull);
      expect(children[1].ref.documentLocator, 'other.webwork');
      expect(document.sections[idRoot]!.children, hasLength(2));
    });
  });
}
