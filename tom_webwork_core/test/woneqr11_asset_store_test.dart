/// woneqr11 — the D21 §3 content-addressed asset store, in both
/// serializations (format spec §5.6 / §6.6).
///
/// What the tests hold, in the order D21 states it: identity is the SHA-256
/// of the bytes and identical bytes are one asset (§3.1); the bundle and the
/// KDBX container hold the same assets under the same ids and convert into
/// each other byte for byte (§3.2); an asset lives while a live section names
/// it, is retired into the history area by a save and never inline, and
/// comes back from there when an undo names it again (§3.3); a missing asset
/// is a placeholder and a corrupted one an error. Plus the `webwork_image`
/// block's one-of rule and the D5 §7 rule that the print IR carries a
/// reference and never bytes.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_core_storage/testing.dart';

const idRoot = '0a000000-0000-4000-8000-000000000001';
const idText = '0a000000-0000-4000-8000-000000000002';
const idOther = '0a000000-0000-4000-8000-000000000003';
final t0 = DateTime.utc(2026, 10, 1, 9);
const ceiling = TomObjectCeiling(
  configured: tomDefaultObjectCeilingBytes,
);

Uint8List pngBytes([int seed = 1]) =>
    Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, seed, seed + 1]);

Credentials get key => Credentials(ProtectedValue.fromString('woneqr11-key'));

/// A `text` body holding one `webwork_image` block.
Map<String, Object?> imageBody({
  String? asset,
  String? url,
  String kind = 'bitmap',
}) => {
  'format': webworkDocFormat,
  'blocks': [
    {
      'type': WebworkBlockType.image.wire,
      'data': {'asset': ?asset, 'url': ?url, 'kind': kind, 'alt': 'diagram'},
    },
  ],
};

Map<String, Object?> get emptyBody => {
  'format': webworkDocFormat,
  'blocks': [],
};

/// A two-section document whose text section shows one ingested PNG.
(WebworkDocument, TomAsset) imageDoc({int seed = 1}) {
  final doc = WebworkDocument(rootId: idRoot)
    ..attachSection(
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        created: t0,
        children: [WebworkChild(ref: WebworkRef(sectionId: idText))],
      ),
    );
  final asset = doc.assets.ingest(
    pngBytes(seed),
    mime: 'image/png',
    ceiling: ceiling,
  );
  doc.attachSection(
    WebworkSection(
      id: idText,
      headline: 'Picture',
      type: WebworkSectionType.text,
      created: t0,
      content: imageBody(asset: asset.id),
    ),
  );
  doc.markClean();
  return (doc, asset);
}

/// A KDBX container holding [doc], saved and reopened, so the next write is
/// the first modification — as in production (see woneprpb17's note).
Future<KdbxFile> sealed(WebworkKdbxStore store, WebworkDocument doc) async =>
    store.load(await store.saveBytes(store.create(doc, key)), key);

/// The §6.6 reserved entry, found the way a reader must find it: by type.
KdbxEntry assetEntry(KdbxFile file) => file.body.rootGroup.entries.firstWhere(
  (e) =>
      e.getString(WebworkKdbxStore.keyType)?.getText() ==
      WebworkKdbxStore.assetsEntryType,
);

