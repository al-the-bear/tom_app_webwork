/// kpass2 — the browser root keeps `settings.webwork.kdbx` (D3 §1.3) on its
/// device medium, under a passphrase typed once per session and held in
/// memory only (D3 §1.4: a browser has no platform secret store to mint a key
/// into).
///
/// The medium here is an in-memory one standing in for IndexedDB, shared
/// between two pumps of the app as one browser's storage is shared between
/// two visits; `test/browser/kpass2_kdbx_test.dart` runs the same container
/// over real IndexedDB in Chrome.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_web/main.dart';

const _settingsKey = 'settings.webwork.kdbx';

Future<WebworkAppState> _visit(
  WidgetTester tester,
  TomBundleMedium medium,
) async {
  await tester.binding.setSurfaceSize(const Size(1200, 1600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(
    WebworkWebApp(auditLog: AgentMemoryAuditLog(), settingsMedium: medium),
  );
  await tester.pumpAndSettle();
  final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
  app.areaLayout.showPinned(TomPinnedAreaKind.configuration);
  await tester.pumpAndSettle();
  return app;
}

/// Types into the passphrase dialog and submits; the KDBX work runs outside
/// the fake clock.
Future<void> _submit(
  WidgetTester tester,
  String passphrase, {
  String? again,
}) async {
  await tester.enterText(
    find.byKey(const Key('webwork-settings-passphrase')),
    passphrase,
  );
  if (again != null) {
    await tester.enterText(
      find.byKey(const Key('webwork-settings-passphrase-again')),
      again,
    );
  }
  await tester.runAsync(() async {
    await tester.tap(find.byKey(const Key('webwork-settings-passphrase-submit')));
    for (var i = 0; i < 200; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump();
      final busy = find.byKey(const Key('webwork-settings-passphrase-dialog'));
      final error = find.byKey(const Key('webwork-settings-passphrase-error'));
      if (busy.evaluate().isEmpty || error.evaluate().isNotEmpty) break;
    }
  });
  await tester.pumpAndSettle();
}

Future<void> _openUnlock(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('webwork-settings-unlock')));
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
  expect(
    find.byKey(const Key('webwork-settings-passphrase-dialog')),
    findsOneWidget,
  );
}

void main() {
  testWidgets(
    'KPASS2-S1: a first visit chooses a passphrase — the two entries must '
    'agree — and the container is created in the medium, writable [1113]',
    (tester) async {
      final medium = TomMemoryBundleMedium();
      final app = await _visit(tester, medium);
      expect(
        app.settingsStorage!.state,
        WebworkSettingsStorageState.passphraseRequired,
      );
      expect(
        find.byKey(const Key('webwork-settings-storage-passphraseRequired')),
        findsOneWidget,
      );

      await _openUnlock(tester);
      expect(
        find.byKey(const Key('webwork-settings-passphrase-again')),
        findsOneWidget,
        reason: 'no container yet, so the dialog chooses a passphrase',
      );
      await _submit(tester, 'correct horse', again: 'correct hoarse');
      expect(find.text('The two passphrases differ.'), findsOneWidget);
      expect(await medium.exists(_settingsKey), isFalse);

      await _submit(tester, 'correct horse', again: 'correct horse');
      expect(
        app.settingsStorage!.state,
        WebworkSettingsStorageState.writable,
      );
      await tester.runAsync(() async {
        expect(await medium.exists(_settingsKey), isTrue);
      });
      expect(app.tokens!.keepsBeyondSession, isTrue);
    },
  );

  testWidgets(
    'KPASS2-S2: a returning visit is told its settings are locked; a wrong '
    'passphrase is refused and nothing changes; the right one gives back '
    'the token kept last time [1113]',
    (tester) async {
      final medium = TomMemoryBundleMedium();
      var app = await _visit(tester, medium);
      await _openUnlock(tester);
      await _submit(tester, 'first secret', again: 'first secret');
      await tester.runAsync(() async {
        expect(
          await app.tokens!.storeToken(
            const TomToken(host: 'github.com', secret: 'ghp_kept'),
          ),
          isTrue,
          reason: 'unlocked, a token is kept in the `tokens` group',
        );
      });
      final stored = await tester.runAsync(
        () => medium.readBytes(_settingsKey),
      );

      app = await _visit(tester, medium);
      expect(
        find.textContaining('Your settings in this browser are locked'),
        findsOneWidget,
        reason: 'a returning visit is told once, at start',
      );
      expect(await app.tokens!.listTokens(), isEmpty,
          reason: 'locked: nothing is read from the container');

      await _openUnlock(tester);
      expect(
        find.byKey(const Key('webwork-settings-passphrase-again')),
        findsNothing,
        reason: 'the container exists, so the dialog asks for the passphrase',
      );
      await _submit(tester, 'wrong secret');
      expect(
        find.text('That passphrase does not open your settings.'),
        findsOneWidget,
      );
      expect(
        app.settingsStorage!.state,
        WebworkSettingsStorageState.passphraseRequired,
      );
      expect(await tester.runAsync(() => medium.readBytes(_settingsKey)),
          stored, reason: 'a refused passphrase writes nothing');

      await _submit(tester, 'first secret');
      expect(
        app.settingsStorage!.state,
        WebworkSettingsStorageState.writable,
      );
      expect(
        await tester.runAsync(() => app.tokens!.listTokens()),
        const [TomTokenListing(host: 'github.com')],
        reason: 'the token kept last visit is read back from the container',
      );
    },
  );

  testWidgets(
    'KPASS2-S3: a forgotten passphrase starts fresh under a new one, the old '
    'container kept beside it, and nothing of the old settings is read '
    '[1113]',
    (tester) async {
      final medium = TomMemoryBundleMedium();
      var app = await _visit(tester, medium);
      await _openUnlock(tester);
      await _submit(tester, 'lost secret', again: 'lost secret');
      await tester.runAsync(
        () => app.tokens!.storeToken(
          const TomToken(host: 'github.com', secret: 'ghp_old'),
        ),
      );

      app = await _visit(tester, medium);
      await _openUnlock(tester);
      await tester.tap(
        find.byKey(const Key('webwork-settings-passphrase-forgotten')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('webwork-settings-start-fresh-dialog')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const Key('webwork-settings-start-fresh-confirm')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Choose a new settings passphrase'), findsOneWidget);
      await _submit(tester, 'new secret', again: 'new secret');

      expect(
        app.settingsStorage!.state,
        WebworkSettingsStorageState.writable,
      );
      expect(await tester.runAsync(() => app.tokens!.listTokens()), isEmpty);
      final files = (await tester.runAsync(medium.listFiles))!;
      expect(files, contains(_settingsKey));
      expect(
        files.where((f) => f.startsWith('$_settingsKey.locked-')),
        hasLength(1),
        reason: 'the old container is kept beside the new one',
      );
    },
  );
}
