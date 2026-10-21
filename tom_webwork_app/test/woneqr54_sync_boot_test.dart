/// woneqr54 — the D28 residuals that live in the desktop composition root.
///
/// * **WONEQR54-7** — D28 §11: the `sync` group stored in the settings
///   container reaches the sync controller (and the scheduler under it) at
///   boot. Core proves the group round-trips; only this root's `_hydrate` can
///   drop it on the floor between reading and applying.
/// * **WONEQR54-3** — arc invariant 8: with `sync.enabled: false`, a
///   local-filesystem document opens and saves exactly as it does with no sync
///   loop at all — same document, same bytes on disk — and nothing runs on
///   the clock afterwards.
library;

import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = '0e54a000-0000-4a5b-8c6d-000000000001';
const _idIntro = '0e54a000-0000-4a5b-8c6d-000000000002';

final _t0 = DateTime.utc(2026, 10, 5, 9);

WebworkDocument _seed() => WebworkDocument.of(
  rootId: _idRoot,
  sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Plan',
      type: WebworkSectionType.container,
      created: _t0,
      modified: _t0,
      children: [WebworkChild(ref: WebworkRef(sectionId: _idIntro))],
    ),
    WebworkSection(
      id: _idIntro,
      headline: 'Introduction',
      type: WebworkSectionType.text,
      created: _t0,
      modified: _t0,
      content: {'text': 'original'},
    ),
  ],
);

/// One edit, the same on both sides: a body edit and a preference.
void _edit(WebworkDocument doc) {
  doc.updateContent(_idIntro, {'text': 'edited on the desktop'});
  doc.updatePreferences(WebworkPreferences.aiGroup, {
    WebworkPreferences.aiEnabledKey: false,
  });
}

/// Every file under [root], path → content, with the two wall-clock stamps a
/// save writes masked: the edited section's `modified:` and the `.history/`
/// snapshot name. Everything else must match byte for byte.
Map<String, String> _tree(Directory root) {
  final stamp = RegExp(r'\d{8}T\d{9}');
  final modified = RegExp(r'modified: .*');
  return {
    for (final file in root.listSync(recursive: true).whereType<File>())
      file.path.substring(root.path.length).replaceAll(stamp, '<stamp>'): latin1
          .decode(file.readAsBytesSync())
          .replaceAll(modified, 'modified: <now>'),
  };
}

Future<WebworkAppSettings> _settings(Directory dir, TomSecretStore secrets) =>
    WebworkAppSettings.local(
      keys: TomKdbxKeyProvider(),
      secrets: secrets,
      directory: dir.path,
    );

