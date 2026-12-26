/// woneprpd157 — what a browser build does when its journal store refuses.
///
/// The journal now lives in IndexedDB, whose quota is a share of the disk, so
/// filling the origin for real is neither fast nor deterministic in a test
/// profile. What this proves instead is the part that has to be right in the
/// browser: the medium's own refusal — `TomBrowserStorageException`, raised as a
/// `QuotaExceededError` — reaches the sync engine, which keeps the work in the
/// open document and says, in the browser's words, that it is not queued.
@TestOn('browser')
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_core_storage/web.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_core_storage/testing.dart';

const locator = 'mem:/notes/plan.webwork';
const idRoot = 'd1570000-0000-4000-8000-000000000001';

/// The real IndexedDB medium, refusing writes the way a full origin does.
class _FullStore extends TomBundleMedium {
  _FullStore(this.inner);

  final TomBundleMedium inner;
  bool full = true;

  @override
  Future<bool> exists(String path) => inner.exists(path);
  @override
  Future<Uint8List> readBytes(String path) => inner.readBytes(path);
  @override
  Future<List<String>> listFiles() => inner.listFiles();
  @override
  Future<void> delete(String path) => inner.delete(path);
  @override
  Future<void> writeBytes(String path, Uint8List bytes) async {
    if (full) {
      throw const TomBrowserStorageException(
        'QuotaExceededError',
        'The quota has been exceeded.',
      );
    }
    return inner.writeBytes(path, bytes);
  }
}

void main() {
  test(
    'WONEPRPD157-B2: a refused journal write keeps the work and says why, in '
    'the browser\'s words; with room again it is queued [1001]',
    () async {
      final remote = TomMemoryRemote();
      final storage = TomMemoryStorage(remote);
      final store = WebworkDocumentStore(backends: [storage]);
      final open = WebworkOpenDocument(
        locator: locator,
        document: WebworkDocument.of(rootId: idRoot, sections: [
          WebworkSection(
            id: idRoot,
            headline: 'Plan',
            type: WebworkBodyKind.container,
          ),
        ]),
      );
      await store.save(open);

      final medium = _FullStore(tomOpenBrowserMedium('webwork.test.full'));
      addTearDown(() async {
        for (final path in await medium.inner.listFiles()) {
          await medium.inner.delete(path);
        }
      });
      final unit = WebworkDocumentSyncUnit(store: store, open: open);
      final engine = TomSyncEngine(
        unit: unit,
        journal: TomMediumCommitJournal(medium: medium),
      );
      addTearDown(engine.dispose);

      storage.goOffline();
      open.document.updateHeadline(idRoot, 'Plan, revised offline');
      // Saved, so the loop pushes it (D28 §3: an edit alone is not pushed).
      unit.requestSave();
      final refused = await engine.syncNow();
      expect(refused.isUnqueued, isTrue);
      expect(
        refused.unqueuedReason,
        contains("the browser's storage for this site is full"),
      );
      expect(refused.state, TomSyncState.dirty);
      expect(open.document.sections[idRoot]!.headline, 'Plan, revised offline');

      medium.full = false;
      final queued = await engine.syncNow();
      expect(queued.isUnqueued, isFalse);
      expect(queued.pendingCount, 1);
    },
  );
}
