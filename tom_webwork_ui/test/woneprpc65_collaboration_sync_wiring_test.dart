/// woneprpc65 — the folder's collaboration container joins the D28 §9 loop.
///
/// `WebworkCollaborationSyncUnit` has existed and been unit-tested since
/// `woneprp13`, and **no production code constructed one**. D28 §9's whole
/// point is that a document and a folder's sidecar are driven by *one* loop as
/// independent units; without the unit the sidecar was the single part of the
/// workspace that never pulled — its store's own compare-and-swap converged it
/// when this device happened to write, and a remote annotation arrived only
/// when somebody here made an unrelated edit.
///
/// Three properties carry this file.
///
/// **Membership follows the store, exactly.** A folder joins the loop when its
/// store opens and leaves when the last document in it closes — and also when a
/// §5 migration or a §4.2 conversion replaces the store, because a unit left
/// pointing at a store nobody holds, or at a container that has changed form,
/// is worse than no unit. An issue-backed folder joins nothing: GitHub Issues
/// are not a CAS object and have no head.
///
/// **One container, one writer (D11 §9 criterion 17).** While a unit owns the
/// container the store writes nothing and — just as important — clears nothing,
/// because its dirty set is what the loop reads as pending work. Two writers
/// would keep two independent merge ancestors and each would classify the
/// other's writes against a stale base.
///
/// **Two clients converge.** The last group is the one the todo is actually
/// about: an annotation written here is read there, after one tick, through the
/// loop rather than through a reopen.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'support/collaboration_sync_client.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';

const folder = 'mem:/library';
const locator = '$folder/handbook.webwork';
const other = '$folder/manual.webwork';
const issueFolder = 'github:acme/docs';
const issueLocator = '$issueFolder/handbook.webwork';

const idIntro = 'c6500000-0000-4000-8000-000000000001';

/// A comment id is a UUID (D11 §1.2); a store refuses anything else on read.
const idC1 = 'c6500000-0000-4000-8000-0000000000c1';

final t0 = DateTime.utc(2026, 9, 21, 9);

WebworkComment comment(String id, String body) => WebworkComment(
      id: id,
      created: t0,
      author: 'woneprpc65',
      body: body,
    );

void main() {
  late MemoryRemote remote;
  late CollaborationSyncClient a;

  setUp(() {
    remote = MemoryRemote();
    a = CollaborationSyncClient(remote);
  });

  tearDown(() => a.dispose());

  group('A — membership follows the store', () {
    test(
        'WONEPRPC65-01: opening a folder puts its collaboration container on '
        'the loop [0921]', () async {
      expect(a.sync.isTracked(a.sidecarIn(folder)), isFalse);
      await a.annotations.retain(locator);
      expect(a.sync.isTracked(a.sidecarIn(folder)), isTrue,
          reason: 'the unit existed and was unit-tested for two months with '
              'no production code constructing one');
    });

    test(
        'WONEPRPC65-02: an issue-backed folder joins nothing — Issues are not '
        'a CAS object [0921]', () async {
      a.issuesOnly = true;
      await a.annotations.retain(issueLocator);
      expect(
        a.sync.isTracked(
            WebworkCollaborationForm.yaml.locatorIn(issueFolder)),
        isFalse,
      );
      expect(
        a.sync.isTracked(
            WebworkCollaborationForm.kdbx.locatorIn(issueFolder)),
        isFalse,
      );
    });

    test(
        'WONEPRPC65-03: the unit leaves with the store, and not before [0921]',
        () async {
      // Two documents in one folder share one store (§1.1), so one close is
      // not the last: a unit that left on the first would strand the second.
      await a.annotations.retain(locator);
      await a.annotations.retain(other);
      expect(a.sync.isTracked(a.sidecarIn(folder)), isTrue);

      await a.annotations.release(locator);
      expect(a.sync.isTracked(a.sidecarIn(folder)), isTrue);

      await a.annotations.release(other);
      expect(a.sync.isTracked(a.sidecarIn(folder)), isFalse);
    });

    test(
        'WONEPRPC65-04: disposing the controller takes every folder off the '
        'loop [0921]', () async {
      await a.annotations.retain(locator);
      expect(a.sync.isTracked(a.sidecarIn(folder)), isTrue);

      await a.dispose();
      expect(a.sync.isTracked(a.sidecarIn(folder)), isFalse,
          reason: 'a unit outliving its store would poll a container nobody '
              'holds');
    });
  });

  group('B — one container, one writer (§9 criterion 17)', () {
    test(
        'WONEPRPC65-05: a tracked folder\'s store persists nothing and keeps '
        'its dirty set [0921]', () async {
      await a.annotations.retain(locator);
      final store = a.storeFor(folder);

      await store.addComment(idIntro, comment(idC1, 'from A'));
      await store.flush();

      expect(store.persists, 0,
          reason: 'two writers keep two independent merge ancestors, so each '
              'classifies the other\'s writes against a stale base');
      expect(store.hasPendingWrites, isTrue,
          reason: 'and the work must stay pending: the dirty set is what the '
              'loop reads, and the unit\'s push is what clears it');
    });

    test(
        'WONEPRPC65-06: the same store persists again once the folder leaves '
        'the loop [0921]', () async {
      await a.annotations.retain(locator);
      final store = a.storeFor(folder);
      await a.annotations.release(locator);

      await store.addComment(idIntro, comment(idC1, 'unsynced'));
      await store.flush();
      expect(store.persists, 1,
          reason: 'the claim is released by the unit\'s dispose, so the rule '
              'is a property of the unit existing rather than of a branch');
    });

    test(
        'WONEPRPC65-07: a second unit over one store is refused, not silently '
        'adopted [0921]', () async {
      await a.annotations.retain(locator);
      final store = a.storeFor(folder);
      expect(
        () => WebworkCollaborationSyncUnit(
          annotations: store,
          storage: a.storage,
          folder: folder,
        ),
        throwsStateError,
      );
    });
  });

  group('C — two clients converge through the loop', () {
    test(
        'WONEPRPC65-08: an annotation written here is read there after one '
        'tick [0921]', () async {
      final b = CollaborationSyncClient(remote);
      addTearDown(b.dispose);

      await a.annotations.retain(locator);
      await b.annotations.retain(locator);

      await a.storeFor(folder).addComment(idIntro, comment(idC1, 'from A'));
      await a.sync.syncNow();

      expect(
        b.storeFor(folder).annotationsFor(idIntro).comments,
        isEmpty,
        reason: 'B has not cycled yet — the point is that it does not need a '
            'reopen, not that it needs no tick',
      );

      await b.sync.syncNow();

      expect(
        b.storeFor(folder).annotationsFor(idIntro).comments.single.body,
        'from A',
      );
      // And the container really is on the remote, written by the unit rather
      // than by either store.
      expect(remote.exists(a.sidecarIn(folder)), isTrue);
      expect(a.storeFor(folder).persists, 0);
      expect(b.storeFor(folder).persists, 0);
    });

    test(
        'WONEPRPC65-09: a push clears the dirty set the flush left alone '
        '[0921]', () async {
      await a.annotations.retain(locator);
      final store = a.storeFor(folder);
      await store.addComment(idIntro, comment(idC1, 'from A'));
      await store.flush();
      expect(store.hasPendingWrites, isTrue);

      await a.sync.syncNow();
      expect(store.hasPendingWrites, isFalse,
          reason: 'the unit owns the clear because it owns the write');
    });
  });
}
