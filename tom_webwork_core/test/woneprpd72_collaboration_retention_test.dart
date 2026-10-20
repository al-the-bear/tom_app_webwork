/// woneprpd72 — D11 §2.1 and §2.2: how much history a collaboration file
/// keeps, in both container forms.
///
/// The plaintext sidecar copied the whole file into `.history/collaboration/`
/// on every write, and a panel writes on every annotation. Nothing bounded
/// it, in either form.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'support/annotation_ids.dart';

const idIntro = 'd7200000-0000-4a5b-8c6d-000000000002';
const historyPrefix = '${WebworkCollaborationFiles.historyDir}/';

final t0 = DateTime.utc(2026, 9, 30, 9);

WebworkComment comment(int n) => WebworkComment(
      id: cid('c$n'),
      created: t0,
      author: 'alexis',
      body: 'comment $n',
    );

void main() {
  group('WONEPRPD72 the plaintext sidecar (D11 §2.1)', () {
    late TomMemoryBundleMedium medium;
    late int tick;

    /// One session: a store loaded over the folder as it stands.
    Future<WebworkSidecarAnnotationStore> session({int? depth}) async {
      final store = WebworkSidecarAnnotationStore(
        medium: medium,
        scope: const WebworkAnnotationScope('mem:/library'),
        clock: () => t0.add(Duration(minutes: tick++)),
        historyDepth: depth ?? tomHistoryDepth,
      );
      await store.load();
      return store;
    }

    Future<List<String>> history() async => [
          for (final path in await medium.listFiles())
            if (path.startsWith(historyPrefix)) path,
        ]..sort();

    setUp(() {
      medium = TomMemoryBundleMedium();
      tick = 0;
    });

    test(
        'D72-01: a session of many writes leaves one snapshot, of the file as '
        'the session found it [0930]', () async {
      final first = await session();
      await first.addComment(idIntro, comment(0));
      await first.flush();
      await first.dispose();
      final found = await medium.readString(WebworkCollaborationFiles.yaml);
      expect(await history(), isEmpty,
          reason: 'a file that did not exist replaces nothing');

      final second = await session();
      for (var n = 1; n <= 5; n++) {
        await second.addComment(idIntro, comment(n));
        await second.flush();
      }
      await second.dispose();

      final kept = await history();
      expect(kept, hasLength(1));
      expect(await medium.readString(kept.single), found);
    });

    test(
        'D72-02: a version another writer left is kept, although this '
        'session has a snapshot already [0930]', () async {
      final seed = await session();
      await seed.addComment(idIntro, comment(0));
      await seed.flush();
      await seed.dispose();

      final mine = await session();
      await mine.addComment(idIntro, comment(1));
      await mine.flush();
      expect(await history(), hasLength(1));

      // Somebody else writes the file.
      final theirs = await session();
      await theirs.addComment(idIntro, comment(2));
      await theirs.flush();
      await theirs.dispose();
      final foreign = await medium.readString(WebworkCollaborationFiles.yaml);
      final before = (await history()).toSet();

      await mine.addComment(idIntro, comment(3));
      await mine.flush();
      await mine.dispose();

      final added = (await history()).toSet().difference(before);
      expect(added, hasLength(1));
      expect(await medium.readString(added.single), foreign);
      // And nothing was lost to the merge.
      final merged = const WebworkCollaborationCodec()
          .decode(await medium.readString(WebworkCollaborationFiles.yaml));
      expect(
        merged.sections[idIntro]!.comments.map((c) => c.id),
        containsAll([for (final n in [0, 1, 2, 3]) cid('c$n')]),
      );
    });

    test(
        'D72-03: the newest N snapshots are kept, and N is the document '
        'history\'s [0930]', () async {
      expect(tomHistoryDepth, 20);
      for (var n = 0; n < 26; n++) {
        final store = await session();
        await store.addComment(idIntro, comment(n));
        await store.flush();
        await store.dispose();
      }
      // 26 sessions replaced the file 25 times.
      final kept = await history();
      expect(kept, hasLength(tomHistoryDepth));

      // The newest: the last snapshot is the file as the last session found
      // it, which holds every comment but the last.
      final newest = const WebworkCollaborationCodec()
          .decode(await medium.readString(kept.last));
      expect(newest.sections[idIntro]!.comments, hasLength(25));
      final oldest = const WebworkCollaborationCodec()
          .decode(await medium.readString(kept.first));
      expect(oldest.sections[idIntro]!.comments, hasLength(6));
    });

    test(
        'D72-04: a retirement snapshot is named as one and is never removed '
        '[0930]', () async {
      final store = await session(depth: 2);
      await store.addComment(idIntro, comment(0));
      await store.flush();
      final retiredContent =
          await medium.readString(WebworkCollaborationFiles.yaml);
      // ignore: invalid_use_of_protected_member
      await store.retireSource();
      await store.dispose();

      final retired = (await history()).single;
      expect(retired, endsWith('.retired.webwork.yaml'));
      expect(await medium.exists(WebworkCollaborationFiles.yaml), isFalse);

      // The folder comes back to the sidecar and is used for a long time. A
      // snapshot of the other container form sits there too.
      await medium.writeString(
          '${historyPrefix}20200101T000000000.retired.webwork.kdbx', 'bytes');
      for (var n = 0; n < 8; n++) {
        final later = await session(depth: 2);
        await later.addComment(idIntro, comment(100 + n));
        await later.flush();
        await later.dispose();
      }

      final kept = await history();
      expect(kept, contains(retired));
      expect(await medium.readString(retired), retiredContent);
      expect(kept,
          contains('${historyPrefix}20200101T000000000.retired.webwork.kdbx'));
      expect(
        kept.where((path) => !path.contains('.retired.')),
        hasLength(2),
      );
    });

    test('D72-05: a negative depth keeps everything [0930]', () async {
      for (var n = 0; n < 5; n++) {
        final store = await session(depth: -1);
        await store.addComment(idIntro, comment(n));
        await store.flush();
        await store.dispose();
      }
      expect(await history(), hasLength(4));
    });
  });

  group('WONEPRPD72 the encrypted container (D11 §2.2)', () {
    late Directory root;
    late String folder;
    const storage = TomLocalFileSystemStorage();
    final format = KdbxFormat();
    final keys = TomKdbxKeyProvider(
      defaultKey: Credentials(ProtectedValue.fromString('c')),
    );

    WebworkKdbxAnnotationStore store({DateTime Function()? clock}) =>
        WebworkKdbxAnnotationStore(
          storage: storage,
          scope: WebworkAnnotationScope(folder),
          keys: keys,
          format: format,
          clock: clock,
        );

    Future<KdbxFile> container() async {
      final locator = '$folder/${WebworkCollaborationFiles.kdbx}';
      return WebworkKdbxAnnotationStore.openContainer(
        keys: keys,
        format: format,
        locator: locator,
        bytes: await storage.readBytes(locator),
      );
    }

    setUp(() {
      root = Directory.systemTemp.createTempSync('woneprpd72');
      folder = (Directory('${root.path}/notes')..createSync()).path;
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    test(
        'D72-06: a bucket keeps its newest N versions, and the oldest are '
        'the ones that go [0930]', () async {
      final writer = store();
      await writer.load();
      for (var n = 0; n < 26; n++) {
        await writer.addComment(idIntro, comment(n));
        await writer.flush();
      }
      await writer.dispose();

      final entry = (await container())
          .body
          .rootGroup
          .entries
          .singleWhere(WebworkKdbxAnnotationStore.isBucketEntry);
      expect(entry.history, hasLength(tomHistoryDepth));

      int comments(KdbxEntry version) => const WebworkCollaborationCodec()
          .decodeBucket(version
              .getString(WebworkKdbxAnnotationStore.keyContent)!
              .getText()!)
          .comments
          .length;
      expect(comments(entry), 26);
      // The newest kept version is the one before the last write.
      expect(comments(entry.history.last), 25);
      expect(comments(entry.history.first), 6);
    });

    test(
        'D72-07: a recycled bucket is bounded too [0930]', () async {
      final file = WebworkKdbxAnnotationStore.createContainer(
        keys: keys,
        format: format,
        locator: '$folder/${WebworkCollaborationFiles.kdbx}',
      );
      final state = WebworkCollaboration();
      for (var n = 0; n < 8; n++) {
        (state.sections[idIntro] ??= WebworkSectionAnnotations())
            .comments
            .add(comment(n));
        WebworkKdbxAnnotationStore.writeCollaboration(file, state,
            historyDepth: -1);
        await file.save();
      }
      final entry = file.body.rootGroup.entries
          .singleWhere(WebworkKdbxAnnotationStore.isBucketEntry);
      expect(entry.history.length, greaterThan(3));

      // The bucket goes, and the next write bounds what it left.
      WebworkKdbxAnnotationStore.writeCollaboration(
          file, WebworkCollaboration(),
          historyDepth: 3);
      final recycled = file.body.rootGroup
          .getAllEntries()
          .singleWhere(WebworkKdbxAnnotationStore.isBucketEntry);
      expect(file.body.rootGroup.entries
          .where(WebworkKdbxAnnotationStore.isBucketEntry), isEmpty);
      expect(recycled.history, hasLength(3));
    });

    test(
        'D72-08: a retirement snapshot is named as one, and holds the bytes '
        '[0930]', () async {
      final writer = store(clock: () => t0);
      await writer.load();
      await writer.addComment(idIntro, comment(0));
      await writer.flush();
      final bytes = await storage
          .readBytes('$folder/${WebworkCollaborationFiles.kdbx}');
      // ignore: invalid_use_of_protected_member
      await writer.retireSource();
      await writer.dispose();

      final stamp = tomHistoryStamp(t0);
      final snapshot = File(
          '$folder/${WebworkCollaborationFiles.historyDir}/'
          '$stamp.retired.webwork.kdbx');
      expect(snapshot.existsSync(), isTrue);
      expect(snapshot.readAsBytesSync(), bytes);
    });
  });
}
