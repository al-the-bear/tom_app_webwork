/// woneqr24 — the D2 §8.3 refusals that protect a container from being
/// misread or overwritten.
///
/// - A container in a newer **major** `formatVersion` is refused on load, in
///   both serializations, with a message naming both versions and the
///   container (format spec §10); a newer minor loads; every save writes
///   [WebworkDocument.currentFormatVersion]; a save over a newer-major
///   container is refused rather than overwriting it.
/// - `webworkMergeDocuments` refuses inputs that are not copies of one document
///   (§8.3 rule 4) before comparing a single section, and the two callers —
///   the store's save-time merge and the sync unit's pull — pass the refusal
///   on rather than crashing or swallowing it.
/// - Two sections that map to one bundle file name (§5.2) fail the save before
///   anything is written.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_core_storage/testing.dart';

const idRoot = '24000000-0000-4000-8000-000000000001';
const idText = '24000000-0000-4000-8000-000000000002';
const idOtherRoot = '24ffffff-0000-4000-8000-000000000001';

/// Shares its first eight hex digits with [idText].
const idTextTwin = '24000000-0000-4000-8000-0000000000ff';

const locator = 'mem:/woneqr24/notes.webwork';
final t0 = DateTime.utc(2026, 10, 2, 9);

Credentials get key => Credentials(ProtectedValue.fromString('woneqr24-key'));

WebworkDocument doc({String rootId = idRoot, String text = 'hello'}) =>
    WebworkDocument(rootId: rootId)
      ..attachSection(
        WebworkSection(
          id: rootId,
          headline: 'Notes',
          type: WebworkSectionType.container,
          created: t0,
          modified: t0,
          children: [WebworkChild(ref: WebworkRef(sectionId: idText))],
        ),
      )
      ..attachSection(
        WebworkSection(
          id: idText,
          headline: 'Intro',
          type: WebworkSectionType.text,
          created: t0,
          modified: t0,
          content: {'text': text},
        ),
      );

/// A bundle whose manifest declares [version].
Future<TomMemoryBundleMedium> bundleStamped(String version) async {
  final medium = TomMemoryBundleMedium();
  await const WebworkBundleStore().save(doc(), medium, now: t0);
  final manifest = await medium.readString(WebworkBundleStore.manifestFileName);
  final stamped = manifest.replaceFirst(
    RegExp(r'formatVersion: .*'),
    "formatVersion: '$version'",
  );
  expect(stamped, isNot(manifest), reason: 'the stamp must have been replaced');
  await medium.writeString(WebworkBundleStore.manifestFileName, stamped);
  return medium;
}

/// A KDBX container whose meta declares [version].
Future<KdbxFile> kdbxStamped(String version) async {
  final store = WebworkKdbxStore();
  final file = store.create(doc(), key);
  file.body.meta.customData[WebworkKdbxStore.keyFormatVersion] = version;
  return store.load(await store.saveBytes(file), key);
}

Future<String> manifestVersion(TomBundleMedium medium) async {
  final manifest = await medium.readString(WebworkBundleStore.manifestFileName);
  return RegExp(r'formatVersion: (.*)').firstMatch(manifest)!.group(1)!;
}

/// A codec that fails the moment a merge compares a section.
class _NoCompareCodec extends WebworkSectionCodec {
  const _NoCompareCodec();

  @override
  Map<String, Object?> toMap(WebworkSection section) =>
      throw StateError('the merge compared a section');
}

Matcher refusesVersion(String found) => isA<WebworkVersionException>()
    .having((e) => e.found, 'found', found)
    .having((e) => e.supported, 'supported', '1.0')
    .having(
      (e) => e.message,
      'message',
      allOf(contains(found), contains('1.0'), contains(locator)),
    );

