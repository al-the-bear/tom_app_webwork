/// woneprpd79 — an annotation written into a synced folder survives the
/// process, before any push has carried it (D11 §7.4).
///
/// While a sync unit owns a folder's collaboration container the store
/// writes nothing, so a mutation was in memory until the unit's next push. A
/// process that ended in between lost it. For a local folder that was a
/// property the folder had had: the file used to be written when `flush`
/// returned.
///
/// Both container forms, over a real directory, which is what makes the
/// store's own read and the unit's container the same file.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'support/annotation_ids.dart';

const idIntro = 'd7900000-0000-4a5b-8c6d-000000000002';
const idTasks = 'd7900000-0000-4a5b-8c6d-000000000003';
const storage = TomLocalFileSystemStorage();

final t0 = DateTime.utc(2026, 9, 30, 9);

WebworkComment comment(String id, String body, {DateTime? updated}) =>
    WebworkComment(
      id: cid(id),
      created: t0,
      updated: updated,
      author: 'alexis',
      body: body,
    );

/// One process: a store over the folder, and the unit that owns its
/// container.
class Session {
  Session(this.store, this.unit);

  final WebworkAnnotationStoreBase store;
  final WebworkCollaborationSyncUnit unit;

  /// What the loop does on a tick, for this unit.
  Future<void> cycle() async {
    final remote = await unit.storage.headOf(unit.locator);
    if (remote != null && remote != unit.head) await unit.pull(remote);
    if (unit.hasLocalChanges) await unit.push();
  }

  /// The process ends. Nothing is flushed and nothing is pushed.
  Future<void> kill() async {
    await unit.dispose();
    await store.dispose();
  }
}

