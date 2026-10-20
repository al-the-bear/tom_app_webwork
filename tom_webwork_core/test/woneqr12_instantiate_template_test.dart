/// woneqr12 — D27 §3's `instantiateTemplate`, the twelfth D2 §2.3 operation.
///
/// A template is stamped into a deep copy under fresh UUIDs. The tests hold the
/// §3.3 remap rule in every place a section can hold a reference (child slots,
/// embed blocks, sheet section cells, the sheet a formula names, script
/// markers), the boundaries that are copied verbatim, one undo entry, the D2
/// §8.2 events, the password exclusion, and the D32 DOM route a script takes.
library;

import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idHome = 'b0000000-0000-4000-8000-000000000001';
const idTemplate = 'b0000000-0000-4000-8000-000000000002';
const idNotes = 'b0000000-0000-4000-8000-000000000003';
const idSheet = 'b0000000-0000-4000-8000-000000000004';
const idScript = 'b0000000-0000-4000-8000-000000000005';
const idShared = 'b0000000-0000-4000-8000-000000000006';
const idLogin = 'b0000000-0000-4000-8000-000000000007';
const idMissing = 'b0000000-0000-4000-8000-0000000000ff';
const idTarget = 'b0000000-0000-4000-8000-000000000008';
final t0 = DateTime.utc(2026, 10, 1, 9);
final t1 = DateTime.utc(2026, 10, 1, 10);

/// `Meeting` template: notes (embedding the sheet, and a section *outside* the
/// subtree), a sheet (a section cell on the notes, a formula on its own sheet),
/// a script (embedding the notes), plus three boundary slots — a
/// cross-document section, a broken reference and a password section. A child
/// slot is what makes a section part of the subtree (§3.1), so the outside
/// section is reached only from a body.
WebworkDocument fixture() {
  final doc = WebworkDocument(rootId: idHome);
  void add(
    String id,
    WebworkSectionType type,
    String headline, {
    Map<String, Object?>? content,
    List<WebworkChild> children = const [],
    bool template = false,
  }) => doc.attachSection(
    WebworkSection(
      id: id,
      headline: headline,
      type: type,
      created: t0,
      content: content,
      children: children,
      template: template,
    ),
  );
  WebworkChild slot(String id, {bool embedded = false, String? alias}) =>
      WebworkChild(
        ref: WebworkRef.section(id),
        embedded: embedded,
        alias: alias,
      );

  add(
    idHome,
    WebworkSectionType.container,
    'Home',
    children: [slot(idTemplate), slot(idShared), slot(idTarget)],
  );
  add(
    idTemplate,
    WebworkSectionType.container,
    'Meeting',
    template: true,
    children: [
      slot(idNotes, alias: 'notes'),
      slot(idSheet, embedded: true),
      slot(idScript),
      WebworkChild(
        ref: WebworkRef(documentLocator: '../lib.webwork', sectionId: idShared),
      ),
      slot(idMissing),
      slot(idLogin),
    ],
  );
  add(
    idNotes,
    WebworkSectionType.text,
    'Notes',
    content: {
      'format': webworkDocFormat,
      'blocks': [
        {
          'type': webworkEmbedBlockType,
          'data': {webworkEmbedRefKey: '#$idSheet'},
        },
        {
          'type': webworkEmbedBlockType,
          'data': {webworkEmbedRefKey: '#$idShared'},
        },
      ],
    },
  );
  add(
    idSheet,
    WebworkSectionType.spreadsheet,
    'Budget',
    content: {
      'cells': {
        'A1': {r'$ref': '#$idNotes'},
        'B1': {'formula': "='#$idSheet'!C1+1"},
        'C1': {'value': 2},
      },
    },
  );
  add(
    idScript,
    WebworkSectionType.script,
    'Tally',
    content: {
      'language': 'dart',
      'source': 'void main() {\n  // webwork:embed #$idNotes\n}',
    },
  );
  add(
    idShared,
    WebworkSectionType.text,
    'Shared',
    content: {'format': webworkDocFormat, 'blocks': []},
  );
  add(
    idLogin,
    WebworkSectionType.password,
    'Login',
    content: {'username': 'u', 'password': TomProtectedValue.of('p')},
  );
  add(idTarget, WebworkSectionType.container, 'Meetings');
  doc.markClean();
  return doc;
}

String Function() minter() {
  var n = 0;
  return () => 'c0000000-0000-4000-8000-${(++n).toString().padLeft(12, '0')}';
}

