/// woneprpc119 — a document that has never been pushed reads as pending.
///
/// `woneprpb33` widened `WebworkDocumentSyncUnit.hasLocalChanges` to
/// `_hasLocalChanges || open.head == null`: a document created in memory has no
/// remote revision it could equal, so *all* of it is work the remote does not
/// have. Core asserts that (B33-5, `needsCycle(null)`); nothing asserted what
/// the **user** is shown, and that is the half that fails silently.
///
/// Before the widening a brand-new document sat `clean`, never satisfied
/// `needsCycle`, and never reached the remote — so the D28 §8 indicator said
/// "synced" about a document that had never been sent anywhere. A core-only
/// test would not catch a regression, because the shell caches each engine's
/// status in `WebworkSyncController` and computes the workspace aggregate
/// separately from the per-document one: three places the answer could be lost
/// between the unit and the line of text a person reads.
///
/// The fixtures here deliberately do **not** use `woneprp12`'s `opened()`
/// helper. That one supplies `head: 'h0'` on purpose — a unit with no head
/// starts dirty, which would make every "an edit makes it dirty" test vacuous —
/// so it is exactly the wrong fixture for this property.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000000119';
const locA = 'mem:/library/a.webwork';
const locB = 'mem:/library/b.webwork';

WebworkDocument doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
    id: idRoot, headline: 'Root', type: WebworkSectionType.container),
  ]);
  d.markClean();
  return d;
}

/// A document the user has just created: in memory, never committed anywhere.
///
/// **No `head`** — that is the whole fixture. The absence is what says "the
/// remote has never seen this", and it is the clause under test.
WebworkOpenDocument created(String locator) =>
    WebworkOpenDocument(locator: locator, document: doc());

/// A `mem:` backend that accepts commits, so a cycle can actually succeed.
///
/// The `woneprp12` fakes all refuse, which is right for the failure paths they
/// test and useless here: half of this property is that the pending state
/// *clears* once the document has landed. An indicator permanently stuck on
/// "pending" would pass the first assertion and be just as wrong.
class MemoryStorage extends TomStorage {
  final Map<String, Map<String, Uint8List>> containers = {};
  final Map<String, String> heads = {};
  var commits = 0;

  @override
  bool handles(String locator) => locator.startsWith('mem:');

  Map<String, Uint8List> _filesOf(String locator) =>
      containers[locator] ??= <String, Uint8List>{};

  @override
  Future<List<TomStorageEntry>> list(String locator) async => [
        for (final path in _filesOf(locator).keys)
          TomStorageEntry(
              name: path.split('/').last,
              path: path,
              kind: TomEntryKind.file),
      ];

  @override
  Future<Uint8List> readBytes(String locator) async {
    final files = containers[locator];
    if (files == null || files.isEmpty) {
      throw TomContainerNotFoundException(locator);
    }
    return files.values.first;
  }

  @override
  Future<TomBundleMedium> readBundle(String locator) async {
    final files = containers[locator];
    if (files == null) throw TomContainerNotFoundException(locator);
    return TomMemoryBundleMedium({...files});
  }

  @override
  Future<String> commit(
    String locator,
    TomChangeset changeset, {
    String? expectedHead,
    String? message,
    TomCommitProgressSink? onProgress,
  }) async {
    final files = _filesOf(locator);
    files.addAll(changeset.writes);
    for (final path in changeset.deletes) {
      files.remove(path);
    }
    commits++;
    return heads[locator] = 'h$commits';
  }

  @override
  Future<void> delete(String locator) async {
    containers.remove(locator);
    heads.remove(locator);
  }

  @override
  Future<String?> headOf(String locator) async => heads[locator];
}

WebworkSyncController newController(
  WebworkSyncScheduler scheduler,
  TomStorage storage,
) =>
    WebworkSyncController(
      scheduler: scheduler,
      journal: TomMemoryCommitJournal(),
      documentStore: WebworkDocumentStore(backends: [storage]),
    );

