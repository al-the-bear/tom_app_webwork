/// woneqrb9 — the standalone root over a secret store that cannot be asked.
///
/// A keychain that is locked or denied used to escape the §1.4 bootstrap as
/// the platform's own exception and take the launch with it. The root now
/// starts, says once that the secret store could not be reached, shows the
/// state in the Settings area for the whole session with a "Try again", and a
/// retry over a store that has come back leaves the session where a launch
/// over a working keychain would — including a key remembered in between,
/// which is carried into the container's `keys` group.
///
/// **Deadline.** Each container open runs a KDBX key derivation.
@Timeout(Duration(minutes: 3))
library;

// Section references: D3

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// A keychain the user can lock and unlock between calls.
class _LockableSecretStore implements TomSecretStore {
  bool locked = true;
  final entries = <String, String>{};

  void _check() {
    if (locked) {
      throw PlatformException(
        code: 'errSecInteractionNotAllowed',
        message: 'User interaction is not allowed.',
      );
    }
  }

  @override
  Future<String?> read(String handle) async {
    _check();
    return entries[handle];
  }

  @override
  Future<void> write(String handle, String secret) async {
    _check();
    entries[handle] = secret;
  }

  @override
  Future<void> delete(String handle) async {
    _check();
    entries.remove(handle);
  }
}

Future<void> _boot(
  WidgetTester tester,
  Directory dir,
  TomSecretStore secrets,
) async {
  await tester.pumpWidget(
    WebworkApp(
      key: UniqueKey(),
      auditLog: AgentMemoryAuditLog(),
      aiTransports: (_) => const [],
      secrets: secrets,
      dataDirectory: dir.path,
    ),
  );
  await tester.pumpAndSettle();
}

WebworkAppState _app(WidgetTester tester) =>
    WebworkAppState.of(tester.element(find.byType(WebworkShell)));

WebworkSettingsStorageStatus _status(WidgetTester tester) =>
    _app(tester).settingsStorage!;

/// Starts [run] in the test zone and pumps until it reports.
///
/// Not `runAsync`: the retry commits through the settings object's write
/// queue, whose tail completed in the test's fake-async zone, and a `.then`
/// on that future is propagated in *its* zone — which does not run while
/// `runAsync` holds the test. Pumping is how the launch itself completes the
/// same file IO and key derivation.
Future<T> _pumping<T>(WidgetTester tester, Future<T> Function() run) async {
  T? result;
  var done = false;
  unawaited(
    run().then((value) {
      result = value;
      done = true;
    }),
  );
  for (var i = 0; i < 1200 && !done; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(done, isTrue, reason: 'the step never reported back');
  return result as T;
}

/// How long the notice on screen stays, plus its exit animation.
Duration _noticeDuration(WidgetTester tester) =>
    tester.widget<SnackBar>(find.byType(SnackBar)).duration +
    const Duration(seconds: 1);

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('woneqrb9-app-'));
  tearDown(() => dir.deleteSync(recursive: true));

  testWidgets(
    'WONEQRB9-11: a locked keychain starts the app, says so once, and the '
    'Settings area leads with the state and a "Try again" [1005]',
    (tester) async {
      await _boot(tester, dir, _LockableSecretStore());

      // The launch happened, and the one sentence was said.
      expect(find.byType(WebworkShell), findsOneWidget);
      expect(find.byKey(const Key('webwork-app-notice')), findsOneWidget);
      expect(find.textContaining('secret store'), findsOneWidget);
      expect(find.textContaining('documents are unaffected'), findsOneWidget);
      expect(_app(tester).notices, isEmpty, reason: 'consumed on display');
      expect(_status(tester).state, WebworkSettingsStorageState.keyUnavailable);
      expect(_status(tester).canRetry, isTrue);

      // Once per episode, not per rebuild: gone after its own duration, which
      // fits its text (tomNoticeDuration).
      await tester.pump(_noticeDuration(tester));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-app-notice')), findsNothing);

      // The state that lasts, where edits are made.
      await tester.tap(find.byKey(TomAreaLayout.pinnedEntryKey(TomPinnedAreaKind.configuration)));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('webwork-settings-storage-keyUnavailable')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('webwork-settings-retry-key')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('webwork-app-notice')), findsNothing);

      // And the §7.1 device log has the line a support reader would find,
      // with the platform's code and no secret.
      final logFile = File('${dir.path}/logs/webwork.log');
      expect(logFile.existsSync(), isTrue);
      final lines = [
        for (final line in const LineSplitter().convert(
          logFile.readAsStringSync(),
        ))
          if (line.trim().isNotEmpty) jsonDecode(line) as Map<String, Object?>,
      ];
      final event = lines.singleWhere(
        (l) => l['operation'] == 'settings.key.unavailable',
      );
      expect(event['level'], 'warn');
      expect(event['step'], 'read');
      expect(event['error'], 'PlatformException');
      expect(event['code'], 'errSecInteractionNotAllowed');
      expect(event.values.join(' '), isNot(contains('User interaction')));
    },
  );

  testWidgets(
    'WONEQRB9-12: a key remembered while the store was locked is kept for '
    'the session, and "Try again" after unlocking makes the container '
    'writable with that key in it [1005]',
    (tester) async {
      final secrets = _LockableSecretStore();
      await _boot(tester, dir, secrets);
      expect(_status(tester).state, WebworkSettingsStorageState.keyUnavailable);
      // The launch's one notice, gone before the retries below, so that a
      // notice found afterwards would be theirs.
      await tester.pump(_noticeDuration(tester));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-app-notice')), findsNothing);

      // The prompt's "remember", while there is no `keys` group: held in the
      // controller's session store (the woneqrb1 shape).
      const vault = '/docs/vault.webwork.kdbx';
      const material = TomKeyMaterial(passphrase: 'correct horse');
      await tester.runAsync(
        () => _app(tester).keys.registerOverride(vault, material),
      );

      // Still locked: nothing changes, and nothing new is said.
      await _pumping(tester, () => _status(tester).retry());
      await tester.pumpAndSettle();
      expect(_status(tester).state, WebworkSettingsStorageState.keyUnavailable);
      expect(_app(tester).notices, isEmpty);
      expect(find.byKey(const Key('webwork-app-notice')), findsNothing);

      // Unlocked.
      secrets.locked = false;
      final state = await _pumping(tester, () => _status(tester).retry());
      await tester.pumpAndSettle();
      expect(state, WebworkSettingsStorageState.writable);
      expect(_status(tester).state, WebworkSettingsStorageState.writable);
      expect(secrets.entries, hasLength(1));

      // A write lands now.
      expect(
        await _pumping(
          tester,
          () => _app(tester).preferences.apply(
            const WebworkRoamingPreferences(themeMode: WebworkThemeMode.dark),
          ),
        ),
        isTrue,
      );

      // And the key remembered during the outage is in the container: a
      // second settings object over the same directory and keychain reads
      // it back.
      final overrides = await tester.runAsync(() async {
        final again = await WebworkAppSettings.local(
          keys: TomKdbxKeyProvider(),
          secrets: secrets,
          directory: dir.path,
        );
        await again.hydrate();
        expect(again.storageState, WebworkSettingsStorageState.writable);
        expect(again.preferences.themeMode, WebworkThemeMode.dark);
        return again.keyStore!.loadOverrides();
      });
      expect(overrides!.keys, contains(vault));
    },
  );
}