void main() {
  const bundles = WebworkBundleStore();

  group('§3.1 identity', () {
    test('WONEQR11-1: an asset id is the SHA-256 of its bytes, and identical '
        'bytes are one asset however often they are ingested [1001]', () {
      final store = TomAssetStore(types: webworkAssetTypes);
      final a = store.ingest(pngBytes(), mime: 'image/png', ceiling: ceiling);
      final b = store.ingest(pngBytes(), mime: 'image/png', ceiling: ceiling);
      expect(a.id, tomSha256Hex(pngBytes()));
      expect(a.id, hasLength(64));
      expect(identical(a, b), isTrue);
      expect(store.assets, hasLength(1));
      expect(WebworkAssetKind.tryParse(a.kind), WebworkAssetKind.bitmap);
      expect(a.extension, 'png');
      final svg = store.ingest(
        utf8.encode('<svg/>'),
        mime: 'image/svg+xml',
        ceiling: ceiling,
      );
      expect(WebworkAssetKind.tryParse(svg.kind), WebworkAssetKind.vector);
    });

    test('WONEQR11-2: ingest refuses a type it cannot file, and a size over '
        'the ceiling — before anything is stored (§3.4) [1001]', () {
      final store = TomAssetStore(types: webworkAssetTypes);
      expect(
        () => store.ingest(pngBytes(), mime: 'image/tiff', ceiling: ceiling),
        throwsArgumentError,
      );
      expect(
        () => store.ingest(
          Uint8List(11),
          mime: 'image/png',
          ceiling: const TomObjectCeiling(configured: 10),
        ),
        throwsA(isA<TomObjectTooLargeException>()),
      );
      expect(store.assets, isEmpty);
    });
  });

  group('§3.2 symmetric serialization', () {
    test('WONEQR11-3: a bundle keeps the bytes under assets/<id>.<ext> and the '
        'binding in the manifest; a reload reads them lazily and verifies them '
        '[1001]', () async {
      final (doc, asset) = imageDoc();
      final medium = TomMemoryBundleMedium();
      await bundles.save(doc, medium, now: t0);

      final file = 'assets/${asset.id}.png';
      expect(medium.files[file], pngBytes());
      final manifest = await medium.readString('webwork.yaml');
      expect(manifest, contains('assets:'));
      expect(manifest, contains('file: $file'));
      expect(manifest, contains('mime: image/png'));
      expect(manifest, contains('kind: bitmap'));
      expect(manifest, contains('bytes: 10'));

      final back = await bundles.load(medium);
      final loaded = back.assets.assets[asset.id]!;
      expect(loaded.isLoaded, isFalse, reason: 'opening reads no image');
      expect(await loaded.bytes(), pngBytes());
    });

    test(
      'WONEQR11-4: S1 for an asset-bearing bundle — save, load, save again '
      'is byte-identical, and the second save writes nothing [1001]',
      () async {
        final (doc, _) = imageDoc();
        final medium = TomMemoryBundleMedium();
        await bundles.save(doc, medium, now: t0);
        final first = Map.of(medium.files);

        final back = await bundles.load(medium);
        final recording = TomRecordingBundleMedium(medium);
        await bundles.save(
          back,
          recording,
          now: t0.add(const Duration(hours: 1)),
        );
        expect(
          recording.changeset.writes.keys,
          ['webwork.yaml'],
          reason: 'only the version counter moved; the asset is not rewritten',
        );
        expect(recording.changeset.deletes, isEmpty);

        // And into a fresh container: every file but the counter is identical.
        final fresh = TomMemoryBundleMedium();
        await bundles.save(await bundles.load(medium), fresh, now: t0);
        expect(fresh.files.keys, unorderedEquals(first.keys));
        for (final path in first.keys.where((p) => p != 'webwork.yaml')) {
          expect(fresh.files[path], first[path], reason: path);
        }
        String withoutVersion(Uint8List bytes) => utf8
            .decode(bytes)
            .split('\n')
            .where((l) => !l.trim().startsWith('version:'))
            .join('\n');
        expect(
          withoutVersion(fresh.files['webwork.yaml']!),
          withoutVersion(first['webwork.yaml']!),
        );
      },
    );

    test('WONEQR11-5: a KDBX container keeps the bytes as binaries on the '
        'reserved entry, which never becomes a section [1001]', () async {
      final kdbx = WebworkKdbxStore();
      final (doc, asset) = imageDoc();
      final file = await sealed(kdbx, doc);

      final entry = assetEntry(file);
      expect(entry.getString(WebworkKdbxStore.keyType)?.getText(), 'assets');
      expect(entry.getBinary(KdbxKey(asset.id))?.value, pngBytes());
      expect(
        entry.getString(WebworkKdbxStore.keyContent)?.getText(),
        contains('mime: image/png'),
      );

      final back = kdbx.read(file);
      expect(back.sections.keys, unorderedEquals([idRoot, idText]));
      expect(await back.assets.assets[asset.id]!.bytes(), pngBytes());
    });

    test('WONEQR11-6: bundle → KDBX → bundle and KDBX → bundle → KDBX keep the '
        'id and the bytes [1001]', () async {
      final kdbx = WebworkKdbxStore();
      final (doc, asset) = imageDoc();

      final medium = TomMemoryBundleMedium();
      await bundles.save(doc, medium, now: t0);
      final fromBundle = await bundles.load(medium);
      await fromBundle.assets.materialize();
      final container = kdbx.read(await sealed(kdbx, fromBundle));
      final again = TomMemoryBundleMedium();
      await bundles.save(container, again, now: t0);
      expect(
        again.files['assets/${asset.id}.png'],
        medium.files['assets/${asset.id}.png'],
      );

      final (doc2, asset2) = imageDoc(seed: 7);
      final first = kdbx.read(await sealed(kdbx, doc2));
      final bundle2 = TomMemoryBundleMedium();
      await bundles.save(first, bundle2, now: t0);
      final second = await bundles.load(bundle2);
      await second.assets.materialize();
      final last = kdbx.read(await sealed(kdbx, second));
      expect(await last.assets.assets[asset2.id]!.bytes(), pngBytes(7));
    });

    test('WONEQR11-7: the document store converts through its codecs — a '
        'lazily-read bundle saved as a KDBX container carries its images '
        '[1001]', () async {
      final storage = TomMemoryStorage(TomMemoryRemote());
      final store = WebworkDocumentStore(
        backends: [storage],
        codecs: [
          const WebworkBundleDocumentCodec(),
          WebworkKdbxDocumentCodec(keys: TomKdbxKeyProvider(defaultKey: key)),
        ],
      );
      final (doc, asset) = imageDoc();
      await store.create('mem:pics.webwork', doc, now: t0);
      final opened = await store.open('mem:pics.webwork');
      await store.create('mem:pics.webwork.kdbx', opened.document, now: t0);
      final encrypted = await store.open('mem:pics.webwork.kdbx');
      expect(
        await encrypted.document.assets.assets[asset.id]!.bytes(),
        pngBytes(),
      );
    });
  });

  group('§3.3 lifecycle', () {
    test('WONEQR11-8: deleting the block retires nothing until the save — an '
        'undo before it finds the asset still there [1001]', () async {
      final (doc, asset) = imageDoc();
      doc.updateContent(idText, emptyBody, label: 'Delete image');
      expect(
        doc.assets.assets,
        contains(asset.id),
        reason: 'never inline with the block delete',
      );
      doc.updateContent(idText, imageBody(asset: asset.id), label: 'Undo');

      final medium = TomMemoryBundleMedium();
      await bundles.save(doc, medium, now: t0);
      expect(medium.files, contains('assets/${asset.id}.png'));
    });

    test('WONEQR11-9: a bundle save retires an unreferenced asset into '
        '.history/.assets/ — never deleted — and a second save moves nothing '
        '[1001]', () async {
      final (doc, asset) = imageDoc();
      final medium = TomMemoryBundleMedium();
      await bundles.save(doc, medium, now: t0);

      doc.updateContent(idText, emptyBody, label: 'Delete image');
      await bundles.save(doc, medium, now: t0.add(const Duration(minutes: 1)));
      expect(medium.files, isNot(contains('assets/${asset.id}.png')));
      expect(medium.files['.history/.assets/${asset.id}.png'], pngBytes());
      expect(
        await medium.readString('webwork.yaml'),
        isNot(contains('assets:')),
      );
      expect(doc.assets.assets, isEmpty);

      final before = Map.of(medium.files)..remove('webwork.yaml');
      await bundles.save(doc, medium, now: t0.add(const Duration(minutes: 2)));
      final after = Map.of(medium.files)..remove('webwork.yaml');
      expect(after.keys, unorderedEquals(before.keys));

      final resolved = await (await bundles.load(
        medium,
      )).assets.resolve(asset.id);
      expect(resolved, isA<TomAssetHistorical>());
      expect(
        await (resolved as TomAssetHistorical).asset.bytes(),
        pngBytes(),
      );
    });

    test('WONEQR11-10: an undo across a save brings the asset back from the '
        'history area, under the same id [1001]', () async {
      final (doc, asset) = imageDoc();
      final medium = TomMemoryBundleMedium();
      await bundles.save(doc, medium, now: t0);
      doc.updateContent(idText, emptyBody, label: 'Delete image');
      await bundles.save(doc, medium, now: t0.add(const Duration(minutes: 1)));

      doc.updateContent(idText, imageBody(asset: asset.id), label: 'Undo');
      await bundles.save(doc, medium, now: t0.add(const Duration(minutes: 2)));
      expect(medium.files['assets/${asset.id}.png'], pngBytes());
      expect(await medium.readString('webwork.yaml'), contains(asset.id));
    });

    test('WONEQR11-11: the history area is append-only — section history '
        'pruning leaves .history/.assets/ alone [1001]', () async {
      final (doc, asset) = imageDoc();
      final medium = TomMemoryBundleMedium();
      await bundles.save(doc, medium, now: t0);
      doc.updateContent(idText, emptyBody, label: 'Delete image');
      await bundles.save(
        doc,
        medium,
        now: t0.add(const Duration(minutes: 1)),
        historyDepth: 0,
      );
      expect(
        medium.files.keys.where((p) => p.startsWith('.history/$idText/')),
        isEmpty,
        reason: 'the depth applied to the section',
      );
      expect(medium.files, contains('.history/.assets/${asset.id}.png'));
    });

    test('WONEQR11-12: a KDBX save retires into the asset entry\'s history, '
        'in one snapshot, and that history is never pruned [1001]', () async {
      final kdbx = WebworkKdbxStore();
      final (doc, asset) = imageDoc();
      final file = await sealed(kdbx, doc);
      final reopened = kdbx.read(file);

      reopened.updateContent(idText, emptyBody, label: 'Delete image');
      kdbx.writeInto(reopened, file, historyDepth: 0);
      final entry = assetEntry(file);
      expect(entry.getBinary(KdbxKey(asset.id)), isNull);
      expect(
        entry.history,
        hasLength(1),
        reason: 'one snapshot for the save, and depth 0 did not prune it',
      );
      expect(
        entry.history.single.getBinary(KdbxKey(asset.id))?.value,
        pngBytes(),
      );

      final back = kdbx.read(await kdbx.load(await kdbx.saveBytes(file), key));
      expect(back.assets.assets, isEmpty);
      final resolved = await back.assets.resolve(asset.id);
      expect(resolved, isA<TomAssetHistorical>());
      expect(
        await (resolved as TomAssetHistorical).asset.bytes(),
        pngBytes(),
      );
    });

    test('WONEQR11-12b: through the document store, an undo across a KDBX save '
        'revives the asset from the entry\'s history [1001]', () async {
      final store = WebworkDocumentStore(
        backends: [TomMemoryStorage(TomMemoryRemote())],
        codecs: [
          WebworkKdbxDocumentCodec(keys: TomKdbxKeyProvider(defaultKey: key)),
        ],
      );
      final (doc, asset) = imageDoc();
      const locator = 'mem:undo.webwork.kdbx';
      await store.create(locator, doc, now: t0);
      final open = await store.open(locator);
      open.document.updateContent(idText, emptyBody, label: 'Delete image');
      await store.save(open, now: t0.add(const Duration(minutes: 1)));
      expect(open.document.assets.assets, isEmpty);

      open.document.updateContent(
        idText,
        imageBody(asset: asset.id),
        label: 'Undo',
      );
      await store.save(open, now: t0.add(const Duration(minutes: 2)));
      final reopened = await store.open(locator);
      expect(
        await reopened.document.assets.assets[asset.id]!.bytes(),
        pngBytes(),
      );
    });

    test('WONEQR11-13: an image that only links a URL is never fetched and '
        'stores nothing (D21 never-download) [1001]', () async {
      final doc = WebworkDocument(rootId: idText)
        ..attachSection(
          WebworkSection(
            id: idText,
            headline: 'Linked',
            type: WebworkSectionType.text,
            created: t0,
            content: imageBody(url: 'https://example.com/a.png'),
          ),
        );
      final medium = TomMemoryBundleMedium();
      await bundles.save(doc, medium, now: t0);
      expect(medium.files.keys.where((p) => p.startsWith('assets/')), isEmpty);
      expect(doc.assets.assets, isEmpty);
    });
  });

  group('absent is a placeholder, corrupt is an error', () {
    test('WONEQR11-14: a bundle missing an asset file still opens, and the '
        'image resolves as missing [1001]', () async {
      final (doc, asset) = imageDoc();
      final medium = TomMemoryBundleMedium();
      await bundles.save(doc, medium, now: t0);
      medium.files.remove('assets/${asset.id}.png');

      final back = await bundles.load(medium);
      expect(back.sections, contains(idText));
      back.assets.retire(asset.id); // what a store would do on finding it gone
      expect(await back.assets.resolve(asset.id), isA<TomAssetMissing>());
    });

    test('WONEQR11-15: bytes that do not hash to their id are a hard error '
        'when read — in a bundle and in a container [1001]', () async {
      final (doc, asset) = imageDoc();
      final medium = TomMemoryBundleMedium();
      await bundles.save(doc, medium, now: t0);
      medium.files['assets/${asset.id}.png'] = pngBytes(99);
      final back = await bundles.load(medium);
      await expectLater(
        back.assets.assets[asset.id]!.bytes(),
        throwsA(isA<TomAssetCorruptException>()),
      );

      final kdbx = WebworkKdbxStore();
      final file = await sealed(kdbx, imageDoc().$1);
      final entry = assetEntry(file);
      entry.removeBinary(KdbxKey(asset.id));
      entry.createBinary(
        isProtected: false,
        name: asset.id,
        bytes: pngBytes(99),
      );
      expect(
        () => kdbx.read(file),
        throwsA(isA<TomAssetCorruptException>()),
      );
    });
  });

  group('the block and the IR', () {
    List<WebworkSerializedBlock> project(Map<String, Object?> body) =>
        const WebworkRichTextCodec().project(body);

    test('WONEQR11-16: a block breaking the one-of rule projects as the '
        'placeholder carrying its raw attributes [1001]', () {
      final id = tomSha256Hex(pngBytes());
      for (final (body, problem) in [
        (imageBody(asset: id, url: 'https://e.com/a.png'), 'both'),
        (imageBody(), 'neither'),
        (imageBody(asset: id, kind: 'raster'), 'kind'),
        (imageBody(url: 'https://e.com/a.svg', kind: 'vector'), 'vector'),
        (imageBody(asset: 'short'), 'SHA-256'),
      ]) {
        final block = project(body).single;
        expect(block, isA<WebworkMarkerBlock>(), reason: problem);
        block as WebworkMarkerBlock;
        expect(block.kind, WebworkMarkerKind.invalidImage);
        expect(block.text, contains(problem));
        expect(block.text, contains('alt: diagram'), reason: 'raw kept');
      }
    });

    test('WONEQR11-17: the IR names the asset and never carries bytes; the '
        'HTML export fetches nothing [1001]', () {
      final id = tomSha256Hex(pngBytes());
      final block = project(imageBody(asset: id)).single as WebworkImageBlock;
      expect(block.assetId, id);
      expect(block.kind, WebworkAssetKind.bitmap);

      final html = const WebworkHtmlEmitter().emit([
        block,
        project(imageBody(url: 'https://example.com/a.png')).single,
      ]);
      expect(html, isNot(contains('<img')));
      expect(html, isNot(contains('src=')));
      expect(html, contains('data-asset="$id"'));
      expect(html, contains('[image: diagram]'));
    });
  });

  group('sections that move bring their bytes', () {
    test('WONEQR11-18: a merge keeps an image either side added [1001]', () {
      final (base, _) = imageDoc();
      final ours = base.clone();
      final theirs = base.clone();
      final added = theirs.assets.ingest(
        pngBytes(3),
        mime: 'image/png',
        ceiling: ceiling,
      );
      theirs.updateContent(idText, imageBody(asset: added.id), label: 'Swap');

      final merged = webworkMergeDocuments(ours, theirs, base: base).merged;
      expect(merged.assets.assets, contains(added.id));
    });

    test('WONEQR11-19: integrating a section from another document copies '
        'the asset it shows [1001]', () {
      final (library, asset) = imageDoc(seed: 5);
      final host = WebworkDocument(rootId: idOther)
        ..attachSection(
          WebworkSection(
            id: idOther,
            headline: 'Host',
            type: WebworkSectionType.container,
            created: t0,
            children: [
              WebworkChild(
                ref: WebworkRef(
                  documentLocator: 'lib.webwork',
                  sectionId: idText,
                ),
              ),
            ],
          ),
        );
      webworkIntegrateReferences(
        host: host,
        integrations: const [
          WebworkIntegration(
            sourceLocator: 'lib.webwork',
            mode: WebworkIntegrationMode.shallow,
          ),
        ],
        resolver: WebworkOpenDocuments({'lib.webwork': library}),
        hostEncrypted: false,
      );
      expect(host.sections, contains(idText));
      expect(host.assets.assets, contains(asset.id));
    });
  });
}