void main() {
  group('woneqr24 format version (§10)', () {
    test('WONEQR24-R1: a bundle stamped 2.0 is refused naming both versions '
        'and the container [1002]', () async {
      final medium = await bundleStamped('2.0');
      await expectLater(
        const WebworkBundleStore().load(medium, locator: locator),
        throwsA(refusesVersion('2.0')),
      );
    });

    test('WONEQR24-R2: a KDBX container stamped 2.0 is refused naming both '
        'versions and the container [1002]', () async {
      final file = await kdbxStamped('2.0');
      expect(
        () => WebworkKdbxStore().read(file, locator: locator),
        throwsA(refusesVersion('2.0')),
      );
    });

    test('WONEQR24-R3: a newer minor (1.9) loads in both serializations '
        '[1002]', () async {
      final fromBundle = await const WebworkBundleStore().load(
        await bundleStamped('1.9'),
        locator: locator,
      );
      expect(fromBundle.formatVersion, '1.9');
      expect(fromBundle.sections[idText]!.content['text'], 'hello');

      final fromKdbx = WebworkKdbxStore().read(
        await kdbxStamped('1.9'),
        locator: locator,
      );
      expect(fromKdbx.formatVersion, '1.9');
      expect(fromKdbx.sections[idText]!.content['text'], 'hello');
    });

    test('WONEQR24-R4: a save writes the current version, not the loaded '
        'one, in both serializations [1002]', () async {
      const bundles = WebworkBundleStore();
      final medium = await bundleStamped('1.9');
      final loaded = await bundles.load(medium);
      await bundles.save(loaded, medium, now: t0.add(const Duration(hours: 1)));
      expect(await manifestVersion(medium), contains('1.0'));
      expect(loaded.formatVersion, WebworkDocument.currentFormatVersion);

      final kdbx = WebworkKdbxStore();
      final file = await kdbxStamped('1.9');
      final fromKdbx = kdbx.read(file);
      kdbx.writeInto(fromKdbx, file);
      expect(
        file.body.meta.customData[WebworkKdbxStore.keyFormatVersion],
        WebworkDocument.currentFormatVersion,
      );
      expect(fromKdbx.formatVersion, WebworkDocument.currentFormatVersion);
    });

    test('WONEQR24-R5: a save over a newer-major container is refused and '
        'leaves it as it was [1002]', () async {
      final medium = await bundleStamped('2.0');
      final before = {
        for (final f in await medium.listFiles()) f: await medium.readString(f),
      };
      await expectLater(
        const WebworkBundleStore().save(
          doc(text: 'mine'),
          medium,
          locator: locator,
        ),
        throwsA(refusesVersion('2.0')),
      );
      expect({
        for (final f in await medium.listFiles()) f: await medium.readString(f),
      }, before);

      final file = await kdbxStamped('2.0');
      expect(
        () => WebworkKdbxStore().writeInto(
          doc(text: 'mine'),
          file,
          locator: locator,
        ),
        throwsA(refusesVersion('2.0')),
      );
      expect(
        file.body.meta.customData[WebworkKdbxStore.keyFormatVersion],
        '2.0',
      );
    });

    test('WONEQR24-R6: an unreadable version is a format error, not a guess '
        '[1002]', () async {
      expect(
        () => WebworkFormatVersion.parse('two', location: locator),
        throwsA(isA<WebworkFormatException>()),
      );
      expect(WebworkFormatVersion.parse('1').minor, 0);
      expect(WebworkFormatVersion.parse('1.12').minor, 12);
    });

    test('WONEQR24-R7: the open-failure sentence is the refusal itself '
        '[1002]', () async {
      final medium = await bundleStamped('2.0');
      Object? error;
      try {
        await const WebworkBundleStore().load(medium, locator: locator);
      } catch (e) {
        error = e;
      }
      final notice = webworkStorageFailureNotice(
        step: WebworkStorageStep.open,
        locator: locator,
        error: error!,
      );
      expect(notice.message, (error as WebworkVersionException).message);
      expect(webworkStorageFailureIsRetryable(error), isFalse);
    });
  });

  group('woneqr24 merge refusal (§8.3 rule 4)', () {
    test('WONEQR24-R8: two documents with different roots are refused before '
        'any section is compared [1002]', () {
      expect(
        () => webworkMergeDocuments(
          doc(),
          doc(rootId: idOtherRoot),
          base: doc(),
          codec: const _NoCompareCodec(),
          locator: locator,
        ),
        throwsA(
          isA<TomMergeRefusedException>().having(
            (e) => e.message,
            'message',
            allOf(contains(idRoot), contains(idOtherRoot), contains(locator)),
          ),
        ),
      );
    });

    test('WONEQR24-R9: different majors are refused; different minors merge '
        '[1002]', () {
      final newer = doc()..formatVersion = '2.0';
      expect(
        () => webworkMergeDocuments(
          doc(),
          newer,
          base: doc(),
          codec: const _NoCompareCodec(),
        ),
        throwsA(
          isA<TomMergeRefusedException>().having(
            (e) => e.message,
            'message',
            allOf(contains('1.0'), contains('2.0')),
          ),
        ),
      );
      final minor = doc(text: 'theirs')..formatVersion = '1.9';
      final merged = webworkMergeDocuments(doc(), minor, base: doc()).merged;
      expect(merged.sections[idText]!.content['text'], 'theirs');
    });

    test('WONEQR24-R10: a save whose re-merge meets another document fails '
        'with the refusal and writes nothing [1002]', () async {
      final remote = TomMemoryRemote();
      final storage = TomMemoryStorage(remote);
      final store = WebworkDocumentStore(backends: [storage]);
      addTearDown(store.close);
      await store.create(locator, doc(rootId: idOtherRoot), now: t0);
      final head = remote.headOf(locator);

      // A create over a container that is already there loses the CAS and
      // re-merges — against a document with another root.
      await expectLater(
        store.create(locator, doc(), now: t0),
        throwsA(isA<TomMergeRefusedException>()),
      );
      expect(remote.headOf(locator), head);
    });

    test('WONEQR24-R11: a pull that meets another document is the cycle\'s '
        'error, and the working copy is untouched [1002]', () async {
      final remote = TomMemoryRemote();
      final storage = TomMemoryStorage(remote);
      final store = WebworkDocumentStore(backends: [storage]);
      final open = WebworkOpenDocument(locator: locator, document: doc());
      await store.save(open, now: t0);
      final engine = TomSyncEngine(
        unit: WebworkDocumentSyncUnit(store: store, open: open),
        journal: TomMemoryCommitJournal(),
      );
      addTearDown(() async {
        await engine.dispose();
        store.close();
      });

      // Another device replaces the container with a different document.
      final change = await const WebworkBundleDocumentCodec().serialize(
        storage,
        locator,
        doc(rootId: idOtherRoot, text: 'stranger'),
      );
      await storage.commit(
        locator,
        change.changeset,
        expectedHead: remote.headOf(locator),
      );
      final before = open.document;

      final status = await engine.syncNow();

      expect(status.lastError, isA<TomMergeRefusedException>());
      expect(open.document, same(before));
      expect(open.document.sections[idText]!.content['text'], 'hello');
    });
  });

  group('woneqr24 file-name collision (§5.2)', () {
    test('WONEQR24-R12: two sections with one file name fail the save naming '
        'both ids, before anything is written [1002]', () async {
      expect(
        webworkSectionFileName(idText, 'Intro'),
        webworkSectionFileName(idTextTwin, 'Intro'),
      );
      final colliding = doc()
        ..attachSection(
          WebworkSection(
            id: idTextTwin,
            headline: 'Intro',
            type: WebworkSectionType.text,
            created: t0,
            modified: t0,
            content: {'text': 'twin'},
          ),
        );
      final medium = TomMemoryBundleMedium();

      await expectLater(
        const WebworkBundleStore().save(colliding, medium, locator: locator),
        throwsA(
          isA<WebworkNameCollisionException>()
              .having(
                (e) => e.fileName,
                'fileName',
                webworkSectionFileName(idText, 'Intro'),
              )
              .having((e) => {e.firstSectionId, e.secondSectionId}, 'ids', {
                idText,
                idTextTwin,
              })
              .having((e) => e.message, 'message', contains(locator)),
        ),
      );
      expect(await medium.listFiles(), isEmpty);
    });

    test('WONEQR24-R13: the same short id under different headlines is not a '
        'collision [1002]', () async {
      final distinct = doc()
        ..attachSection(
          WebworkSection(
            id: idTextTwin,
            headline: 'Outro',
            type: WebworkSectionType.text,
            created: t0,
            modified: t0,
            content: {'text': 'twin'},
          ),
        );
      final medium = TomMemoryBundleMedium();
      await const WebworkBundleStore().save(distinct, medium);
      final back = await const WebworkBundleStore().load(medium);
      expect(back.sections[idTextTwin]!.content['text'], 'twin');
      expect(back.sections[idText]!.content['text'], 'hello');
    });
  });
}
