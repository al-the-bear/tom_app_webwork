/// woneprpb40 — D11 §9 criterion 17: which paths own a `.history/collaboration/`
/// snapshot, and which deliberately do not.
///
/// §2.1 used to read as though the whole-file snapshot were unconditional. It is
/// not, and until the woneprpb40 amendment the qualification lived only in a
/// class comment on [WebworkCollaborationSyncUnit] — which is exactly the defect
/// the amendment closes. A criterion with no test behind it is the same defect
/// wearing a different hat, so this suite is the criterion's evidence.
///
/// Three claims, one per test:
///
/// - **The medium-backed store snapshots replacements, not saves.** A flush
///   whose encoded content is byte-identical to the file already there writes no
///   snapshot, so a folder does not accumulate copies of a file nobody changed.
/// - **The sync push snapshots nothing.** Its container is versioned by the
///   backend it syncs to, and a snapshot per cycle would push a growing pile of
///   whole-file copies *into the container being pushed*. The observable is that
///   every changeset the push commits is single-file at
///   [TomChangeset.containerPath] — no `.history/` member can hide inside a
///   commit that writes exactly one path.
/// - **Nothing is lost by that.** A merge on the sync path carries its losing
///   item on [WebworkAnnotationConflict.loser], which is a slot at the
///   granularity of the thing that lost, where a whole-file snapshot is not.
///
/// The other half of the asymmetry — a *document* sync push **does** fold its
/// loser into `.history/<uuid>/`, because a document's history is per-section —
/// is `WONEPRP10-16`. The two units differ in the granularity of their history,
/// not in their attitude to losing data, and reading the two suites together is
/// what shows that.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'support/memory_annotation_store.dart';
import 'package:tom_core_storage/testing.dart';
import 'support/annotation_ids.dart';

const idIntro = 'd10f4c72-0000-4a5b-8c6d-000000000002';
const idTasks = 'd10f4c72-0000-4a5b-8c6d-000000000003';

const folder = 'mem:/library';
const sidecarLocator = 'mem:/library/collaboration.webwork.yaml';
const historyPrefix = '${WebworkCollaborationFiles.historyDir}/';

final t0 = DateTime.utc(2026, 9, 6, 9);
DateTime at(int minutes) => t0.add(Duration(minutes: minutes));

Future<void> settle() => pumpEventQueue();

WebworkComment comment(String id, String body, {DateTime? updated}) =>
    WebworkComment(
      id: cid(id),
      created: t0,
      updated: updated,
      author: 'alexis',
      body: body,
    );

/// The sidecar container as another device left it — the same shape
/// [WebworkCollaborationSyncUnit] commits, so the merge it provokes is real.
Future<void> otherDeviceAnnotates(
  TomMemoryRemote remote,
  void Function(WebworkCollaboration) change,
) async {
  const codec = WebworkCollaborationCodec();
  final storage = TomMemoryStorage(remote);
  final existing =
      remote.textSnapshot(sidecarLocator)[TomChangeset.containerPath];
  final state =
      existing == null ? WebworkCollaboration() : codec.decode(existing);
  change(state);
  await storage.commit(
    sidecarLocator,
    TomChangeset.singleFile(
      Uint8List.fromList(utf8.encode(codec.encode(state))),
    ),
    expectedHead: remote.headOf(sidecarLocator),
    message: 'webwork: save annotations',
  );
}