Future<WebworkAppState> _boot(
  WidgetTester tester,
  Directory dir,
  TomSecretStore secrets,
) async {
  await tester.pumpWidget(
    WebworkApp(
      auditLog: AgentMemoryAuditLog(),
      aiTransports: (_) => const [],
      secrets: secrets,
      dataDirectory: dir.path,
    ),
  );
  await tester.pumpAndSettle();
  return WebworkAppState.of(tester.element(find.byType(WebworkShell)));
}

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('webwork-woneqr54-'));
  tearDown(() => dir.deleteSync(recursive: true));

  testWidgets(
    'WONEQR54-7: the stored sync group reaches the controller and the '
    'scheduler at boot [1005]',
    (tester) async {
      final secrets = TomInMemorySecretStore();
      final stored = WebworkSyncSettings(
        enabled: false,
        pollInterval: const Duration(seconds: 900),
        targets: const {'github:acme/docs/'},
        directions: const {
          'github:acme/docs/plan.webwork': TomSyncDirection.pullOnly,
        },
        backoff: const TomBackoffPolicy(
          throttleFallback: Duration(seconds: 90),
          blockFallback: Duration(minutes: 40),
          jitterPercent: 10,
        ),
      );
      expect(
        stored.encode(),
        isNot(WebworkSyncSettings.defaults.encode()),
        reason:
            'a group equal to the defaults would arrive whether or not '
            'boot read it',
      );
      expect(await (await _settings(dir, secrets)).persistSync(stored), isTrue);

      final app = await _boot(tester, dir, secrets);

      expect(
        app.sync.settings.encode(),
        stored.encode(),
        reason: 'the controller holds what the container holds',
      );
      final scheduler = app.sync.scheduler!;
      expect(scheduler.policy.enabled, isFalse);
      expect(scheduler.pollInterval, const Duration(seconds: 900));
      expect(scheduler.policy.backoff, stored.backoff);
      expect(
        scheduler.policy.directionFor('github:acme/docs/plan.webwork'),
        TomSyncDirection.pullOnly,
      );
    },
  );

  testWidgets('WONEQR54-3: with sync.enabled false a local document opens and '
      'saves exactly as without sync, and nothing runs afterwards [1005]', (
    tester,
  ) async {
    final secrets = TomInMemorySecretStore();
    expect(
      await (await _settings(
        dir,
        secrets,
      )).persistSync(WebworkSyncSettings(enabled: false)),
      isTrue,
    );
    final synced = Directory('${dir.path}/root')..createSync();
    final plain = Directory('${dir.path}/plain')..createSync();
    final rootLocator = '${synced.path}/plan.webwork';
    final plainLocator = '${plain.path}/plan.webwork';

    // The same seed in two places, written the same way.
    await tester.runAsync(() async {
      final seeder = WebworkDocumentStore(
        backends: const [TomLocalFileSystemStorage()],
      );
      for (final locator in [rootLocator, plainLocator]) {
        await seeder.save(
          WebworkOpenDocument(locator: locator, document: _seed()),
          now: _t0,
        );
      }
    });
    final seedTree = _tree(plain);
    expect(_tree(synced), seedTree);

    final app = await _boot(tester, dir, secrets);
    expect(app.sync.settings.enabled, isFalse);

    // Through the root: its lifecycle's store, into its workspace — which is
    // what tracks the document on the sync loop.
    final opened = (await tester.runAsync(
      () => app.lifecycle.open(rootLocator),
    ))!;
    app.workspace.openDocument(opened);
    await tester.pump();
    expect(
      app.sync.isTracked(rootLocator),
      isTrue,
      reason:
          'the loop is present and holds the document — switched off, '
          'not absent',
    );

    // Without sync: a bare store over the same backend, nothing else.
    final bare = WebworkDocumentStore(
      backends: const [TomLocalFileSystemStorage()],
    );
    final reference = (await tester.runAsync(() => bare.open(plainLocator)))!;
    expect(
      const WebworkSectionCodec().toMap(opened.document.sections[_idIntro]!),
      const WebworkSectionCodec().toMap(reference.document.sections[_idIntro]!),
    );
    // The same container read bare gives the same revision: the root's open
    // pinned what the backend says, nothing a loop added.
    final rootBare = (await tester.runAsync(() => bare.open(rootLocator)))!;
    expect(opened.head, rootBare.head);

    _edit(opened.document);
    _edit(reference.document);
    final saved = (await tester.runAsync(() => app.lifecycle.save(opened)))!;
    final plainSaved = (await tester.runAsync(() => bare.save(reference)))!;

    expect(saved.conflicts, isEmpty);
    expect(saved.warnings, plainSaved.warnings);
    expect(
      _tree(synced),
      _tree(plain),
      reason: 'invariant 8: the same bytes as a save with no sync at all',
    );
    expect(
      _tree(plain),
      isNot(seedTree),
      reason: 'the save wrote something, or the comparison is vacuous',
    );

    // Switched off means switched off: no poll is armed, no cycle has run,
    // and the clock passing a whole default interval writes nothing.
    final scheduler = app.sync.scheduler!;
    expect(scheduler.isPolling, isFalse);
    final before = _tree(synced);
    await tester.pump(TomSyncEngine.defaultPollInterval * 2);
    expect(
      app.sync.statusFor(rootLocator)?.lastSyncedAt,
      isNull,
      reason: 'no cycle ran',
    );
    expect(_tree(synced), before);

    app.workspace.closeDocument(rootLocator);
    await tester.pump();
    bare.close();
  });
}
