/// woneqr33 — the D1 format residuals the wave-1 conformance ledger (F1) left
/// open.
///
/// - §2.1 / §5.3: `root` must be a section of the document — a load and a save
///   refuse one that is not, in both serializations.
/// - §2.3: section UUIDs are normalized to lower case on load, so case is never
///   an identity difference.
/// - §3.4 / S1: the common fields come from one declared order table; the
///   manifest `sections:` map is sorted; a writer refuses a fragment that does
///   not survive the round trip; rule-4 quoting, line endings and the absent
///   `---`; and a fixed-text harness that a literal canonical document carrying
///   every reserved field decodes and re-encodes to the same bytes in a bundle
///   and in a KDBX entry.
/// - §4.1: the last-`#` split and its two rejections.
/// - §6.6: the asset entry's UUID is the reserved one.
/// - §6.2 / §7.6: a password section's notes live in the entry's `Notes`.
/// - §9.2: directory ↔ ZIP is a byte-for-byte repackaging.
/// - §10: an older major is migrated on load, and the first save snapshots
///   every part it rewrites.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';

import 'support/section_fixtures.dart';

const idA = '33000000-0000-4000-8000-00000000000a';
const idB = '33000000-0000-4000-8000-00000000000b';
const idC = '33000000-0000-4000-8000-00000000000c';
const idPw = '33000000-0000-4000-8000-0000000000dd';
const locator = 'mem:/woneqr33/doc.webwork';
final t0 = DateTime.utc(2026, 10, 2, 9);

Credentials get key => Credentials(ProtectedValue.fromString('woneqr33-key'));

WebworkSection textSection(String id, {String headline = 'Intro'}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      created: t0,
      modified: t0,
      content: {'format': 'webwork', 'blocks': []},
    );

WebworkDocument twoSectionDoc({String rootId = idA}) =>
    WebworkDocument(rootId: rootId)
      ..attachSection(WebworkSection(
        id: idA,
        headline: 'Root',
        type: WebworkSectionType.container,
        created: t0,
        modified: t0,
        children: [WebworkChild(ref: WebworkRef(sectionId: idB))],
      ))
      ..attachSection(textSection(idB))
      ..markClean();

/// A KDBX container holding [doc], saved and reopened.
Future<KdbxFile> sealed(WebworkKdbxStore store, WebworkDocument doc) async =>
    store.load(await store.saveBytes(store.create(doc, key)), key);

Matcher formatError(Pattern message, {String? location, String? sectionId}) =>
    isA<WebworkFormatException>()
        .having((e) => e.message, 'message', contains(message))
        .having((e) => e.location, 'location', location)
        .having((e) => e.sectionId, 'sectionId', sectionId);

// ── The fixed-text harness fixture (§3.4 / S1) ──────────────────────────────
//
// Written in canonical form by hand. Carries all five reserved later fields:
// `presentation`, `template`, a children-entry `alias`, a `dataset` body, and
// a kanban column with `match: {tag: …}` — and field 11, `source` (arc S18,
// woneqr56), so every §3.1 field is in one fixture.

const fixtureDataset = '''
id: 33000000-0000-4000-8000-00000000000a
type: dataset
headline: Reading list
categories:
  - "+books"
created: "2026-10-02T09:00:00.000Z"
modified: "2026-10-02T10:30:00.000Z"
content:
  schema:
    - name: title
      type: text
    - name: done
      type: checkbox
  records:
    - id: r1
      title: Dune
      done: false
  views:
    - id: v1
      renderer: table
children:
  - \$ref: "#33000000-0000-4000-8000-00000000000b"
    embedded: true
    alias: The board
  - \$ref: "../other.webwork#33000000-0000-4000-8000-0000000000ff"
presentation:
  slide: true
  layout: bullets
  background: "#202020"
  notes: Speak slowly.
  deck: true
  aspect: "16:9"
  filter: slides
template: true
source: "mail:acct/INBOX/42#2"
''';

