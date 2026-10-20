/// woneprpd157 — the indicator says when offline work is in this window only.
library;

import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

TomSyncStatus _status(String locator, {String? unqueued}) =>
    TomSyncStatus(
      locator: locator,
      state: TomSyncState.dirty,
      pendingCount: 0,
      conflicts: const [],
      offline: true,
      lastSyncedAt: null,
      lastError: null,
      unqueuedReason: unqueued,
    );

void main() {
  test(
      'WONEPRPD157-P1: an unqueued document is a problem, said ahead of the '
      'ordinary offline line [1001]', () {
    final p = webworkSyncPresentationForDocument(
      _status('a', unqueued: 'storage full'),
    );
    expect(p.label, 'Changes not saved on this device');
    expect(p.tone, TomSyncTone.problem);
    expect(p.tooltip, contains('Keep Webwork open'));

    final plain = webworkSyncPresentationForDocument(_status('a'));
    expect(plain.label, startsWith('Offline'));
  });

  test(
      'WONEPRPD157-P2: the workspace counts the documents in that state '
      '[1001]', () {
    final aggregate = WebworkAggregateSyncStatus.from([
      _status('a', unqueued: 'full'),
      _status('b', unqueued: 'full'),
      _status('c'),
    ]);
    expect(aggregate.unqueuedDocuments, 2);
    final p = webworkSyncPresentationForWorkspace(aggregate);
    expect(p.tooltip, contains('2 documents have'));
  });
}
