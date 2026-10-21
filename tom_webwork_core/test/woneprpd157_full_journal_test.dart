/// woneprpd157 — a commit that could not reach the remote and could not be
/// queued is said, not lost; and nothing a cycle meets escapes it.
///
/// The browser journal now lives in IndexedDB, which removes the few-megabyte
/// ceiling for practical purposes but not in principle: a store can still
/// refuse a write. When it does, the commit is in neither place the D3 §4
/// design puts it. The engine keeps the work in the working copy, says so in
/// its status (`unqueuedReason`) and its log, and tries both again next cycle.
/// And by decision the engine and the scheduler catch **any** failure from a
/// cycle rather than the storage exceptions they name.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_core_storage/testing.dart';

import 'support/sync_devices.dart';

/// What a browser store raises when it is full — deliberately not a storage
/// exception, which is what made the old catch list miss it.
class _QuotaExceeded implements Exception {
  @override
  String toString() => 'QuotaExceededError';
}

/// A medium that refuses writes while [full] is set, and deletes while
/// [failDeletes] is.
class _FillableMedium extends TomMemoryBundleMedium {
  bool full = false;
  bool failDeletes = false;

  @override
  Future<void> delete(String path) async {
    if (failDeletes) throw _QuotaExceeded();
    return super.delete(path);
  }

  @override
  Future<void> writeBytes(String path, Uint8List bytes) async {
    if (full) throw _QuotaExceeded();
    return super.writeBytes(path, bytes);
  }
}

void main() {
  test(
    'WONEPRPD157-1: offline with a full journal, the commit stays in the '
    'document, the status says so, and the next cycle queues it [1001]',
    () async {
      final remote = TomMemoryRemote();
      final medium = _FillableMedium();
      final journal = TomMediumCommitJournal(medium: medium);
      final log = TomInMemoryDiagnostics();
      await seedRemote(remote);
      final b = await joinRemote(remote, journal: journal);
      final engine = TomSyncEngine(
        unit: WebworkDocumentSyncUnit(store: b.store, open: b.open),
        journal: journal,
        diagnostics: log,
      );
      addTearDown(engine.dispose);

      b.storage.goOffline();
      medium.full = true;
      b.edit(idIntro, 'written offline', when: at(5));
      final status = await engine.syncNow();

      expect(status.isUnqueued, isTrue);
      expect(status.unqueuedReason, contains('could not store the changes'));
      expect(status.offline, isTrue);
      expect(status.pendingCount, 0, reason: 'nothing reached the journal');
      expect(
        status.state,
        TomSyncState.dirty,
        reason: 'the work is still in the working copy',
      );
      expect(b.document.sections[idIntro]!.content['text'], 'written offline');
      expect(log.events.last.fields['outcome'], 'unqueued');

      // Room again, still offline: the next cycle queues it and the statement
      // is retracted.
      medium.full = false;
      final queued = await engine.syncNow();
      expect(queued.isUnqueued, isFalse);
      expect(queued.pendingCount, 1);

      // And online: it lands.
      b.storage.goOnline();
      final synced = await engine.syncNow();
      expect(synced.state, TomSyncState.clean);
      expect(synced.pendingCount, 0);
    },
  );

  test('WONEPRPD157-2: a failure no catch names is recorded on the status, '
      'not thrown out of the cycle [1001]', () async {
    final remote = TomMemoryRemote();
    final medium = _FillableMedium();
    final journal = TomMediumCommitJournal(medium: medium);
    final log = TomInMemoryDiagnostics();
    await seedRemote(remote);
    final b = await joinRemote(remote, journal: journal);
    final engine = TomSyncEngine(
      unit: WebworkDocumentSyncUnit(store: b.store, open: b.open),
      journal: journal,
      diagnostics: log,
    );
    addTearDown(engine.dispose);
    // A journal entry queued offline, then a store that throws when the drain
    // completes it: a non-storage error from inside the cycle.
    b.storage.goOffline();
    b.edit(idIntro, 'queued', when: at(5));
    await engine.syncNow();
    expect(engine.status.pendingCount, 1);

    b.storage.goOnline();
    // The drain lands and the store refuses the write that records it.
    medium.failDeletes = true;
    final status = await engine.syncNow();
    expect(status.lastError, isA<_QuotaExceeded>());
    expect(log.events.last.operation, 'sync.cycle');
    expect(log.events.last.fields['outcome'], 'failed');
  });

  test('WONEPRPD157-3: a batch head read that throws something else is '
      'reported, and the tick completes [1001]', () async {
    final remote = TomMemoryRemote();
    final log = TomInMemoryDiagnostics();
    final a = await seedRemote(remote);
    final storage = _ThrowingHeads(remote);
    final store = WebworkDocumentStore(backends: [storage]);
    final engine = TomSyncEngine(
      unit: WebworkDocumentSyncUnit(store: store, open: a.open),
      journal: TomMemoryCommitJournal(),
    );
    final scheduler = TomSyncScheduler(diagnostics: log);
    addTearDown(scheduler.dispose);
    scheduler.add(engine);

    await scheduler.syncAll();
    final event = log.events.lastWhere(
      (e) => e.operation == 'sync.heads.unreachable',
    );
    expect(event.fields['error'], 'StateError');
  });
}

class _ThrowingHeads extends TomMemoryStorage {
  _ThrowingHeads(super.remote);

  @override
  Future<Map<String, String?>> headsOf(Iterable<String> locators) async =>
      throw StateError('a defect in the backend');
}