void main() {
  late WebworkSyncScheduler scheduler;
  late MemoryStorage storage;
  late WebworkSyncController controller;

  setUp(() {
    scheduler = WebworkSyncScheduler();
    storage = MemoryStorage();
    controller = newController(scheduler, storage);
  });

  tearDown(() async {
    controller.dispose();
    await scheduler.dispose();
  });

  // ───────────────────────────────────────────────────────────────────────
  group('A a never-committed document is pending on arrival', () {
    test('WONEPRPC119-1: the per-document indicator does not say clean [0923]',
        () {
      controller.track(created(locA));

      // No edit, no `await`, no cycle — tracking alone. The document is
      // entirely local work because the remote has never seen any of it.
      expect(controller.statusFor(locA)?.state, WebworkSyncState.dirty,
          reason: 'a document with no head has no remote revision it could '
              'equal, so an indicator reading `synced` would be describing a '
              'document that has never left the machine');
    });

    test('WONEPRPC119-2: and the workspace aggregate counts it [0923]', () {
      // The second place the answer can be lost: the aggregate is computed
      // separately from the per-document status, so one being right does not
      // make the other right.
      controller.track(created(locA));

      expect(controller.aggregate.documentCount, 1);
      expect(controller.aggregate.dirtyDocuments, 1);
      expect(controller.aggregate.state, WebworkSyncState.dirty);
    });

    test('WONEPRPC119-3: one new document makes a clean workspace pending '
        '[0923]', () {
      // The rollup choice that matters: a workspace is not "synced" because
      // most of it is. `locB` arrives with a head, as an opened document does.
      controller.track(
        WebworkOpenDocument(locator: locB, document: doc(), head: 'h0'),
      );
      expect(controller.aggregate.state, WebworkSyncState.clean);

      controller.track(created(locA));

      expect(controller.aggregate.dirtyDocuments, 1);
      expect(controller.aggregate.state, WebworkSyncState.dirty);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('B and it clears once the document has landed', () {
    test('WONEPRPC119-4: after one successful cycle both go clean [0923]',
        () async {
      // Without this the first assertions would also pass for an indicator
      // permanently stuck on "pending", which is a different bug with the
      // same first symptom.
      controller.track(created(locA));
      expect(controller.statusFor(locA)?.state, WebworkSyncState.dirty);

      await controller.syncNow(locator: locA);

      expect(storage.commits, 1, reason: 'the cycle really pushed');
      expect(controller.statusFor(locA)?.state, WebworkSyncState.clean);
      expect(controller.aggregate.state, WebworkSyncState.clean);
      expect(controller.aggregate.dirtyDocuments, 0);
    });

    test('WONEPRPC119-6: an *edited* document also goes clean, so the other '
        'clause is covered too [0923]', () async {
      // `hasLocalChanges` is two clauses — the edit flag and the missing head
      // — and C119-4 exercises only the second: a never-committed document is
      // dirty without anybody editing it, so a push that forgot to clear the
      // flag would still read clean afterwards. This is the case that notices.
      final open = WebworkOpenDocument(
          locator: locA, document: doc(), head: 'h0');
      controller.track(open);
      expect(controller.statusFor(locA)?.state, WebworkSyncState.clean);

      open.document.updateHeadline(idRoot, 'Renamed');
      // One turn, as `W12-36` does. The *engine* learns synchronously — that
      // is `woneprpb33` — but the controller's cached status refreshes on the
      // engine's status stream, which is deliberately **async**: publishing a
      // status is what ends the chain a synchronous edit relay starts, so it
      // must not run inside the mutation. The distinction is why C119-1 sees
      // `dirty` with no pump at all: a document tracked while already dirty is
      // read once at `track`, not awaited into place.
      await Future<void>.delayed(Duration.zero);
      expect(controller.statusFor(locA)?.state, WebworkSyncState.dirty);

      await controller.syncNow(locator: locA);

      expect(storage.commits, 1);
      expect(controller.statusFor(locA)?.state, WebworkSyncState.clean);
      expect(controller.aggregate.state, WebworkSyncState.clean);
    });

    test('WONEPRPC119-5: a document that was already on the remote starts '
        'clean [0923]', () async {
      // The anti-vacuity case. Were `hasLocalChanges` simply always true, every
      // assertion above would pass and mean nothing.
      controller.track(
        WebworkOpenDocument(locator: locA, document: doc(), head: 'h0'),
      );

      expect(controller.statusFor(locA)?.state, WebworkSyncState.clean);
      expect(controller.aggregate.state, WebworkSyncState.clean);
      expect(storage.commits, 0);
    });
  });
}