void main() {
  late Directory root;
  late String folder;
  late TomMemoryBundleMedium device;
  final keys = TomKdbxKeyProvider(
    defaultKey: Credentials(ProtectedValue.fromString('c')),
  );

  WebworkAnnotationScope scope() => WebworkAnnotationScope(folder);

  WebworkAnnotationJournal journal() => WebworkMediumAnnotationJournal(
        medium: device,
        path: WebworkMediumAnnotationJournal.pathFor(
          scope(),
          queue: WebworkAnnotationQueue.unpushed,
        ),
      );

  Future<Session> start(WebworkCollaborationForm form) async {
    final WebworkAnnotationStoreBase store = switch (form) {
      WebworkCollaborationForm.yaml => WebworkSidecarAnnotationStore(
          medium: TomDirectoryBundleMedium(Directory(folder)),
          scope: scope(),
          pendingJournal: journal(),
        ),
      WebworkCollaborationForm.kdbx => WebworkKdbxAnnotationStore(
          storage: storage,
          scope: scope(),
          keys: keys,
          pendingJournal: journal(),
        ),
    };
    await store.load();
    final unit = WebworkCollaborationSyncUnit(
      annotations: store,
      storage: storage,
      folder: folder,
      container: switch (form) {
        WebworkCollaborationForm.yaml =>
          const WebworkYamlCollaborationContainerCodec(),
        WebworkCollaborationForm.kdbx =>
          WebworkKdbxCollaborationContainerCodec.forFolder(
            keys: keys,
            folder: folder,
          ),
      },
    );
    return Session(store, unit);
  }

  /// What the folder's container holds, read by a process of its own.
  Future<WebworkSectionAnnotations> stored(
    WebworkCollaborationForm form,
    String sectionId,
  ) async {
    final WebworkAnnotationStoreBase reader = switch (form) {
      WebworkCollaborationForm.yaml => WebworkSidecarAnnotationStore(
          medium: TomDirectoryBundleMedium(Directory(folder)),
          scope: scope(),
        ),
      WebworkCollaborationForm.kdbx => WebworkKdbxAnnotationStore(
          storage: storage,
          scope: scope(),
          keys: keys,
        ),
    };
    await reader.load();
    final bucket = reader.annotationsFor(sectionId);
    await reader.dispose();
    return bucket;
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('woneprpd79');
    folder = (Directory('${root.path}/notes')..createSync()).path;
    device = TomMemoryBundleMedium();
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  for (final form in WebworkCollaborationForm.values) {
    group('WONEPRPD79 ${form.name}', () {
      test(
          'D79-1: a comment written and never pushed is there after the '
          'process ended, and the next cycle carries it [0930]', () async {
        final first = await start(form);
        await first.store.addComment(idIntro, comment('c1', 'before the tick'));
        await first.store.flush();
        expect((await stored(form, idIntro)).comments, isEmpty,
            reason: 'the unit owns the container, so the flush wrote nothing');
        expect(await journal().pending(), hasLength(1));
        await first.kill();

        final second = await start(form);
        expect(
          second.store.annotationsFor(idIntro).comments.single.body,
          'before the tick',
        );
        expect(second.unit.hasLocalChanges, isTrue);

        await second.cycle();

        expect((await stored(form, idIntro)).comments.single.id, cid('c1'));
        expect(await journal().pending(), isEmpty,
            reason: 'the bytes that carried it have landed');
        await second.kill();
      });

      test(
          'D79-2: an edit and a removal are replayed as what they were '
          '[0930]', () async {
        final seed = await start(form);
        await seed.store.addComment(idIntro, comment('keep', 'first wording'));
        await seed.store.addComment(idIntro, comment('drop', 'to be removed'));
        await seed.cycle();
        await seed.kill();

        final first = await start(form);
        await first.cycle();
        await first.store.updateComment(
          idIntro,
          comment('keep', 'second wording', updated: t0.add(const Duration(hours: 1))),
        );
        await first.store.removeComment(idIntro, cid('drop'));
        await first.kill();

        final second = await start(form);
        await second.cycle();
        await second.kill();

        final comments = (await stored(form, idIntro)).comments;
        expect(comments.map((c) => c.id), [cid('keep')]);
        expect(comments.single.body, 'second wording');
      });

      test(
          'D79-3: a replay goes through what somebody else wrote meanwhile '
          '[0930]', () async {
        final seed = await start(form);
        await seed.store.addComment(idIntro, comment('c0', 'already there'));
        await seed.cycle();
        await seed.kill();

        final mine = await start(form);
        await mine.cycle();
        await mine.store.addComment(idIntro, comment('mine', 'written here'));
        await mine.kill();

        // Another device writes to the folder while this one is not running.
        // Its queue is its own.
        final here = device;
        device = TomMemoryBundleMedium();
        final other = await start(form);
        await other.cycle();
        await other.store
            .addComment(idIntro, comment('theirs', 'written there'));
        await other.cycle();
        await other.kill();
        device = here;

        final again = await start(form);
        await again.cycle();
        await again.kill();

        expect(
          (await stored(form, idIntro)).comments.map((c) => c.id).toSet(),
          {cid('c0'), cid('mine'), cid('theirs')},
        );
        expect(await journal().pending(), isEmpty);
      });

      test(
          'D79-4: a mutation made after a push began stays journalled '
          '[0930]', () async {
        final session = await start(form);
        await session.store.addComment(idIntro, comment('c1', 'in the bytes'));
        final carried = await session.store.journalledKeys();
        await session.store.addComment(idIntro, comment('c2', 'too late'));

        await session.store.completeJournalled(carried);

        final left = await journal().pending();
        expect(left.map((e) => e.id), [cid('c2')]);
        await session.kill();
      });

      test(
          'D79-5: a store that writes its own container journals nothing '
          '[0930]', () async {
        final WebworkAnnotationStoreBase store = switch (form) {
          WebworkCollaborationForm.yaml => WebworkSidecarAnnotationStore(
              medium: TomDirectoryBundleMedium(Directory(folder)),
              scope: scope(),
              pendingJournal: journal(),
            ),
          WebworkCollaborationForm.kdbx => WebworkKdbxAnnotationStore(
              storage: storage,
              scope: scope(),
              keys: keys,
              pendingJournal: journal(),
            ),
        };
        await store.load();
        await store.addComment(idIntro, comment('c1', 'written to the file'));
        await store.flush();
        await store.dispose();

        expect(await journal().pending(), isEmpty);
        expect((await stored(form, idIntro)).comments.single.id, cid('c1'));
      });

      test(
          'D79-6: what was journalled under a unit is written by a store '
          'that then owns its container, and the queue empties [0930]',
          () async {
        final first = await start(form);
        await first.store.addComment(idIntro, comment('c1', 'journalled'));
        await first.kill();

        // The next process has no sync loop.
        final WebworkAnnotationStoreBase alone = switch (form) {
          WebworkCollaborationForm.yaml => WebworkSidecarAnnotationStore(
              medium: TomDirectoryBundleMedium(Directory(folder)),
              scope: scope(),
              pendingJournal: journal(),
            ),
          WebworkCollaborationForm.kdbx => WebworkKdbxAnnotationStore(
              storage: storage,
              scope: scope(),
              keys: keys,
              pendingJournal: journal(),
            ),
        };
        await alone.load();
        expect(alone.hasPendingWrites, isTrue);
        await alone.flush();
        await alone.dispose();

        expect((await stored(form, idIntro)).comments.single.id, cid('c1'));
        expect(await journal().pending(), isEmpty);
      });
    });
  }
}
