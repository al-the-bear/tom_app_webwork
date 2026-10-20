/// woneqr44 — the D6 residuals the wave-1 conformance ledger (F7, F6 row 9)
/// left open, as far as they live in core.
///
/// - D6 §1 / D1 §2.2 (item 1): a section of a `type:` this build does not know
///   loads as an **opaque** section — [WebworkSectionType.unknown], its
///   fragment kept verbatim — in a bundle and in a KDBX container, round-trips
///   byte-for-byte, prints as a placeholder, and is never edited or authored.
/// - §2.3 / S20 (item 3): the stored delta is normalized on write through the
///   projection's one merge function.
/// - §3.1 (item 4): an embed carries no children — the projection does not
///   walk them and the write normalization drops them; a malformed `ref` is a
///   placeholder rather than an exception (item 6).
/// - §3.3 (item 7): writing a text body that lost an embed block removes its
///   child slot in the same undo group.
/// - §5 (item 8, 9): an embed contributes its headline only, to plain text and
///   to search; heading blocks never reach the TOC.
///
/// The decision behind item 1 is recorded on [WebworkSectionType.unknown] and
/// in D6 §1's woneqr44 amendment: an enum member, so every table keyed on the
/// type has to answer for it, holding the type name and the fragment in its
/// content, so every path that carries a section carries it.
library;

import 'dart:convert';

import 'package:kdbx/kdbx.dart';
import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

const idRoot = '44000000-0000-4000-8000-000000000001';
const idText = '44000000-0000-4000-8000-000000000002';
const idDiagram = '44000000-0000-4000-8000-000000000003';
const idOther = '44000000-0000-4000-8000-000000000004';
final t0 = DateTime.utc(2026, 10, 4, 9);

Credentials get key => Credentials(ProtectedValue.fromString('woneqr44'));

/// A later build's section, deliberately **not** in this build's canonical
/// form — a comment, a quoted scalar, a flow mapping, keys out of §3.4 order,
/// a field §3.1 does not have — so that "byte-for-byte" is tested rather than
/// "re-emitted the same canonical text".
const diagramFragment = '# written by a build that knows diagrams\n'
    'id: $idDiagram\n'
    'type: diagram\n'
    'headline: "Flow chart"\n'
    'modified: 2026-09-01T10:00:00.000Z\n'
    'created: 2026-09-01T10:00:00.000Z\n'
    'categories: [design]\n'
    'content:\n'
    '  nodes: [{shape: box, label: \'Start\'}, {shape: diamond}]\n'
    '  edges:   []\n'
    'layout: {direction: LR}\n';

WebworkSection textSection({
  String headline = 'Notes',
  List<Object?> blocks = const [],
  List<WebworkChild> children = const [],
}) =>
    WebworkSection(
      id: idText,
      headline: headline,
      type: WebworkSectionType.text,
      created: t0,
      modified: t0,
      content: {'format': webworkDocFormat, 'blocks': blocks},
      children: children,
    );

WebworkDocument baseDocument() => WebworkDocument(rootId: idRoot)
  ..attachSection(WebworkSection(
    id: idRoot,
    headline: 'Root',
    type: WebworkSectionType.container,
    created: t0,
    modified: t0,
    children: [
      WebworkChild(ref: WebworkRef(sectionId: idText)),
      WebworkChild(ref: WebworkRef(sectionId: idDiagram)),
    ],
  ))
  ..attachSection(textSection())
  ..attachSection(WebworkSection(
    id: idDiagram,
    // The later build's headline, so the bundle's file name (§5.2) is the
    // one that build would have chosen.
    headline: 'Flow chart',
    type: WebworkSectionType.text,
    created: t0,
    modified: t0,
    content: const {'format': webworkDocFormat, 'blocks': []},
  ))
  ..markClean();

