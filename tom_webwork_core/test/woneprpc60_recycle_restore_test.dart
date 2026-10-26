/// woneprpc60 — restoring a recycled section entry: one index, and the case
/// where there is nothing left to restore.
///
/// woneprpb17 made a returning section reuse the entry it was recycled into
/// (§8.3 rule 3 makes an edit beat a deletion, and a second entry with the same
/// UUID is a malformed file). Two things about that fix were left open, and
/// this group closes both.
///
/// **The index.** The lookup was a linear walk of the whole container, run once
/// per section that had no live entry, so a write restoring *m* sections into a
/// container of *n* entries cost O(m × n). The entries are now indexed by UUID
/// once per `writeInto`, and only when a section actually goes missing — an
/// ordinary save has no misses and must not pay for the walk at all. Group A
/// covers the restore itself and, above all, the regression a *snapshot* index
/// invites: several sections restored from one index, while the moves that
/// restore them are changing the very groups the index was built from.
///
/// **The other kind of delete.** Webwork only ever soft-deletes, so the entry
/// has always been there to find. But a `.webwork.kdbx` is an interoperable
/// container: AuthPass, KeePass or TomPass may empty the recycle bin between
/// two of our saves, and then the entry is genuinely gone. Minting a fresh one
/// is the right answer — the history that client destroyed cannot be conjured
/// back — and group B states that outcome so a later refactor cannot quietly
/// turn it into a throw, a skip, or a duplicate UUID.
library;

import 'package:test/test.dart';
import 'package:tom_kdbx_store/testing.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';


const idRoot = 'c6000000-1111-4a5b-8c6d-000000000000';

String idAt(int i) => 'c6000000-2222-4a5b-8c6d-${i.toString().padLeft(12, '0')}';

final t0 = DateTime.utc(2026, 9, 21, 12);

Credentials get testKey =>
    Credentials(ProtectedValue.fromString('woneprpc60-key'));

/// A document holding exactly the sections named by [indexes].
WebworkDocument docWith(Iterable<int> indexes, {String body = 'base'}) {
  final ids = indexes.map(idAt).toList();
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    created: t0,
    children: [
      for (final id in ids) WebworkChild(ref: WebworkRef(sectionId: id)),
    ],
  ));
  for (final id in ids) {
    doc.attachSection(WebworkSection(
      id: id,
      headline: 'Section $id',
      type: WebworkSectionType.text,
      created: t0,
      content: {'text': '$body $id'},
    ));
  }
  return doc;
}

/// A container holding [doc], saved and reopened.
///
/// The round trip is not incidental: every entry of a freshly created,
/// never-saved container is already dirty, so `KdbxObject.modify` pushes no
/// history snapshot and a history assertion would be measuring a container no
/// user can ever have. Saving seals the seed.
Future<KdbxFile> sealed(WebworkKdbxStore store, WebworkDocument doc) async =>
    await store.load(await store.saveBytes(store.create(doc, testKey)), testKey);

/// Every entry anywhere in [file] carrying [sectionId].
List<KdbxEntry> entriesFor(KdbxFile file, String sectionId) => file
    .body.rootGroup
    .getAllEntries()
    .where((e) => tomCanonicalFromKdbxUuid(e.uuid) == sectionId)
    .toList();

String? bodyOf(KdbxEntry entry) {
  final fragment = entry.getString(WebworkKdbxStore.keyContent)?.getText();
  if (fragment == null) return null;
  return const WebworkSectionCodec().decode(fragment).content['text'] as String?;
}

