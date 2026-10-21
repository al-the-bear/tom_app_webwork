/// woneprpd147 — an ordinary session leaves a D3 §7.1 log a reader can follow.
///
/// The log used to record what a handful of subsystems found surprising, and
/// nothing about the things users actually report: "it would not open", "it
/// did not save", "it stopped syncing". This walks one session as a user
/// makes it — open a vault (which asks for its key), edit, save, let the loop
/// sync, then meet a refusing backend on both paths — and reads the log back.
///
/// It also holds the redaction rule where it is easiest to lose, at new call
/// sites: every line carries locators, and none carries the document's text,
/// a password field or the passphrase that opened the vault.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_core_storage/testing.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const locator = 'mem:/vault/handbook.webwork.kdbx';
const idRoot = 'd1470000-0000-4000-8000-000000000001';
const idNote = 'd1470000-0000-4000-8000-000000000002';
const idLogin = 'd1470000-0000-4000-8000-000000000003';

/// Strings that must never reach a log line.
const passphrase = 'correct horse d147';
const contentMarker = 'CONTENT-MARKER-D147';
const secretMarker = 'hunter2-SECRET-D147';

WebworkDocument _doc() => WebworkDocument.of(rootId: idRoot, sections: [
  WebworkSection(
    id: idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    children: const [
      WebworkChild(ref: WebworkRef(sectionId: idNote)),
      WebworkChild(ref: WebworkRef(sectionId: idLogin)),
    ],
  ),
  WebworkSection(
    id: idNote,
    headline: 'Notes $contentMarker',
    type: WebworkSectionType.text,
  ),
  WebworkSection(
    id: idLogin,
    headline: 'Mail login',
    type: WebworkSectionType.password,
    content: {
      'username': 'alexis',
      'password': TomProtectedValue.of(secretMarker),
    },
  ),
]);

class _Rig {
  _Rig(this.app, this.storage, this.log, this.remote);

  final WebworkAppState app;
  final TomMemoryStorage storage;
  final TomInMemoryDiagnostics log;
  final TomMemoryRemote remote;
}

Future<TomMemoryRemote> _vault() async {
  final remote = TomMemoryRemote();
  final provider = TomKdbxKeyProvider();
  final keys = WebworkKeyController(
    provider: provider,
    store: TomInMemoryKeyStore(),
  );
  await keys.registerOverride(
    locator,
    const TomKeyMaterial(passphrase: passphrase),
  );
  final store = WebworkDocumentStore(
    backends: [TomMemoryStorage(remote)],
    codecs: [WebworkKdbxDocumentCodec(keys: provider)],
  );
  await store.create(locator, _doc());
  return remote;
}

/// A device wired as a desktop root wires one — the store, the scheduler and
/// the shell sharing one sink — which holds no key for the vault.
_Rig _device(TomMemoryRemote remote) {
  final log = TomInMemoryDiagnostics();
  final storage = TomMemoryStorage(remote);
  final provider = TomKdbxKeyProvider();
  final keys = WebworkKeyController(
    provider: provider,
    store: TomInMemoryKeyStore(),
  );
  final lifecycle = WebworkLifecycleController(
    keys: keys,
    backends: [storage],
    codecs: [
      const WebworkBundleDocumentCodec(),
      WebworkKdbxDocumentCodec(keys: provider),
    ],
    diagnostics: log,
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: lifecycle,
    keys: keys,
    sync: WebworkSyncController(
      scheduler: TomSyncScheduler(diagnostics: log),
      journal: TomMemoryCommitJournal(),
      documentStore: lifecycle.store,
    ),
    diagnostics: log,
  );
  return _Rig(app, storage, log, remote);
}

/// The commands a user reaches, as buttons the test can press.
class _Host extends StatelessWidget {
  const _Host();

  @override
  Widget build(BuildContext context) => Column(
    children: [
      FilledButton(
        key: const Key('d147-open'),
        onPressed: () =>
            runWebworkOpen(context, pickLocator: (_) async => locator),
        child: const Text('Open'),
      ),
      FilledButton(
        key: const Key('d147-save'),
        onPressed: () => runWebworkSaveDocument(context, locator),
        child: const Text('Save'),
      ),
    ],
  );
}

/// Lets real KDBX work (key derivation, encryption) finish, then settles.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

List<String> _operations(_Rig r) => [for (final e in r.log.events) e.operation];