/// A bundle whose [idDiagram] part is [diagramFragment], verbatim — what a
/// later build would have written.
Future<(TomMemoryBundleMedium, String)> bundleWithDiagram() async {
  const store = WebworkBundleStore();
  final medium = TomMemoryBundleMedium();
  await store.save(baseDocument(), medium, now: t0);
  final path = medium.files.keys.singleWhere((p) =>
      !p.startsWith('.history') &&
      p != 'webwork.yaml' &&
      utf8.decode(medium.files[p]!).contains('id: $idDiagram'));
  medium.files[path] = utf8.encode(diagramFragment);
  return (medium, path);
}

Map<String, Object?> paragraph(String id, List<Object?> delta) => {
      'id': id,
      'type': 'paragraph',
      'data': {'delta': delta},
    };

Map<String, Object?> embed(String id, Object? ref,
        {List<Object?>? children}) =>
    {
      'id': id,
      'type': webworkEmbedBlockType,
      'data': {webworkEmbedRefKey: ref},
      'children': ?children,
    };

void main() {
  group('WONEQR44-1: an unknown section type loads opaque (D6 §1, D1 §2.2)',
      () {
    test('WONEQR44-1a: a bundle loads it, and saves it byte-for-byte [1004]',
        () async {
      const store = WebworkBundleStore();
      final (medium, path) = await bundleWithDiagram();

      // It used to throw: `WebworkSectionType.parse` refused the name.
      final doc = await store.load(medium);
      final opaque = doc.sections[idDiagram]!;
      expect(opaque.type, WebworkSectionType.unknown);
      expect(opaque.isOpaque, isTrue);
      expect(opaque.typeName, 'diagram');
      expect(opaque.headline, 'Flow chart');
      expect(opaque.categories, ['design']);
      expect(opaque.opaqueFragment, diagramFragment);
      expect(const WebworkSectionCodec().encode(opaque), diagramFragment);

      // An unrelated edit, then a save: the part is not rewritten.
      doc.updateHeadline(idText, 'Notes, edited');
      await store.save(doc, medium, now: t0.add(const Duration(hours: 1)));
      final after = medium.files.entries
          .where((e) => !e.key.startsWith('.history'))
          .map((e) => utf8.decode(e.value))
          .where((text) => text.contains('id: $idDiagram'));
      expect(after.single, diagramFragment,
          reason: 'the opaque part is written back exactly as it was read');
      expect(medium.files.keys.where((p) => p.contains('.history/$idDiagram')),
          isEmpty,
          reason: 'an untouched part acquires no history snapshot');
      expect(path, isNotEmpty);

      // And it loads again, still opaque.
      final reloaded = await store.load(medium);
      expect(reloaded.sections[idDiagram]!.opaqueFragment, diagramFragment);
    });

    test('WONEQR44-1b: a KDBX entry of an unknown type is an opaque section, '
        'written back untouched [1004]', () async {
      final store = WebworkKdbxStore();
      final file = store.create(baseDocument(), key);
      final entry = file.body.rootGroup.entries.singleWhere(
          (e) => tomCanonicalFromKdbxUuid(e.uuid) == idDiagram);
      entry
        ..setString(WebworkKdbxStore.keyType, PlainValue('diagram'))
        ..setString(WebworkKdbxStore.keyContent, PlainValue(diagramFragment));
      final reopened = await store.load(await store.saveBytes(file), key);

      // It used to be skipped as a non-section entry, so the root's child slot
      // pointed at nothing.
      final doc = store.read(reopened);
      final opaque = doc.sections[idDiagram]!;
      expect(opaque.isOpaque, isTrue);
      expect(opaque.typeName, 'diagram');
      expect(opaque.opaqueFragment, diagramFragment);

      doc.updateHeadline(idText, 'Notes, edited');
      final historyBefore = reopened.body.rootGroup.entries
          .singleWhere((e) => tomCanonicalFromKdbxUuid(e.uuid) == idDiagram)
          .history
          .length;
      store.writeInto(doc, reopened);
      final saved = await store.load(await store.saveBytes(reopened), key);
      final written = saved.body.rootGroup.entries.singleWhere(
          (e) => tomCanonicalFromKdbxUuid(e.uuid) == idDiagram);
      expect(written.getString(WebworkKdbxStore.keyContent)?.getText(),
          diagramFragment);
      expect(written.getString(WebworkKdbxStore.keyType)?.getText(), 'diagram');
      expect(written.history.length, historyBefore,
          reason: 'an opaque entry is not rewritten, so it gains no snapshot');
    });

    test('WONEQR44-1c: a reserved entry of a later wave stays a non-section '
        '— the discriminator is a section-shaped fragment [1004]', () async {
      final store = WebworkKdbxStore();
      final file = store.create(baseDocument(), key);
      // Document-scoped data under an unknown type: no `id`/`type` of its own.
      final reserved = KdbxEntry.create(file, file.body.rootGroup)
        ..assignUuid(tomKdbxUuidFromCanonical(
            '00000000-0000-4000-8000-0000000000fe'));
      file.body.rootGroup.addEntry(reserved);
      reserved
        ..setString(WebworkKdbxStore.keyType, PlainValue('glossary'))
        ..setString(WebworkKdbxStore.keyContent, PlainValue('terms: {}\n'));
      // Section-shaped, but its id is not the entry's: not this entry's
      // section either.
      final mismatched = KdbxEntry.create(file, file.body.rootGroup)
        ..assignUuid(tomKdbxUuidFromCanonical(
            '00000000-0000-4000-8000-0000000000ff'));
      file.body.rootGroup.addEntry(mismatched);
      mismatched
        ..setString(WebworkKdbxStore.keyType, PlainValue('diagram'))
        ..setString(WebworkKdbxStore.keyContent, PlainValue(diagramFragment));

      final doc = store.read(await store.load(await store.saveBytes(file), key));
      expect(doc.sections.keys, unorderedEquals([idRoot, idText, idDiagram]));
      expect(WebworkKdbxStore.isNonSectionEntry(reserved), isTrue);
      expect(WebworkKdbxStore.isNonSectionEntry(mismatched), isTrue);
    });

    test('WONEQR44-1e: it crosses containers with its bytes — bundle to KDBX '
        'and back [1004]', () async {
      const bundles = WebworkBundleStore();
      final kdbx = WebworkKdbxStore();
      final (medium, _) = await bundleWithDiagram();
      final fromBundle = await bundles.load(medium);

      final file = await kdbx.load(
          await kdbx.saveBytes(kdbx.create(fromBundle, key)), key);
      final viaKdbx = kdbx.read(file);
      expect(viaKdbx.sections[idDiagram]!.opaqueFragment, diagramFragment);

      final back = TomMemoryBundleMedium();
      await bundles.save(viaKdbx, back, now: t0);
      expect(
        back.files.values.map(utf8.decode).where((t) => t.contains(idDiagram)),
        contains(diagramFragment),
      );
    });

    test('WONEQR44-1f: it is shown and never authored or edited [1004]',
        () async {
      final doc = await const WebworkBundleStore()
          .load((await bundleWithDiagram()).$1);
      final opaque = doc.sections[idDiagram]!;

      // Never parsed into, never offered.
      expect(WebworkSectionType.tryParse('unknown'), isNull);
      expect(WebworkSectionType.authorable,
          isNot(contains(WebworkSectionType.unknown)));
      expect(WebworkSectionType.authorable, hasLength(9));
      expect(webworkAgentCreatableTypes, isNot(contains('unknown')));
      expect(webworkExtractionTargets(WebworkSectionType.unknown), isEmpty);
      expect(
        webworkInlineRefusal(
            host: WebworkSectionType.text, part: WebworkSectionType.unknown),
        isNotNull,
      );
      expect(
        () => doc.createSection(id: idOther, type: WebworkSectionType.unknown),
        throwsArgumentError,
      );

      // Never edited, and a refused edit leaves nothing behind.
      expect(() => doc.updateHeadline(idDiagram, 'Renamed'), throwsStateError);
      expect(() => doc.updateContent(idDiagram, const {}), throwsStateError);
      expect(() => doc.updateType(idDiagram, WebworkSectionType.text),
          throwsStateError);
      expect(() => doc.updateType(idText, WebworkSectionType.unknown),
          throwsStateError);
      expect(doc.sections[idText]!.type, WebworkSectionType.text);
      expect(opaque.opaqueFragment, diagramFragment);
      expect(doc.dirty, isFalse);

      // Shown: it prints as the placeholder, and search finds it by headline.
      final stream = WebworkSerializeVisitor().serialize(doc, idRoot);
      final text = const WebworkPlainTextEmitter().emitText(
          [for (final p in stream.pages) ...p.blocks]);
      expect(text, contains('[unsupported section type "diagram"]'));
      expect(text, isNot(contains('diamond')),
          reason: 'the fragment is a later build\'s, never printed raw');
      final search = WebworkSearch()..addDocument('mem:/doc', doc);
      expect(
        search
            .query(const WebworkSearchQuery(text: 'flow'))
            .map((e) => e.sectionId),
        [idDiagram],
      );

      // Moved and deleted like any section: the slots belong to others.
      doc.deleteSection(idDiagram);
      expect(doc.sections.containsKey(idDiagram), isFalse);
    });
  });

  group('WONEQR44-3: the stored delta is normalized (§2.3, S20)', () {
    test('WONEQR44-3a: adjacent identical runs merge, through the one merge '
        'function, and nothing is lost [1004]', () {
      final normalized = webworkNormalizeDelta([
        {'insert': 'Hel'},
        {'insert': 'lo '},
        {'insert': ''},
        {
          'insert': 'bo',
          'attributes': {'bold': true, 'x_later': 1},
        },
        {
          'insert': 'ld',
          'attributes': {'bold': true, 'x_later': 1},
        },
        {
          'insert': '!',
          'attributes': {'bold': true},
        },
        {
          'insert': {'image': 'x'},
        },
        {'insert': 'a', 'attributes': <String, Object?>{}},
        {'insert': 'b'},
      ]);
      expect(normalized, [
        {'insert': 'Hello '},
        {
          'insert': 'bold',
          'attributes': {'bold': true, 'x_later': 1},
        },
        {
          'insert': '!',
          'attributes': {'bold': true},
        },
        {
          'insert': {'image': 'x'},
        },
        {'insert': 'ab', 'attributes': <String, Object?>{}},
      ]);
      // The projection's spans and the stored delta agree on the merge.
      expect(
        webworkMergeSpans(const [
          WebworkInlineSpan('a'),
          WebworkInlineSpan(''),
          WebworkInlineSpan('b'),
          WebworkInlineSpan('c', bold: true),
        ]).map((s) => s.text),
        ['ab', 'c'],
      );
    });

    test('WONEQR44-3b: a body is normalized block by block, nested ones '
        'included, and an unknown block is kept [1004]', () {
      final blocks = webworkNormalizeTextBlocks([
        paragraph('p1', [
          {'insert': 'a'},
          {'insert': 'b'},
        ]),
        {
          'id': 'l1',
          'type': 'bulleted_list',
          'data': {
            'delta': [
              {'insert': 'x'},
            ],
          },
          'children': [
            paragraph('p2', [
              {'insert': 'c'},
              {'insert': 'd'},
            ]),
          ],
        },
        {
          'id': 'u1',
          'type': 'later_block',
          'data': {'payload': 7},
        },
      ]);
      expect((blocks[0] as Map)['data'], {
        'delta': [
          {'insert': 'ab'},
        ],
      });
      expect(
        (((blocks[1] as Map)['children'] as List)[0] as Map)['data'],
        {
          'delta': [
            {'insert': 'cd'},
          ],
        },
      );
      expect(blocks[2], {
        'id': 'u1',
        'type': 'later_block',
        'data': {'payload': 7},
      });
    });
  });

  group('WONEQR44-4: an embed carries no children (§3.1)', () {
    final nested = embed('e1', '#$idOther', children: [
      paragraph('ghost', [
        {'insert': 'stored under the embed'},
      ]),
      embed('e2', '#$idRoot'),
    ]);

    test('WONEQR44-4a: the projection does not walk them, nor does the '
        'reference list [1004]', () {
      final projected =
          const WebworkRichTextCodec().project({'blocks': [nested]});
      expect(projected, hasLength(1));
      expect(projected.single, isA<WebworkEmbedBlock>());
      expect(
        const WebworkRichTextCodec().textLines({'blocks': [nested]}).join(),
        isNot(contains('stored under the embed')),
      );
      final host = textSection(blocks: [nested]);
      expect(webworkBodyRefs(host), [WebworkRef(sectionId: idOther)]);
    });

    test('WONEQR44-4b: the write normalization drops them [1004]', () {
      final stored = webworkNormalizeTextBlocks([nested]).single as Map;
      expect(stored.containsKey('children'), isFalse);
      expect(stored['data'], {webworkEmbedRefKey: '#$idOther'});
    });
  });

  group('WONEQR44-6: a missing or malformed ref is a placeholder (§3.1)', () {
    test('WONEQR44-6a: the projection marks it with what was stored, and '
        'nothing throws [1004]', () {
      final projected = const WebworkRichTextCodec().project({
        'blocks': [
          embed('e1', null),
          embed('e2', 42),
          embed('e3', 'no-hash-here'),
          embed('e4', '#'),
        ],
      });
      expect(projected, everyElement(isA<WebworkMarkerBlock>()));
      expect([for (final b in projected) (b as WebworkMarkerBlock).text], [
        '[webwork-embed without a reference]',
        '[webwork-embed with an invalid reference: 42]',
        '[webwork-embed with an invalid reference: no-hash-here]',
        '[webwork-embed with an invalid reference: #]',
      ]);
      expect(webworkEmbedRef('#$idOther'), WebworkRef(sectionId: idOther));
      expect(webworkEmbedRef('nope'), isNull);
    });
  });

  group('WONEQR44-7: deleting an embed block removes its slot (§3.3)', () {
    WebworkDocument withEmbed() {
      final doc = baseDocument();
      webworkInsertReference(
        host: doc.sections[idText]!,
        ref: WebworkRef(sectionId: idDiagram),
        newId: () => 'blk-embed',
      );
      doc.markClean();
      return doc;
    }

    test('WONEQR44-7a: the slot goes with the block, as one undo step, and '
        'the section stays [1004]', () async {
      final doc = withEmbed();
      final history = WebworkUndoStack(doc);
      final host = doc.sections[idText]!;
      expect(host.children.single.embedded, isTrue);

      final changed = webworkWriteTextBody(host, {
        'format': webworkDocFormat,
        'blocks': [
          paragraph('p', [
            {'insert': 'left'},
          ]),
        ],
      });
      expect(changed, isTrue);
      expect(host.children, isEmpty);
      expect(doc.sections.containsKey(idDiagram), isTrue,
          reason: 'only the reference goes (D5 §3.3)');
      expect(history.undoCount, 1,
          reason: 'body and slot are one undo group');

      await history.undo();
      expect(host.children.single.ref, WebworkRef(sectionId: idDiagram));
      expect(webworkBodyRefs(host), [WebworkRef(sectionId: idDiagram)]);
    });

    test('WONEQR44-7b: an edit that keeps the block, or a second block of '
        'the same reference, keeps the slot [1004]', () {
      final doc = withEmbed();
      final host = doc.sections[idText]!;
      final blocks = [...host.content['blocks']! as List];
      webworkWriteTextBody(host, {
        'format': webworkDocFormat,
        'blocks': [
          ...blocks,
          paragraph('p', [
            {'insert': 'typed'},
          ]),
        ],
      });
      expect(host.children, hasLength(1));

      // Two blocks, two slots; one block goes, one slot goes.
      webworkInsertReference(
        host: host,
        ref: WebworkRef(sectionId: idDiagram),
        newId: () => 'blk-embed-2',
      );
      expect(host.children, hasLength(2));
      webworkWriteTextBody(host, {
        'format': webworkDocFormat,
        'blocks': [
          for (final b in host.content['blocks']! as List)
            if ((b as Map)['id'] != 'blk-embed-2') b,
        ],
      });
      expect(host.children, hasLength(1));
      expect(webworkBodyRefs(host), hasLength(1));
    });
  });

  group('WONEQR44-8: an embed contributes its headline only (§5)', () {
    WebworkDocument doc() {
      final d = baseDocument();
      d.attachSection(WebworkSection(
        id: idOther,
        headline: 'Embedded chapter',
        type: WebworkSectionType.text,
        created: t0,
        modified: t0,
        content: {
          'format': webworkDocFormat,
          'blocks': [
            paragraph('inner', [
              {'insert': 'zebra body words'},
            ]),
          ],
        },
      ));
      d.updateContent(idText, {
        'format': webworkDocFormat,
        'blocks': [
          paragraph('p', [
            {'insert': 'Host words'},
          ]),
          embed('e', '#$idOther'),
        ],
      });
      return d;
    }

    test('WONEQR44-8a: to the plain-text projection [1004]', () {
      final d = doc();
      final host = d.sections[idText]!;
      expect(
        const WebworkRichTextCodec()
            .plainTextLines(host.content, resolve: d.resolveRef),
        ['Host words', 'Embedded chapter'],
      );
      expect(
        const WebworkRichTextCodec()
            .textLines(host.content, resolve: d.resolveRef),
        ['Host words', 'Embedded chapter'],
      );
    });

    test('WONEQR44-8b: to search — the body is found under its own section '
        'only [1004]', () {
      final d = doc();
      expect(webworkSectionPlainText(d.sections[idText]!),
          'Host words Embedded chapter');
      final search = WebworkSearch()..addDocument('mem:/doc', d);
      expect(
        search
            .query(const WebworkSearchQuery(text: 'zebra'))
            .map((e) => e.sectionId),
        [idOther],
      );
      expect(
        search
            .query(const WebworkSearchQuery(text: 'chapter'))
            .map((e) => e.sectionId)
            .toSet(),
        {idText, idOther},
      );
    });

    test('WONEQR44-8c: the §7 serializer still expands it in place [1004]',
        () {
      final d = doc();
      final text = const WebworkPlainTextEmitter().emitText([
        for (final p in WebworkSerializeVisitor().serialize(d, idRoot).pages)
          ...p.blocks,
      ]);
      expect(text, contains('zebra body words'),
          reason: 'print and copy expand an embed; only the projection and '
              'search are headline-only');
    });
  });

  group('WONEQR44-9: the TOC is section headlines only (§5)', () {
    test('WONEQR44-9a: body heading blocks never reach it [1004]', () {
      final d = baseDocument();
      d.updateContent(idText, {
        'format': webworkDocFormat,
        'blocks': [
          {
            'id': 'h1',
            'type': 'heading',
            'data': {
              'level': 1,
              'delta': [
                {'insert': 'A body heading'},
              ],
            },
          },
          {
            'id': 'h2',
            'type': 'heading',
            'data': {
              'level': 2,
              'delta': [
                {'insert': 'Another body heading'},
              ],
            },
          },
        ],
      });
      final toc = const WebworkTocVisitor().headlines(d);
      expect(toc.map((e) => e.headline), isNot(contains('A body heading')));
      expect(
          toc.map((e) => e.headline), isNot(contains('Another body heading')));
      expect(toc.map((e) => e.sectionId), containsAll([idRoot, idText]));
    });
  });
}