const fixtureKanban = '''
id: 33000000-0000-4000-8000-00000000000b
type: kanban
headline: Board
created: "2026-10-02T09:00:00.000Z"
modified: "2026-10-02T09:00:00.000Z"
content:
  sort: priority
  columns:
    - name: Reading
      match:
        tag: books
        type: todo
      sort: due
    - name: Waiting
      manual: true
      order:
        - "#33000000-0000-4000-8000-00000000000c"
''';

const fixtureFileA = 'reading-list--33000000.webwork.yaml';
const fixtureFileB = 'board--33000000.webwork.yaml';

const fixtureManifest = '''
webwork:
  formatVersion: "1.0"
  version: 3
  root: 33000000-0000-4000-8000-00000000000a
  sections:
    33000000-0000-4000-8000-00000000000a: $fixtureFileA
    33000000-0000-4000-8000-00000000000b: $fixtureFileB
''';

TomMemoryBundleMedium fixtureBundle() => TomMemoryBundleMedium.fromText({
      WebworkBundleStore.manifestFileName: fixtureManifest,
      fixtureFileA: fixtureDataset,
      fixtureFileB: fixtureKanban,
    });

/// A test-registered migration from major 0: renames a text body's legacy
/// `paragraphs` key to `blocks`.
class _RenameParagraphs extends WebworkFormatMigration {
  const _RenameParagraphs();

  @override
  int get fromMajor => 0;

  @override
  Map<String, Object?> migrateSection(Map<String, Object?> fragment) {
    final content = fragment['content'];
    if (content is! Map || !content.containsKey('paragraphs')) return fragment;
    return {
      ...fragment,
      'content': {
        for (final e in content.entries)
          (e.key == 'paragraphs' ? 'blocks' : e.key as String): e.value,
      },
    };
  }
}

const migrations = WebworkFormatMigrations([_RenameParagraphs()]);

