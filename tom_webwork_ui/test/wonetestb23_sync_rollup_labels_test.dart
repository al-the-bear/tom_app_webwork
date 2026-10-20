/// wonetestb23 — D28 §8: the workspace rollup never repeats the document's
/// "Unsynced changes" word for word. A document says what it holds; a rollup
/// says how many documents hold unsynced work.
library;

import 'package:tom_reusable_ui/tom_reusable_ui.dart';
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

const idRoot = '00000000-0000-4000-8000-0000000b2300';
const idIntro = '00000000-0000-4000-8000-0000000b2301';
const locA = 'mem:/library/a.webwork';
const locB = 'mem:/library/b.webwork';
final DateTime now = DateTime.utc(2026, 10, 19, 12);

TomSyncStatus _status(
  String locator,
  TomSyncState state, {
  int pending = 0,
}) =>
    TomSyncStatus(
      locator: locator,
      state: state,
      pendingCount: pending,
      conflicts: const [],
      offline: false,
      lastSyncedAt: now,
      lastError: null,
    );

/// A remote that answers every head read with the same head and refuses
/// everything else, so an edited document stays dirty.
class _QuietStorage extends TomStorage {
  @override
  bool handles(String locator) => locator.startsWith('mem:');

  @override
  Future<String?> headOf(String locator) async => 'h0';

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

WebworkOpenDocument _opened(String locator) => WebworkOpenDocument(
      locator: locator,
      head: 'h0',
      document: WebworkDocument.of(rootId: idRoot, sections: [
        WebworkSection(
            id: idRoot, headline: 'Root', type: WebworkSectionType.container),
        WebworkSection(
          id: idIntro,
          headline: 'Intro',
          type: WebworkSectionType.text,
          content: {'text': 'live'},
        ),
      ]),
    );

WebworkAppState _state() {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    sync: WebworkSyncController(
      scheduler: TomSyncScheduler(clock: () => now),
      journal: TomMemoryCommitJournal(),
      documentStore: WebworkDocumentStore(backends: [_QuietStorage()]),
    ),
  );
}

String _label(WidgetTester tester, String key) => tester
    .widget<Text>(find.descendant(
      of: find.byKey(Key(key)),
      matching: find.byType(Text),
    ))
    .data!;

void main() {
  group('WONETESTB23-P the labels', () {
    test('WONETESTB23-P1: a document says what it holds [1019]', () {
      expect(
        webworkSyncPresentationForDocument(
                _status(locA, TomSyncState.dirty))
            .label,
        'Unsynced changes',
      );
      expect(
        webworkSyncPresentationForDocument(
                _status(locA, TomSyncState.dirty, pending: 3))
            .label,
        '3 pending changes',
      );
    });

    test('WONETESTB23-P2: the workspace rollup counts the unsynced documents '
        '[1019]', () {
      TomSyncPresentation of(List<TomSyncStatus> statuses) =>
          webworkSyncPresentationForWorkspace(
              WebworkAggregateSyncStatus.from(statuses));

      final two = of([
        _status(locA, TomSyncState.dirty),
        _status(locB, TomSyncState.dirty),
      ]);
      expect(two.label, '2 documents unsynced');
      expect(two.tooltip, startsWith('2 documents: 2 documents with changes'));

      final one = of([
        _status(locA, TomSyncState.dirty),
        _status(locB, TomSyncState.clean),
      ]);
      expect(one.label, '1 document unsynced');
      expect(one.label, isNot('Unsynced changes'),
          reason: 'the document beside it already says that');

      // Pending changes stay in the tooltip: the label counts documents, so
      // a single dirty document's "3 pending changes" is not repeated either.
      final queued = of([
        _status(locA, TomSyncState.dirty, pending: 3),
        _status(locB, TomSyncState.clean),
      ]);
      expect(queued.label, '1 document unsynced');
      expect(queued.tooltip, contains('3 pending changes in all'));
    });

    test('WONETESTB23-P3: a location rollup counts its documents too [1019]',
        () {
      final location = webworkSyncPresentationForLocation(
        WebworkSyncLocationStatus(
          location: 'mem:/library',
          locators: const [locA, locB],
          status: WebworkAggregateSyncStatus.from([
            _status(locA, TomSyncState.dirty),
            _status(locB, TomSyncState.dirty),
          ]),
        ),
      );
      expect(location.label, '2 documents unsynced');
    });
  });

  testWidgets('WONETESTB23-W1: with two unsynced documents open the status '
      'line says "Unsynced changes" once and "2 documents unsynced" once '
      '[1019]', (tester) async {
    final state = _state();
    addTearDown(state.dispose);
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkStatusLine())),
      ),
    ));
    final a = _opened(locA);
    final b = _opened(locB);
    state.workspace
      ..openDocument(a)
      ..openDocument(b)
      ..openSection(locator: locA, sectionId: idIntro);
    await tester.pump();

    a.document.updateHeadline(idRoot, 'Edited A');
    b.document.updateHeadline(idRoot, 'Edited B');
    // The relay is synchronous; the status reaches the controller over a
    // stream, and the next frame paints it.
    await tester.pump();
    await tester.pump();

    expect(_label(tester, 'webwork-sync-indicator-$locA'), 'Unsynced changes');
    expect(_label(tester, 'webwork-sync-indicator'), '2 documents unsynced');
    expect(find.text('Unsynced changes'), findsOneWidget);
  });
}