TomDiagnosticEvent _last(_Rig r, String operation) =>
    r.log.events.lastWhere((e) => e.operation == operation);

void main() {
  testWidgets(
    'WONEPRPD147-1: open, edit, save and sync — and a refused sync and a '
    'failed save — each leave a line with their locator [1001]',
    (tester) async {
      final remote = (await tester.runAsync(_vault))!;
      final r = _device(remote);
      addTearDown(r.app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: WebworkAppScope(
            state: r.app,
            child: const Scaffold(body: _Host()),
          ),
        ),
      );

      // Open: the device holds no key, so the store records the requirement,
      // the W11 prompt asks, and the retry opens.
      await tester.tap(find.byKey(const Key('d147-open')));
      await _settle(tester);
      await tester.enterText(
        find.byKey(const Key('tom-key-passphrase')),
        passphrase,
      );
      await tester.tap(find.byKey(const Key('tom-key-confirm')));
      await _settle(tester);
      expect(r.app.workspace.documents.keys, [locator]);
      expect(_operations(r).take(2), [
        'document.key.required',
        'document.open',
      ]);
      expect(_last(r, 'document.open').fields['sections'], 3);

      // Edit and save.
      final document = r.app.workspace.documents[locator]!;
      document.updateHeadline(idNote, 'Notes $contentMarker, revised');
      await tester.tap(find.byKey(const Key('d147-save')));
      await _settle(tester);
      final save = _last(r, 'document.save');
      expect(save.fields['locator'], locator);
      expect(save.fields['conflicts'], 0);
      expect(save.level, TomDiagnosticLevel.info);

      // The loop pushes the next edit.
      document.updateHeadline(idNote, 'Notes $contentMarker, synced');
      await tester.runAsync(() => r.app.sync.syncNow(locator: locator));
      final synced = _last(r, 'sync.cycle');
      expect(synced.fields['locator'], locator);
      expect(synced.fields['outcome'], 'synced');
      expect(synced.fields['pushed'], isTrue);

      // The backend starts refusing: the batch read is refused for the whole
      // backend, and the document's own cycle reports the wait.
      r.storage
        ..rateLimitedUntil = DateTime.now().toUtc().add(
          const Duration(minutes: 9),
        )
        ..rateLimitKind = TomRateLimitKind.throttle;
      document.updateHeadline(idNote, 'Notes $contentMarker, refused');
      await tester.runAsync(() => r.app.sync.syncNow(locator: locator));
      final refused = r.log.events
          .where((e) => e.operation.startsWith('sync.'))
          .lastWhere(
            (e) =>
                e.fields['locator'] == locator ||
                (e.fields['locators'] as List?)?.contains(locator) == true,
          );
      expect(refused.level, TomDiagnosticLevel.warn);
      expect(refused.fields['kind'], 'throttle');

      // A save the backend refuses is a line too, with its locator — the
      // report a user files as "my document did not save".
      r.storage
        ..rateLimitedUntil = null
        ..goOffline();
      await tester.tap(find.byKey(const Key('d147-save')));
      await _settle(tester);
      expect(find.byKey(const Key('webwork-storage-failure')), findsOneWidget);
      final failed = _last(r, 'document.save.failed');
      expect(failed.fields['locator'], locator);
      // The backend could not be reached, which is the moment and not the
      // document: a warning, and "Try again" is offered.
      expect(failed.fields['cause'], 'TomUnreachableException');
      expect(failed.fields['retryable'], isTrue);
      expect(failed.level, TomDiagnosticLevel.warn);
      expect(
        find.byKey(const Key('webwork-storage-failure-retry')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('webwork-storage-failure-close')));
      await _settle(tester);

      // Redaction: the whole log, rendered as the file backend renders it.
      final rendered = [for (final e in r.log.events) jsonEncode(e.toMap())];
      for (final line in rendered) {
        expect(line, isNot(contains(contentMarker)), reason: line);
        expect(line, isNot(contains(secretMarker)), reason: line);
        expect(line, isNot(contains(passphrase)), reason: line);
      }
      // And every line about a document names the document.
      for (final e in r.log.events.where(
        (e) =>
            e.operation.startsWith('document.') || e.operation == 'sync.cycle',
      )) {
        expect(e.fields['locator'], locator, reason: e.operation);
      }
    },
  );
}