void main() {
  // ── The medium-backed path: history records replacements ──────────────────

  group('woneprpb40 medium-backed sidecar history', () {
    late TomMemoryBundleMedium medium;
    late WebworkSidecarAnnotationStore store;
    var tick = 0;

    setUp(() async {
      medium = TomMemoryBundleMedium();
      tick = 0;
      store = WebworkSidecarAnnotationStore(
        medium: medium,
        scope: const WebworkAnnotationScope(folder),
        // Distinct stamps, so a second snapshot cannot be mistaken for the
        // first one being overwritten.
        clock: () => at(tick++),
      );
      await store.load();
    });

    tearDown(() => store.dispose());

    test('WONEPRPB40-1: a save whose encoded content is unchanged writes no '
        'snapshot [0906]', () async {
      // First flush: there is nothing on disk to replace, so nothing to retain.
      await store.addComment(idIntro, comment('c1', 'first note'));
      await store.flush();
      expect(await medium.exists(WebworkCollaborationFiles.yaml), isTrue);
      expect(await store.historyFiles(), isEmpty,
          reason: 'a first write replaces nothing');

      // Second flush: the file genuinely changes, so the old one is retained.
      await store.addComment(idIntro, comment('c2', 'second note'));
      await store.flush();
      expect(await store.historyFiles(), hasLength(1));

      // Third flush: dirty, but the encoded content lands identical. History
      // records replacements, not saves — otherwise the pile would grow with
      // flushes rather than with edits.
      await store.addComment(idTasks, comment('c3', 'transient'));
      await store.removeComment(idTasks, cid('c3'));
      expect(store.hasPendingWrites, isTrue,
          reason: 'the flush under test must actually run');
      await store.flush();

      expect(await store.historyFiles(), hasLength(1),
          reason: 'an unchanged save is not a replacement');
    });

    test('WONEPRPB40-2: §5 retirement snapshots on the medium-backed path, '
        'because retirement is not a save [0906]', () async {
      await store.addComment(idIntro, comment('c1', 'first note'));
      await store.flush();
      expect(await store.historyFiles(), isEmpty);

      await store.retire();

      expect(await medium.exists(WebworkCollaborationFiles.yaml), isFalse,
          reason: '§4.1 discovery asks whether the file exists');
      final retained = await store.historyFiles();
      expect(retained, hasLength(1));
      expect(retained.single, startsWith(historyPrefix));
      expect(await medium.readString(retained.single), contains('first note'),
          reason: 'the retired content is recoverable by reading a file');
    });
  });

  // ── The sync path: the backend is the history ─────────────────────────────

  group('woneprpb40 synced sidecar writes no history', () {
    late TomMemoryRemote remote;
    late TomMemoryStorage storage;
    late InMemoryAnnotationStore annotations;
    late WebworkCollaborationSyncUnit unit;
    late TomSyncEngine engine;

    setUp(() async {
      remote = TomMemoryRemote();
      storage = TomMemoryStorage(remote);
      annotations = InMemoryAnnotationStore(
        const WebworkAnnotationScope(folder),
      );
      await annotations.load();
      unit = WebworkCollaborationSyncUnit(
        annotations: annotations,
        storage: storage,
        folder: folder,
      );
      engine = TomSyncEngine(
        unit: unit,
        journal: TomMemoryCommitJournal(),
      );
    });

    tearDown(() async {
      await engine.dispose();
      await annotations.dispose();
    });

    /// Every path the push has written anywhere on the remote.
    Iterable<String> writtenPaths() =>
        remote.changesets.expand((c) => c.writes.keys);

    test('WONEPRPB40-3: repeated push cycles write only the container, never a '
        '.history/ member [0906]', () async {
      for (var n = 1; n <= 3; n++) {
        await annotations.addComment(idIntro, comment('c$n', 'note $n'));
        await settle();
        final status = await engine.syncNow();
        expect(status.state, TomSyncState.clean);
      }

      expect(remote.changesets, hasLength(3),
          reason: 'one cycle with local work is one commit');
      expect(remote.changesets.every((c) => c.isSingleFile), isTrue,
          reason: 'a single-file changeset has no room for a snapshot');
      expect(writtenPaths(), everyElement(TomChangeset.containerPath));
      expect(remote.snapshot(sidecarLocator).keys,
          [TomChangeset.containerPath]);
      expect(writtenPaths().where((p) => p.startsWith(historyPrefix)), isEmpty,
          reason: 'the backend versions the container; a second copy of it '
              'would grow with cycles rather than with edits');
    });

    test('WONEPRPB40-4: a merge on the sync path retains its loser on the '
        'conflict record instead of in .history/ [0906]', () async {
      await annotations.addComment(idIntro, comment('c1', 'original'));
      await settle();
      await engine.syncNow();

      await otherDeviceAnnotates(remote, (state) {
        state.bucketFor(idIntro).comments
          ..clear()
          ..add(comment('c1', 'their edit', updated: at(9)));
      });
      await annotations.updateComment(
        idIntro,
        comment('c1', 'our edit', updated: at(10)),
      );
      await settle();

      final status = await engine.syncNow();

      expect(status.state, TomSyncState.conflicted);
      final conflict = status.conflicts.single as WebworkAnnotationConflict;
      // The substitute the amendment names: a slot at the granularity of the
      // item that lost, which the whole-file snapshot is not.
      expect(conflict.loser!['body'], 'their edit');

      // And still no snapshot — the loser is retained, just not there.
      expect(writtenPaths().where((p) => p.startsWith(historyPrefix)), isEmpty);
      expect(remote.snapshot(sidecarLocator).keys,
          [TomChangeset.containerPath]);
    });
  });
}