void main() {
  const bundles = WebworkBundleStore();

  group('woneqr33 root ∈ sections (§2.1, §5.3)', () {
    test('WONEQR33-1: a bundle whose manifest root is not a section is refused '
        'on load, naming the container [1002]', () async {
      final medium = TomMemoryBundleMedium();
      await bundles.save(twoSectionDoc(), medium, now: t0);
      final manifest =
          await medium.readString(WebworkBundleStore.manifestFileName);
      await medium.writeString(
        WebworkBundleStore.manifestFileName,
        manifest.replaceFirst('root: $idA', 'root: $idC'),
      );
      await expectLater(
        bundles.load(medium, locator: locator),
        throwsA(formatError(idC, location: locator)),
      );
    });

    test('WONEQR33-2: a bundle save of a document whose root is not a section '
        'is refused before anything is written [1002]', () async {
      final medium = TomMemoryBundleMedium();
      await expectLater(
        bundles.save(twoSectionDoc(rootId: idC), medium,
            now: t0, locator: locator),
        throwsA(formatError(idC, location: locator)),
      );
      expect(medium.files, isEmpty);
    });

    test('WONEQR33-3: a KDBX container whose rootEntry is not a section entry '
        'is refused on read, naming the container [1002]', () async {
      final store = WebworkKdbxStore();
      final file = await sealed(store, twoSectionDoc());
      file.body.meta.customData[WebworkKdbxStore.keyRootEntry] = idC;
      expect(
        () => store.read(file, locator: locator),
        throwsA(formatError(idC, location: locator)),
      );
    });

    test('WONEQR33-4: a KDBX write of a document whose root is not a section '
        'is refused and leaves the file untouched [1002]', () async {
      final store = WebworkKdbxStore();
      final file = await sealed(store, twoSectionDoc());
      final before = file.body.meta.customData[WebworkKdbxStore.keyVersion];
      expect(
        () => store.writeInto(twoSectionDoc(rootId: idC), file,
            locator: locator),
        throwsA(formatError(idC, location: locator)),
      );
      expect(file.body.meta.customData[WebworkKdbxStore.keyVersion], before);
      expect(file.body.meta.customData[WebworkKdbxStore.keyRootEntry], idA);
    });
  });

  group('woneqr33 UUID case (§2.3)', () {
    test('WONEQR33-5: a bundle with upper-case manifest keys, root, fragment id '
        'and \$ref loads with every id in canonical lower case [1002]',
        () async {
      final medium = TomMemoryBundleMedium();
      await bundles.save(twoSectionDoc(), medium, now: t0);
      final upper = TomMemoryBundleMedium();
      for (final path in await medium.listFiles()) {
        upper.files[path] = Uint8List.fromList(utf8.encode(
            (await medium.readString(path))
                .replaceAll(idA, idA.toUpperCase())
                .replaceAll(idB, idB.toUpperCase())));
      }
      // The fragment's own id stays mixed: it must still match its key.
      final fileB = webworkSectionFileName(idB, 'Intro');
      upper.files[fileB] = Uint8List.fromList(utf8.encode(
          (await upper.readString(fileB))
              .replaceFirst('id: ${idB.toUpperCase()}', 'id: 33000000-0000-4000-8000-00000000000B')));

      final doc = await bundles.load(upper, locator: locator);
      expect(doc.rootId, idA);
      expect(doc.sections.keys, unorderedEquals([idA, idB]));
      expect(doc.sections[idB]!.id, idB);
      expect(doc.sections[idA]!.children.single.ref.sectionId, idB);
    });

    test('WONEQR33-6: a KDBX fragment whose id is upper case matches its entry '
        'UUID, and an upper-case rootEntry resolves [1002]', () async {
      final store = WebworkKdbxStore();
      final file = await sealed(store, twoSectionDoc());
      for (final entry in file.body.rootGroup.entries) {
        final content = entry.getString(WebworkKdbxStore.keyContent)?.getText();
        if (content == null) continue;
        entry.setString(
          WebworkKdbxStore.keyContent,
          PlainValue(content
              .replaceAll(idA, idA.toUpperCase())
              .replaceAll(idB, idB.toUpperCase())),
        );
      }
      file.body.meta.customData[WebworkKdbxStore.keyRootEntry] =
          idA.toUpperCase();

      final doc = store.read(file, locator: locator);
      expect(doc.rootId, idA);
      expect(doc.sections.keys, unorderedEquals([idA, idB]));
      expect(doc.sections[idA]!.children.single.ref.sectionId, idB);
    });

    test('WONEQR33-7: only a UUID-shaped id is lower-cased [1002]', () {
      expect(webworkCanonicalSectionId(idA.toUpperCase()), idA);
      expect(webworkCanonicalSectionId('Root'), 'Root');
      expect(WebworkRef.parse('../x.webwork#${idB.toUpperCase()}').sectionId,
          idB);
    });
  });

  group('woneqr33 canonical fragment (§3.4, S1)', () {
    test('WONEQR33-8: the common fields come from one declared table, in the '
        '§3.1 order [1002]', () {
      expect(WebworkSectionCodec.fieldOrder, [
        'id',
        'type',
        'headline',
        'categories',
        'created',
        'modified',
        'content',
        'children',
        'presentation',
        'template',
        'source',
      ]);
      expect(WebworkSectionCodec.childFieldOrder, [r'$ref', 'embedded', 'alias']);

      final section = const WebworkSectionCodec().decode(fixtureDataset);
      expect(const WebworkSectionCodec().toMap(section).keys.toList(),
          WebworkSectionCodec.fieldOrder);
      final topLevel = [
        for (final line in const WebworkSectionCodec().encode(section).split('\n'))
          if (line.isNotEmpty && !line.startsWith(' '))
            line.substring(0, line.indexOf(':')),
      ];
      expect(topLevel, WebworkSectionCodec.fieldOrder);
    });

    test('WONEQR33-9: an absent optional field is omitted, not emitted empty '
        '[1002]', () {
      final map = const WebworkSectionCodec().toMap(WebworkSection(
        id: idC,
        headline: '',
        type: WebworkSectionType.container,
        created: t0,
        modified: t0,
      ));
      expect(map.keys, ['id', 'type', 'headline', 'created', 'modified']);
    });

    test('WONEQR33-10: the manifest sections map is sorted by key [1002]',
        () async {
      final doc = WebworkDocument(rootId: idC)
        ..attachSection(WebworkSection(
          id: idC,
          headline: 'Root',
          type: WebworkSectionType.container,
          created: t0,
          modified: t0,
          children: [
            WebworkChild(ref: WebworkRef(sectionId: idB)),
            WebworkChild(ref: WebworkRef(sectionId: idA)),
          ],
        ))
        ..attachSection(textSection(idB, headline: 'B'))
        ..attachSection(textSection(idA, headline: 'A'));
      final medium = TomMemoryBundleMedium();
      await bundles.save(doc, medium, now: t0);
      final manifest =
          await medium.readString(WebworkBundleStore.manifestFileName);
      final keys = RegExp(r'^    (\S+):', multiLine: true)
          .allMatches(manifest)
          .map((m) => m.group(1))
          .toList();
      expect(keys, [idA, idB, idC]);
    });

    test('WONEQR33-11: a writer refuses a fragment that does not re-read to '
        'the same section, and writes nothing [1002]', () async {
      // A NaN number is emitted unquoted and re-read as the string "NaN".
      final doc = twoSectionDoc();
      doc.putSection(WebworkSection(
        id: idB,
        headline: 'Intro',
        type: WebworkSectionType.text,
        created: t0,
        modified: t0,
        content: {'format': 'webwork', 'blocks': [], 'weight': double.nan},
      ));
      final medium = TomMemoryBundleMedium();
      await expectLater(
        bundles.save(doc, medium, now: t0, locator: locator),
        throwsA(formatError(idB, location: locator)),
      );
      expect(
        () => const WebworkSectionCodec().encodeChecked(doc.sections[idB]!),
        throwsA(isA<WebworkFormatException>()),
      );
      expect(
        () => WebworkKdbxStore().create(doc, key),
        throwsA(isA<WebworkFormatException>()),
      );
    });

    test('WONEQR33-12: rule-4 scalar quoting — plain only for the safe '
        'alphabet, never for a reserved word, a number or a trailing space '
        '[1002]', () {
      String emit(Object? v) => tomEmitYamlDocument({'k': v});
      expect(emit('plain text-1_2./@'), 'k: plain text-1_2./@\n');
      for (final reserved in ['true', 'False', 'NULL', 'yes', 'No', 'on', 'OFF']) {
        expect(emit(reserved), 'k: "$reserved"\n');
      }
      expect(emit('42'), 'k: "42"\n');
      expect(emit('1.5e3'), 'k: "1.5e3"\n');
      expect(emit('trailing '), 'k: "trailing "\n');
      expect(emit('-lead'), 'k: "-lead"\n');
      expect(emit(''), 'k: ""\n');
      expect(emit('a:b'), 'k: "a:b"\n');
      expect(emit(r'back\slash "q"' '\n\t'),
          r'k: "back\\slash \"q\"\n\t"' '\n');
      expect(emit(null), 'k: null\n');
      expect(emit(true), 'k: true\n');
      expect(emit(7), 'k: 7\n');
      expect(tomEmitYamlDocument({'needs quote': 1, r'$ref': 2}),
          '"needs quote": 1\n\$ref: 2\n');
    });

    test('WONEQR33-13: rule-4 quoting escapes \\r and every other control '
        'character, and such strings round-trip in any field [1002]', () {
      expect(tomEmitYamlDocument({'k': 'a\rb'}), 'k: "a\\rb"\n');
      expect(tomEmitYamlDocument({'k': 'x\u0000\u0007\u001b\u007f\u0085 '
              ' ﻿y'}),
          'k: "x\\u0000\\u0007\\u001B\\u007F\\u0085\\u2028\\u2029\\uFEFFy"\n');

      const nasty = 'line\r\nnext\u0000\u0001\u001f\u007f\u0080\u009f'
          '  ﻿ end';
      final section = WebworkSection(
        id: idC,
        headline: nasty,
        type: WebworkSectionType.todo,
        categories: [nasty],
        created: t0,
        modified: t0,
        content: {
          'items': [
            {'id': 'i1', 'title': nasty, nasty: nasty},
          ],
        },
        children: [
          WebworkChild(ref: WebworkRef(sectionId: idA), alias: nasty),
        ],
        presentation: const WebworkPresentation(notes: nasty),
      );
      const codec = WebworkSectionCodec();
      final fragment = codec.encodeChecked(section);
      final back = codec.decode(fragment);
      expect(back.headline, nasty);
      expect(back.categories, [nasty]);
      expect(back.children.single.alias, nasty);
      expect(back.presentation!.notes, nasty);
      final item = (back.content['items'] as List).single as Map;
      expect(item['title'], nasty);
      expect(item[nasty], nasty);
      expect(codec.encode(back), fragment);
      // A script source with a \r falls back to the quoted form and survives.
      final script = WebworkSection(
        id: idC,
        headline: 'S',
        type: WebworkSectionType.script,
        created: t0,
        modified: t0,
        content: {'language': 'dart', 'source': 'a\u0000b'},
      );
      expect(codec.decode(codec.encodeChecked(script)).content['source'],
          'a\u0000b');
    });

    test('WONEQR33-14: every line ends in \\n, no \\r, no document marker, in '
        'fragments and the manifest [1002]', () async {
      final medium = fixtureBundle();
      final doc = await bundles.load(medium);
      final out = TomMemoryBundleMedium();
      await bundles.save(doc, out, now: t0);
      for (final path in await out.listFiles()) {
        final text = await out.readString(path);
        expect(text, endsWith('\n'), reason: path);
        expect(text, isNot(contains('\r')), reason: path);
        expect(text, isNot(contains('\n\n')), reason: path);
        expect(text.split('\n'), isNot(contains('---')), reason: path);
        expect(text, isNot(startsWith('---')), reason: path);
        expect(text, isNot(contains('...\n')), reason: path);
      }
    });

    test('WONEQR33-15: the fixed canonical text decodes and re-encodes to the '
        'same bytes, every reserved field kept in place [1002]', () {
      const codec = WebworkSectionCodec();
      for (final fixture in [fixtureDataset, fixtureKanban]) {
        final section = codec.decode(fixture);
        expect(codec.encode(section), fixture);
        expect(codec.encodeChecked(section), fixture);
      }
      final dataset = codec.decode(fixtureDataset);
      expect(dataset.template, isTrue);
      expect(dataset.presentation!.aspect, WebworkDeckAspect.sixteenNine);
      expect(dataset.children.first.alias, 'The board');
      final kanban = codec.decode(fixtureKanban);
      final columns = kanban.content['columns'] as List;
      expect((columns.first as Map)['match'], {'tag': 'books', 'type': 'todo'});
    });

    test('WONEQR33-16: in bundle mode a load and a save reproduce every '
        'fixture file byte for byte, and the manifest with only the version '
        'bumped [1002]', () async {
      final doc = await bundles.load(fixtureBundle());
      final out = TomMemoryBundleMedium();
      await bundles.save(doc, out, now: t0);
      expect(await out.readString(fixtureFileA), fixtureDataset);
      expect(await out.readString(fixtureFileB), fixtureKanban);
      expect(await out.readString(WebworkBundleStore.manifestFileName),
          fixtureManifest.replaceFirst('version: 3', 'version: 4'));

      // Saving back into the source leaves both files untouched.
      final same = fixtureBundle();
      final reread = await bundles.load(same);
      await bundles.save(reread, same, now: t0);
      expect(await same.readString(fixtureFileA), fixtureDataset);
      expect(await same.readString(fixtureFileB), fixtureKanban);
      expect(await same.listFiles(),
          isNot(contains(startsWith(WebworkBundleStore.historyDirName))));
    });

    test('WONEQR33-17: in KDBX mode the webwork.content string is the fixture, '
        'byte for byte, and survives a read and a rewrite [1002]', () async {
      final store = WebworkKdbxStore();
      final doc = await bundles.load(fixtureBundle());
      final file = await sealed(store, doc);
      String contentOf(KdbxFile f, String id) => f.body.rootGroup.entries
          .firstWhere((e) =>
              e.getString(WebworkKdbxStore.keyContent)?.getText() != null &&
              e.getString(WebworkKdbxStore.keyContent)!
                  .getText()!
                  .startsWith('id: $id'))
          .getString(WebworkKdbxStore.keyContent)!
          .getText()!;
      expect(contentOf(file, idA), fixtureDataset);
      expect(contentOf(file, idB), fixtureKanban);

      final back = store.read(file);
      store.writeInto(back, file);
      final again = await store.load(await store.saveBytes(file), key);
      expect(contentOf(again, idA), fixtureDataset);
      expect(contentOf(again, idB), fixtureKanban);
    });
  });

  group('woneqr33 reference grammar (§4.1)', () {
    test('WONEQR33-18: a reference splits at the last "#" [1002]', () {
      final ref = WebworkRef.parse('../a#b/notes.webwork#$idA');
      expect(ref.documentLocator, '../a#b/notes.webwork');
      expect(ref.sectionId, idA);
      expect(WebworkRef.parse('#$idA').isInternal, isTrue);
      expect(ref.encode(), '../a#b/notes.webwork#$idA');
    });

    test('WONEQR33-19: a reference with no "#" is rejected, and so is a '
        'fragment holding one [1002]', () {
      expect(() => WebworkRef.parse(idA), throwsFormatException);
      expect(
        () => const WebworkSectionCodec().decode(
            fixtureKanban.replaceFirst('content:', 'children:\n  - \$ref: $idA\ncontent:')),
        throwsA(formatError('no "#"', sectionId: idB)),
      );
    });

    test('WONEQR33-20: a reference with an empty UUID is rejected, and so is a '
        'fragment holding one [1002]', () {
      expect(() => WebworkRef.parse('../x.webwork#'), throwsFormatException);
      expect(() => WebworkRef.parse('#'), throwsFormatException);
      expect(
        () => const WebworkSectionCodec().decode(fixtureKanban.replaceFirst(
            'content:', 'children:\n  - \$ref: "../x.webwork#"\ncontent:')),
        throwsA(formatError('empty section id', sectionId: idB)),
      );
    });
  });

  group('woneqr33 KDBX reserved entries and passwords (§6.6, §6.2, §7.6)', () {
    test('WONEQR33-21: the asset store is the entry with UUID '
        '00000000-0000-4000-8000-000000000021 [1002]', () async {
      final store = WebworkKdbxStore();
      final doc = twoSectionDoc();
      final asset = doc.assets.ingest(
        Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 1, 2]),
        mime: 'image/png',
        ceiling: const TomObjectCeiling(
            configured: tomDefaultObjectCeilingBytes),
      );
      doc.putSection(WebworkSection(
        id: idB,
        headline: 'Intro',
        type: WebworkSectionType.text,
        created: t0,
        modified: t0,
        content: {
          'format': webworkDocFormat,
          'blocks': [
            {
              'type': WebworkBlockType.image.wire,
              'data': {'asset': asset.id, 'kind': 'bitmap', 'alt': 'x'},
            },
          ],
        },
      ));
      final file = await sealed(store, doc);
      expect(WebworkKdbxStore.assetsEntryUuid,
          '00000000-0000-4000-8000-000000000021');
      final entry = file.body.rootGroup.entries.singleWhere((e) =>
          e.uuid == tomKdbxUuidFromCanonical('00000000-0000-4000-8000-000000000021'));
      expect(entry.getString(WebworkKdbxStore.keyType)?.getText(), 'assets');
      expect(entry.getBinary(KdbxKey(asset.id)), isNotNull);
    });

    test('WONEQR33-22: a password section\'s notes are written to the native '
        'Notes field and read back into content.notes [1002]', () async {
      final store = WebworkKdbxStore();
      final doc = twoSectionDoc();
      doc.attachSection(WebworkSection(
        id: idPw,
        headline: 'GitHub',
        type: WebworkSectionType.password,
        created: t0,
        modified: t0,
        content: {
          'username': 'al',
          'password': TomProtectedValue.of('s3cret'),
          'url': 'https://github.com',
          'notes': 'Recovery codes are in the safe.\nRotate yearly.',
        },
      ));
      final file = await sealed(store, doc);
      final entry = file.body.rootGroup.entries
          .singleWhere((e) => e.uuid == tomKdbxUuidFromCanonical(idPw));
      expect(entry.getString(KdbxKey('Notes'))?.getText(),
          'Recovery codes are in the safe.\nRotate yearly.');
      expect(entry.getString(WebworkKdbxStore.keyContent), isNull);

      final back = store.read(file);
      expect(back.sections[idPw]!.content, {
        'username': 'al',
        'password': TomProtectedValue.of('s3cret'),
        'url': 'https://github.com',
        'notes': 'Recovery codes are in the safe.\nRotate yearly.',
      });

      // Clearing the notes removes the field.
      back.putSection(WebworkSection(
        id: idPw,
        headline: 'GitHub',
        type: WebworkSectionType.password,
        created: t0,
        modified: t0,
        content: {'username': 'al', 'password': TomProtectedValue.of('s3cret')},
      ));
      store.writeInto(back, file);
      expect(entry.getString(KdbxKey('Notes')), isNull);
    });
  });

  group('woneqr33 directory ↔ ZIP (§9.2)', () {
    late Directory scratch;
    setUp(() {
      final ztmp = workspaceZtmp()..createSync(recursive: true);
      scratch = ztmp.createTempSync('woneqr33_');
    });
    tearDown(() => scratch.deleteSync(recursive: true));

    test('WONEQR33-23: directory → ZIP → directory copies every file byte for '
        'byte and leaves the version alone [1002]', () async {
      final source = Directory('${scratch.path}/a.webwork');
      final doc = await bundles.load(fixtureBundle());
      await bundles.save(doc, TomDirectoryBundleMedium(source), now: t0);
      // A second save that replaces a section gives the bundle a .history/
      // tree to carry.
      doc.putSection(textSection(idB, headline: 'Board'));
      await bundles.save(doc, TomDirectoryBundleMedium(source),
          now: t0.add(const Duration(minutes: 1)));
      final before = await TomDirectoryBundleMedium(source).listFiles();
      expect(before, contains(startsWith('.history/')));

      final zip = await webworkZipFromDirectory(source);
      final target = Directory('${scratch.path}/b.webwork');
      await webworkDirectoryFromZip(zip, target);

      final a = TomDirectoryBundleMedium(source);
      final b = TomDirectoryBundleMedium(target);
      expect(await b.listFiles(), before);
      for (final path in before) {
        expect(await b.readBytes(path), await a.readBytes(path), reason: path);
      }
      final zipped = TomMemoryBundleMedium.fromZip(zip);
      expect(await zipped.listFiles(), before);
      expect((await bundles.load(b)).version, doc.version);
    });

    test('WONEQR33-24: repackaging refuses a non-empty target and a source '
        'without a manifest [1002]', () async {
      final target = TomMemoryBundleMedium.fromText({'stray.txt': 'x'});
      await expectLater(
        webworkRepackageBundle(fixtureBundle(), target),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        webworkRepackageBundle(TomMemoryBundleMedium.fromText({'x.yaml': 'a: 1\n'}),
            TomMemoryBundleMedium()),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('woneqr33 migration (§10)', () {
    String legacyText(String id) => '''
id: $id
type: text
headline: Old
created: "2026-10-02T09:00:00.000Z"
modified: "2026-10-02T09:00:00.000Z"
content:
  format: webwork
  paragraphs: []
''';

    const legacyRoot = '''
id: 33000000-0000-4000-8000-00000000000a
type: container
headline: Root
created: "2026-10-02T09:00:00.000Z"
modified: "2026-10-02T09:00:00.000Z"
children:
  - \$ref: "#33000000-0000-4000-8000-00000000000b"
''';

    TomMemoryBundleMedium legacyBundle() => TomMemoryBundleMedium.fromText({
          WebworkBundleStore.manifestFileName: '''
webwork:
  formatVersion: "0.9"
  version: 5
  root: $idA
  sections:
    $idA: root--33000000.webwork.yaml
    $idB: old--33000000.webwork.yaml
''',
          'root--33000000.webwork.yaml': legacyRoot,
          'old--33000000.webwork.yaml': legacyText(idB),
        });

    test('WONEQR33-25: an older major is migrated on load by the registered '
        'chain [1002]', () async {
      const store = WebworkBundleStore(migrations: migrations);
      final doc = await store.load(legacyBundle(), locator: locator);
      expect(doc.formatVersion, WebworkDocument.currentFormatVersion);
      expect(doc.migratedFrom, '0.9');
      expect(doc.sections[idB]!.content, {'format': 'webwork', 'blocks': []});
    });

    test('WONEQR33-26: an older major with no registered migration is refused '
        'naming both versions and the container [1002]', () async {
      await expectLater(
        bundles.load(legacyBundle(), locator: locator),
        throwsA(isA<WebworkFormatException>()
            .having((e) => e.message, 'message',
                allOf(contains('0.9'), contains('1.0')))
            .having((e) => e.location, 'location', locator)),
      );
    });

    test('WONEQR33-27: the first save rewrites at the current version and '
        'snapshots every rewritten part, and only those [1002]', () async {
      const store = WebworkBundleStore(migrations: migrations);
      final medium = legacyBundle();
      final doc = await store.load(medium, locator: locator);
      await store.save(doc, medium, now: t0, locator: locator);

      final manifest =
          await medium.readString(WebworkBundleStore.manifestFileName);
      expect(manifest, contains('formatVersion: "1.0"'));
      expect(manifest, contains('version: 6'));
      final history = await store.historyFiles(medium, idB);
      expect(history, hasLength(1));
      expect(await medium.readString(history.single), legacyText(idB));
      // The root's bytes did not change, so it was neither rewritten nor
      // snapshotted.
      expect(await store.historyFiles(medium, idA), isEmpty);
      expect(await medium.readString('root--33000000.webwork.yaml'),
          legacyRoot);
      expect(await medium.readString('old--33000000.webwork.yaml'),
          isNot(contains('paragraphs')));
    });

    test('WONEQR33-28: in KDBX mode the migration runs on read, and the write '
        'keeps the pre-migration content in entry history [1002]', () async {
      const plain = WebworkKdbxStore.new;
      final store = plain(migrations: migrations);
      final file = await sealed(store, twoSectionDoc());
      final entry = file.body.rootGroup.entries
          .singleWhere((e) => e.uuid == tomKdbxUuidFromCanonical(idB));
      entry.setString(WebworkKdbxStore.keyContent, PlainValue(legacyText(idB)));
      file.body.meta.customData[WebworkKdbxStore.keyFormatVersion] = '0.9';
      final reopened = await store.load(await store.saveBytes(file), key);

      expect(
        () => WebworkKdbxStore().read(reopened, locator: locator),
        throwsA(isA<WebworkFormatException>()),
      );
      final doc = store.read(reopened, locator: locator);
      expect(doc.migratedFrom, '0.9');
      expect(doc.sections[idB]!.content['blocks'], isEmpty);

      store.writeInto(doc, reopened, locator: locator);
      expect(reopened.body.meta.customData[WebworkKdbxStore.keyFormatVersion],
          '1.0');
      final live = reopened.body.rootGroup.entries
          .singleWhere((e) => e.uuid == tomKdbxUuidFromCanonical(idB));
      expect(live.getString(WebworkKdbxStore.keyContent)!.getText(),
          isNot(contains('paragraphs')));
      expect(
        live.history.last.getString(WebworkKdbxStore.keyContent)!.getText(),
        legacyText(idB),
      );
    });
  });
}