void main() {
  group('A — restore is a lookup in an index built once', () {
    test(
        'WONEPRPC60-01: several sections restored in one write are all '
        'restored, not minted [0921]', () async {
      final store = WebworkKdbxStore();
      final file = await sealed(store, docWith([0, 1, 2, 3, 4]));

      // All five deleted — the recycle bin now holds every section entry.
      store.writeInto(docWith(const <int>[]), file);
      expect(file.recycleBin?.entries, hasLength(5));

      // Three of them come back in one write. The index is a snapshot taken at
      // the first miss, and each restore *moves* an entry out of the group the
      // snapshot was taken from — so this is where a naive index breaks.
      store.writeInto(docWith([1, 2, 3], body: 'restored'), file);

      for (final i in [1, 2, 3]) {
        expect(
          entriesFor(file, idAt(i)),
          hasLength(1),
          reason: 'a KDBX file with two entries sharing one UUID is malformed '
              'for every reader of the format',
        );
        expect(entriesFor(file, idAt(i)).single.parent, file.body.rootGroup);
      }
      expect(file.recycleBin?.entries, hasLength(2));
      final read = store.read(file);
      expect(read.sections.keys, containsAll([idAt(1), idAt(2), idAt(3)]));
      expect(read.sections[idAt(2)]!.content['text'], 'restored ${idAt(2)}');
    });

    test(
        'WONEPRPC60-02: a restored section keeps the history it had before the '
        'deletion [0921]', () async {
      final store = WebworkKdbxStore();
      final file = await sealed(store, docWith([0, 1]));
      store.writeInto(docWith(const <int>[]), file);
      store.writeInto(docWith([0, 1], body: 'restored'), file);

      final entry = entriesFor(file, idAt(0)).single;
      expect(
        entry.history.map(bodyOf),
        contains('base ${idAt(0)}'),
        reason: 'minting a fresh entry would sever the section at the deletion',
      );
    });

    test(
        'WONEPRPC60-03: an entry moved out of the root group by some other '
        'client is restored too, not only one in the recycle bin [0921]',
        () async {
      final store = WebworkKdbxStore();
      final file = await sealed(store, docWith([0]));

      // A foreign client filed our entry under a folder of its own. A Webwork
      // section is an entry *of the root group*, so this is not a section any
      // more however it got there — and it is recyclable by the same rule.
      final group = file.body.rootGroup;
      final folder = TomKdbxForeignClient(file)
          .fileUnder(entriesFor(file, idAt(0)).single, 'Filed');
      expect(group.entries.map((e) => tomCanonicalFromKdbxUuid(e.uuid)),
          isNot(contains(idAt(0))));

      store.writeInto(docWith([0], body: 'restored'), file);

      expect(entriesFor(file, idAt(0)), hasLength(1));
      expect(entriesFor(file, idAt(0)).single.parent, group);
      expect(folder.entries, isEmpty);
    });

    test(
        'WONEPRPC60-04: restored, minted and live sections settle in one pass '
        '[0921]', () async {
      final store = WebworkKdbxStore();
      final file = await sealed(store, docWith([0, 1, 2]));
      store.writeInto(docWith([0]), file); // 1 and 2 recycled, 0 stays live

      // 0 live, 1 restored, 7 brand new — and 2 left in the bin.
      store.writeInto(docWith([0, 1, 7], body: 'mixed'), file);

      for (final i in [0, 1, 7]) {
        expect(entriesFor(file, idAt(i)), hasLength(1));
        expect(entriesFor(file, idAt(i)).single.parent, file.body.rootGroup);
      }
      expect(
        entriesFor(file, idAt(2)).single.parent,
        file.recycleBin,
        reason: 'a section the document does not have must stay deleted',
      );
      final read = store.read(file);
      expect(read.sections.keys.toSet(),
          {idRoot, idAt(0), idAt(1), idAt(7)});
    });
  });

  group('B — the entry a foreign client destroyed', () {
    /// [file] with [sectionId]'s recycled entry purged the way emptying a
    /// recycle bin purges it: removed, and tombstoned in `DeletedObjects`.
    KdbxEntry purge(KdbxFile file, String sectionId) {
      final entry = entriesFor(file, sectionId).single;
      expect(entry.parent, file.recycleBin, reason: 'purging a live entry '
          'would be a different scenario');
      TomKdbxForeignClient(file).purge(entry);
      return entry;
    }

    test(
        'WONEPRPC60-05: a section whose recycled entry was purged restores as '
        'a NEW entry with the right UUID [0921]', () async {
      final store = WebworkKdbxStore();
      var file = await sealed(store, docWith([0, 1]));
      store.writeInto(docWith([1]), file); // 0 → recycle bin
      purge(file, idAt(0));
      // Round-tripped, so the container really is one another client handed
      // back rather than an in-memory arrangement of our own.
      file = await store.load(await store.saveBytes(file), testKey);
      expect(entriesFor(file, idAt(0)), isEmpty);

      store.writeInto(docWith([0, 1], body: 'returned'), file);

      final entries = entriesFor(file, idAt(0));
      expect(entries, hasLength(1), reason: 'one entry per UUID, always');
      expect(entries.single.parent, file.body.rootGroup);
      expect(
        store.read(file).sections[idAt(0)]!.content['text'],
        'returned ${idAt(0)}',
      );
    });

    test(
        'WONEPRPC60-06: its history legitimately starts fresh — the versions '
        'the other client destroyed are not conjured back [0921]', () async {
      final store = WebworkKdbxStore();
      var file = await sealed(store, docWith([0]));
      store.writeInto(docWith(const <int>[]), file);
      purge(file, idAt(0));
      file = await store.load(await store.saveBytes(file), testKey);

      store.writeInto(docWith([0], body: 'returned'), file);

      final entry = entriesFor(file, idAt(0)).single;
      expect(
        entry.history.map(bodyOf),
        isNot(contains('base ${idAt(0)}')),
        reason: 'the pre-deletion versions are gone from the file; a writer '
            'that appeared to restore them would be inventing them',
      );
    });

    test(
        'WONEPRPC60-07: a section that returns after the bin was emptied is '
        'no longer recorded as deleted, and the file says so after a reload '
        '[0930]', () async {
      final store = WebworkKdbxStore();
      var file = await sealed(store, docWith([0, 1]));
      store.writeInto(docWith(const <int>[]), file);
      purge(file, idAt(0));
      purge(file, idAt(1));
      file = await store.load(await store.saveBytes(file), testKey);
      expect(TomKdbxRecordStore(file).isRecordedDeleted(idAt(0)), isTrue);

      // `DeletedObjects` is how a KDBX client settles a deletion against an
      // edit when it merges two copies: an object last modified before its
      // record is removed. The entry minted here carries the section model's
      // times, and a section that came back by §8.3 rule 3 was edited on the
      // other device before this one deleted it. With the record left in
      // place a foreign merge would delete the section a second time.
      store.writeInto(docWith([0], body: 'returned'), file);
      file = await store.load(await store.saveBytes(file), testKey);

      expect(entriesFor(file, idAt(0)), hasLength(1));
      expect(TomKdbxRecordStore(file).isRecordedDeleted(idAt(0)), isFalse);
      expect(
        TomKdbxRecordStore(file).isRecordedDeleted(idAt(1)),
        isTrue,
        reason: 'a section that did not return stays recorded as deleted',
      );
    });

    test(
        'WONEPRPC60-07b: a collaboration bucket that returns is not left '
        'recorded as deleted either [0930]', () async {
      final keys = TomKdbxKeyProvider(defaultKey: testKey);
      final format = KdbxFormat();
      final file = WebworkKdbxAnnotationStore.createContainer(
        keys: keys,
        format: format,
        locator: 'mem:/notes/collaboration.webwork.kdbx',
      );
      WebworkCollaboration holding(String body) => WebworkCollaboration(
            sections: {
              idAt(0): WebworkSectionAnnotations(comments: [
                WebworkComment(
                  id: 'c',
                  created: DateTime.utc(2026),
                  author: 'alexis',
                  body: body,
                ),
              ]),
            },
          );
      WebworkKdbxAnnotationStore.writeCollaboration(file, holding('first'));
      WebworkKdbxAnnotationStore.writeCollaboration(
          file, WebworkCollaboration());
      purge(file, idAt(0));
      expect(TomKdbxRecordStore(file).isRecordedDeleted(idAt(0)), isTrue);

      WebworkKdbxAnnotationStore.writeCollaboration(file, holding('again'));

      expect(TomKdbxRecordStore(file).isRecordedDeleted(idAt(0)), isFalse);
    });

    test(
        'WONEPRPC60-08: a UUID genuinely new to the container mints one entry '
        'and throws nothing [0921]', () async {
      final store = WebworkKdbxStore();
      final file = await sealed(store, docWith([0]));

      store.writeInto(docWith([0, 9]), file);

      expect(entriesFor(file, idAt(9)), hasLength(1));
      expect(entriesFor(file, idAt(9)).single.history, isEmpty);
      expect(store.read(file).sections.containsKey(idAt(9)), isTrue);
    });
  });
}