String stamp(
  WebworkDocument doc, {
  String Function()? newId,
  bool clear = true,
}) => webworkInstantiateTemplate(
  document: doc,
  templateId: idTemplate,
  parentId: idTarget,
  newId: newId ?? minter(),
  clearTemplateFlag: clear,
  now: t1,
);

void main() {
  const codec = WebworkSectionCodec();

  group('the copy', () {
    test('WONEQR12-1: the subtree is copied under fresh UUIDs; boundaries and '
        'the password section are not copied, and the template is unchanged '
        '[1001]', () {
      final doc = fixture();
      final before = {
        for (final s in doc.sections.values) s.id: codec.encode(s),
      };
      final rootId = stamp(doc);

      final copies = doc.sections.keys
          .where((id) => !before.containsKey(id))
          .toSet();
      expect(copies, hasLength(4), reason: 'template, notes, sheet, script');
      expect(copies, contains(rootId));
      // Every section but the target parent, which gains the new slot, is
      // only read — the template above all (§3.4).
      for (final id in before.keys.where((id) => id != idTarget)) {
        expect(codec.encode(doc.sections[id]!), before[id], reason: id);
      }
      final root = doc.sections[rootId]!;
      expect(root.headline, 'Meeting');
      expect(root.created, t1);
      expect(root.modified, t1);
      expect(
        copies.map((id) => doc.sections[id]!.type).toSet(),
        isNot(contains(WebworkSectionType.password)),
      );
      expect(
        doc.sections[idTarget]!.children.last.ref,
        WebworkRef.section(rootId),
      );
    });

    test('WONEQR12-2: a reference is remapped iff it is internal and its '
        'target was copied — in slots, embed blocks, section cells, formulas '
        'and script markers (§3.3) [1001]', () {
      final doc = fixture();
      final rootId = stamp(doc);
      final root = doc.sections[rootId]!;
      final [notes, sheet, script, external, broken, login] = root.children;

      String copied(WebworkChild child) {
        expect(child.ref.isInternal, isTrue);
        expect(child.ref.sectionId, isNot(anyOf(idNotes, idSheet, idScript)));
        return child.ref.sectionId;
      }

      final notesId = copied(notes);
      final sheetId = copied(sheet);
      final scriptId = copied(script);
      expect(notes.alias, 'notes', reason: 'alias preserved');
      expect(sheet.embedded, isTrue, reason: 'embedded preserved');
      expect(external.ref.documentLocator, '../lib.webwork');
      expect(broken.ref, WebworkRef.section(idMissing), reason: 'a value');
      expect(login.ref, WebworkRef.section(idLogin), reason: 'never copied');

      expect(
        webworkBodyRefs(doc.sections[notesId]!),
        [WebworkRef.section(sheetId), WebworkRef.section(idShared)],
        reason: 'the embed of a section outside the subtree is verbatim',
      );
      final cells = doc.sections[sheetId]!.content['cells'] as Map;
      expect((cells['A1'] as Map)[r'$ref'], '#$notesId');
      expect((cells['B1'] as Map)['formula'], contains(sheetId));
      expect((cells['B1'] as Map)['formula'], isNot(contains(idSheet)));
      expect(webworkBodyRefs(doc.sections[scriptId]!), [
        WebworkRef.section(notesId),
      ]);
    });

    test('WONEQR12-3: the instance root is no longer a template unless asked; '
        'two stamps share no id with each other [1001]', () {
      final doc = fixture();
      final first = stamp(doc);
      // A second minter of its own, so the two stamps cannot share an id by
      // construction of the generator. (It used to number by the section
      // count, which is the same for every id one stamp mints — the copies
      // overwrote each other until attachSection began refusing a held id.)
      var n = 0;
      final second = stamp(
        doc,
        newId: () =>
            'd0000000-0000-4000-8000-${(++n).toString().padLeft(12, '0')}',
      );
      expect(doc.sections[first]!.template, isFalse);
      expect(first, isNot(second));
      final kept = stamp(fixture(), clear: false);
      expect(kept, isNotEmpty);
      final doc2 = fixture();
      expect(doc2.sections[stamp(doc2, clear: false)]!.template, isTrue);
    });
  });

  group('one operation', () {
    test('WONEQR12-4: one undo entry removes every copy and the slot; redo '
        'brings them back [1001]', () async {
      final doc = fixture();
      final stack = WebworkUndoStack(doc);
      final count = doc.sections.length;
      final rootId = stamp(doc);
      expect(doc.sections.length, count + 4);

      await stack.undo();
      expect(doc.sections.length, count);
      expect(doc.sections[idTarget]!.children, isEmpty);
      expect(stack.canUndo, isFalse, reason: 'it was one entry');

      await stack.redo();
      expect(doc.sections, contains(rootId));
      expect(
        doc.sections[idTarget]!.children.single.ref,
        WebworkRef.section(rootId),
      );
    });

    test('WONEQR12-5: it emits the ordinary D2 §8.2 events — added per copy, '
        'childrenChanged on the parent [1001]', () async {
      final doc = fixture();
      final events = <WebworkChangeEvent>[];
      final sub = doc.changes.listen(events.add);
      stamp(doc);
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(
        events.where((e) => e.kind == WebworkChangeKind.added),
        hasLength(4),
      );
      expect(
        events.where(
          (e) =>
              e.kind == WebworkChangeKind.childrenChanged &&
              e.sectionId == idTarget,
        ),
        hasLength(1),
      );
    });

    test('WONEQR12-6: a password template, a missing template and a missing '
        'parent are refused before anything is written [1001]', () {
      final doc = fixture();
      final count = doc.sections.length;
      for (final (template, parent) in [
        (idLogin, idTarget),
        (idMissing, idTarget),
        (idTemplate, idMissing),
      ]) {
        expect(
          () => webworkInstantiateTemplate(
            document: doc,
            templateId: template,
            parentId: parent,
            newId: minter(),
          ),
          throwsA(isA<WebworkTemplateRefused>()),
        );
      }
      expect(doc.sections.length, count);
      expect(doc.dirty, isFalse);
    });
  });

  group('across documents and from a script', () {
    test('WONEQR12-7: a template from another open document names that '
        'document for what it leaves behind, and brings its images [1001]', () {
      final library = fixture();
      final png = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3]);
      final asset = library.assets.ingest(
        png,
        mime: 'image/png',
        ceiling: const TomObjectCeiling(configured: 1000),
      );
      restate(library, idNotes, {
        'format': webworkDocFormat,
        'blocks': [
          {
            'type': webworkEmbedBlockType,
            'data': {webworkEmbedRefKey: '#$idShared'},
          },
          {
            'type': WebworkBlockType.image.wire,
            'data': {'asset': asset.id, 'kind': 'bitmap'},
          },
        ],
      });
      final host = WebworkDocument(rootId: idTarget)
        ..attachSection(
          WebworkSection(
            id: idTarget,
            headline: 'Meetings',
            type: WebworkSectionType.container,
            created: t0,
          ),
        );

      expect(
        () => webworkInstantiateTemplate(
          document: host,
          templateId: idTemplate,
          parentId: idTarget,
          newId: minter(),
          source: library,
        ),
        throwsArgumentError,
        reason: 'the source has to be named',
      );

      final rootId = webworkInstantiateTemplate(
        document: host,
        templateId: idTemplate,
        parentId: idTarget,
        newId: minter(),
        source: library,
        resolver: WebworkOpenDocuments({
          '/w/host.webwork': host,
          '/w/library.webwork': library,
        }),
      );
      final notesCopy = host.sections[rootId]!.children.first.ref.sectionId;
      expect(
        webworkBodyRefs(host.sections[notesCopy]!),
        contains(
          const WebworkRef(
            documentLocator: 'library.webwork',
            sectionId: idShared,
          ),
        ),
      );
      expect(host.assets.assets, contains(asset.id));
    });

    test('WONEQR12-8: a script stamps through the DOM, and the ids it read '
        'back are the ids the owner got [1001]', () {
      final doc = fixture();
      final dom = WebworkDom(doc, WebworkLocalDomSink(doc));
      final root = dom.currentDocument.instantiateTemplate(
        idTemplate,
        parentId: idTarget,
      );
      expect(doc.sections, contains(root.id));
      expect(
        doc.sections[idTarget]!.children.last.ref,
        WebworkRef.section(root.id),
      );
    });

    test('WONEQR12-9: an agent cannot stamp a subtree that reaches a section '
        'hidden from it (D35 §4) [1001]', () {
      final doc = fixture();
      final dom = WebworkScopedDom(doc, WebworkLocalDomSink(doc));
      expect(
        () => dom.currentDocument.instantiateTemplate(idTemplate, parentId: idTarget),
        throwsA(isA<WebworkDomException>()),
      );
    });
  });
}

/// Rewrites a section's content as an author would.
void restate(WebworkDocument doc, String id, Map<String, Object?> content) =>
    doc.updateContent(id, content, label: 'Edit');
