/// woneprpd86 — the "Sync now" button's state matches what pressing it does.
///
/// Decision (b): disabled, with the reason as its tooltip, through a quota
/// and a block; enabled through a throttle. Per document the verdict is that
/// document's backend's; the workspace button is refused only when every
/// backend on the loop waits.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = 'd8600000-0000-4000-8000-000000000001';
const locA = 'mem:a.webwork';
final t0 = DateTime.utc(2026, 9, 30, 9);
DateTime now = t0;

WebworkDocument doc() => WebworkDocument.of(rootId: idRoot, sections: [
  WebworkSection(
    id: idRoot,
    headline: 'Root',
    type: WebworkSectionType.container,
  ),
]);

class ThrottledStorage extends TomStorage {
  DateTime? refuseUntil;
  TomRateLimitKind refuseKind = TomRateLimitKind.quota;
  int headReads = 0;

  @override
  bool handles(String locator) => locator.startsWith('mem:');

  @override
  Future<String?> headOf(String locator) async {
    headReads++;
    final until = refuseUntil;
    if (until != null) {
      throw TomRateLimitException(locator, kind: refuseKind, resetAt: until);
    }
    return 'h0';
  }

  @override
  Future<List<TomStorageEntry>> list(String locator) async =>
      throw TomStorageException(locator, 'unreachable');

  @override
  Future<Uint8List> readBytes(String locator) async =>
      throw TomStorageException(locator, 'unreachable');

  @override
  Future<TomBundleMedium> readBundle(String locator) async =>
      throw TomStorageException(locator, 'unreachable');

  @override
  Future<String> commit(String locator, TomChangeset changeset,
          {String? expectedHead,
          String? message,
          TomCommitProgressSink? onProgress}) async =>
      throw TomStorageException(locator, 'unreachable');

  @override
  Future<void> delete(String locator) async {}
}

({WebworkAppState state, ThrottledStorage storage}) build() {
  final storage = ThrottledStorage();
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    sync: WebworkSyncController(
      scheduler: TomSyncScheduler(clock: () => now),
      journal: TomMemoryCommitJournal(),
      documentStore: WebworkDocumentStore(backends: [storage]),
    ),
  );
  return (state: state, storage: storage);
}

Future<void> openAndRefuse(
  WidgetTester tester,
  WebworkAppState state,
  ThrottledStorage storage,
  TomRateLimitKind kind,
) async {
  // Opening puts the document on the loop; nothing is tracked by hand.
  state.workspace.openDocument(
    WebworkOpenDocument(locator: locA, document: doc(), head: 'h0'),
  );
  await tester.pump();
  storage
    ..refuseKind = kind
    ..refuseUntil = now.add(const Duration(minutes: 10));
  await state.sync.scheduler!.tick();
  await tester.pumpWidget(
    MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(
          body: Row(children: [
            WebworkSyncNowButton(),
            WebworkSyncNowButton(locator: locA),
          ]),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

IconButton buttonAt(WidgetTester tester, int index) =>
    tester.widget<IconButton>(find.byKey(const Key('webwork-action-sync')).at(index));

void main() {
  setUp(() => now = t0);

  for (final (kind, enabled, fragment) in [
    (TomRateLimitKind.quota, false, 'Paused until'),
    (TomRateLimitKind.throttle, true, ' now'),
    (TomRateLimitKind.blocked, false, 'Blocked until ~'),
  ]) {
    testWidgets('D86-06/${kind.name}: the button is ${enabled ? 'enabled' : 'disabled with the reason'} [0930]',
        (tester) async {
      final h = build();
      addTearDown(h.state.dispose);
      await openAndRefuse(tester, h.state, h.storage, kind);

      for (final index in [0, 1]) {
        final button = buttonAt(tester, index);
        expect(button.onPressed != null, enabled, reason: '${kind.name} #$index');
        expect(button.tooltip, contains(fragment));
      }
      expect(h.state.sync.manualSync().allowed, enabled);
      expect(h.state.sync.manualSync(locator: locA).allowed, enabled);
    });
  }

  testWidgets('D86-07: a per-document press goes through the scheduler and '
      'spends nothing through a block [0930]', (tester) async {
    final h = build();
    addTearDown(h.state.dispose);
    await openAndRefuse(tester, h.state, h.storage, TomRateLimitKind.blocked);
    final reads = h.storage.headReads;

    await h.state.sync.syncNow(locator: locA);

    expect(h.storage.headReads, reads);
  });
}
