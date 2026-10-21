/// woneprpc113 — a settings container that will not open, said out loud.
///
/// The D3 §1.4 bootstrap is designed to **survive** a wiped or migrated
/// keychain, and it does: it re-mints a secret under the *same* handle (so a
/// restored keychain can still recover), and refuses to write over the
/// container it can no longer read. What it did not do was say so. Both of
/// `hydrate`'s exits returned silently, so survival was indistinguishable from
/// a fresh install — the theme reverts, the identity is unknown, the
/// collaboration pin is gone, the sync cadence resets, and nothing anywhere
/// tells the user that the settings are still on disk and still theirs.
///
/// That is the failure this suite pins. The recoverable case is exactly the one
/// where doing nothing is the right move, and a user who cannot tell it from a
/// reset will do something else instead.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// A secret store that has forgotten everything — a keychain wiped by an OS
/// reinstall, or a profile migrated to a new machine.
class WipedSecretStore implements TomSecretStore {
  final List<String> written = [];

  @override
  Future<String?> read(String handle) async => null;

  @override
  Future<void> write(String handle, String secret) async => written.add(handle);

  @override
  Future<void> delete(String handle) async {}
}

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('webwork-locked-'));
  tearDown(() => dir.deleteSync(recursive: true));

  String containerPath() => '${dir.path}/$webworkSettingsFileName';

  /// Writes a real container with a real setting in it, then returns its bytes.
  Future<List<int>> seedContainer(TomInMemorySecretStore secrets) async {
    final settings = await WebworkAppSettings.local(
      keys: TomKdbxKeyProvider(),
      secrets: secrets,
      directory: dir.path,
    );
    expect(
      await settings.persistIdentity(
        const TomIdentity(displayName: 'Ada L', authorId: 'ada'),
      ),
      isTrue,
    );
    return File(containerPath()).readAsBytesSync();
  }

  // ───────────────────────────────────────────────────────────────────────
  group('L1 the container says why it did not open', () {
    test('WONEPRPC113-L1: a wiped keychain is reported as locked, and the '
        'container is left alone [0923]', () async {
      final secrets = TomInMemorySecretStore();
      final before = await seedContainer(secrets);

      // The keychain is gone. The handle in `device.webwork.yaml` survives —
      // that is deliberate (a restored keychain must still recover) — so the
      // bootstrap mints a *new* secret under the *same* handle, and the
      // existing file no longer opens.
      final log = TomInMemoryDiagnostics();
      final settings = await WebworkAppSettings.local(
        keys: TomKdbxKeyProvider(),
        secrets: WipedSecretStore(),
        directory: dir.path,
        diagnostics: log,
      );
      await settings.hydrate();

      // (a) The diagnostic, with the locked operation and the locator.
      final locked = log.events
          .where((e) => e.operation == 'settings.container.locked')
          .toList();
      expect(locked, hasLength(1));
      expect(locked.single.fields['locator'], containerPath());
      expect(locked.single.level, TomDiagnosticLevel.warn);

      // (b) The container is byte-identical. `_persist` fails closed, so a
      // session running on defaults never writes those defaults back over the
      // settings it could not read.
      expect(File(containerPath()).readAsBytesSync(), before);

      // And the groups really did revert — which is the symptom the notice
      // exists to explain, not a thing to be fixed.
      expect(settings.identity.isUnknown, isTrue);
    });

    test('WONEPRPC113-L2: the sentence names the settings and exonerates the '
        'documents [0923]', () async {
      final secrets = TomInMemorySecretStore();
      await seedContainer(secrets);

      final settings = await WebworkAppSettings.local(
        keys: TomKdbxKeyProvider(),
        secrets: WipedSecretStore(),
        directory: dir.path,
        diagnostics: TomInMemoryDiagnostics(),
      );
      await settings.hydrate();

      final notices = settings.takeNotices();
      expect(notices, hasLength(1));
      // The one fact that stops a user panicking about the wrong thing: P8
      // keys are the documents' own, so nothing a document holds is at risk.
      expect(notices.single.message, contains('documents are unaffected'));
      expect(notices.single.operation, 'settings.container.locked');
      // Taken means taken — a notice re-offered is a notice shown twice.
      expect(settings.takeNotices(), isEmpty);
    });

    test('WONEPRPC113-L3: an unreadable location is reported too, and '
        'distinguishably [0923]', () async {
      // Surfaced as well as logged, although the item asked only for the
      // locked case: from the user's seat the two are the same event — every
      // setting has reverted — and the operation is what tells them apart in
      // the log.
      final locator =
          '${dir.path}/nope/'
          '$webworkSettingsFileName';
      final settings = WebworkAppSettings(
        TomKdbxSettingsContainer(
          locator: locator,
          storage: const _RefusingStorage(),
          keys: TomKdbxKeyProvider()
            ..setKeyFor(locator, Credentials(ProtectedValue.fromString('x'))),
          namespace: webworkSettingsNamespace,
        ),
        device: TomDeviceSettings(
          locator: '${dir.path}/${WebworkDeviceKeys.fileName}',
          storage: const TomLocalFileSystemStorage(),
        ),
        diagnostics: TomInMemoryDiagnostics(),
      );
      await settings.hydrate();

      final notices = settings.takeNotices();
      expect(notices, hasLength(1));
      expect(notices.single.operation, 'settings.container.unreadable');
      expect(notices.single.message, contains('documents are unaffected'));
    });

    test('WONEPRPC113-L4: a refused write is recorded, since the snack bar is '
        'gone long before the complaint arrives [0923]', () async {
      final secrets = TomInMemorySecretStore();
      final before = await seedContainer(secrets);

      final log = TomInMemoryDiagnostics();
      final settings = await WebworkAppSettings.local(
        keys: TomKdbxKeyProvider(),
        secrets: WipedSecretStore(),
        directory: dir.path,
        diagnostics: log,
      );
      await settings.hydrate();

      expect(await settings.persistSync(WebworkSyncSettings.defaults), isFalse);
      final refused = log.events
          .where((e) => e.operation == 'settings.write.locked')
          .toList();
      expect(refused, hasLength(1));
      expect(refused.single.fields['action'], 'Update sync settings');
      // Fails closed, which is the whole reason the locked case is
      // recoverable: the file the user still holds a key for somewhere is
      // never replaced.
      expect(File(containerPath()).readAsBytesSync(), before);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('L2 the user is told, once', () {
    testWidgets('WONEPRPC113-L5: a launch over a locked container raises the '
        'notice, and only once [0923]', (tester) async {
      final secrets = TomInMemorySecretStore();
      await seedContainer(secrets);

      await tester.pumpWidget(
        WebworkApp(
          auditLog: AgentMemoryAuditLog(),
          aiTransports: (_) => const [],
          secrets: WipedSecretStore(),
          dataDirectory: dir.path,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-app-notice')), findsOneWidget);
      expect(find.textContaining('documents are unaffected'), findsOneWidget);

      // (c) Once per launch, not per rebuild. Consumed on display, so the
      // queue has nothing to re-offer however many frames go by.
      final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
      expect(app.notices, isEmpty);

      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-app-notice')), findsNothing);
    });

    testWidgets('WONEPRPC113-L6: and the event reached the §7.1 device log '
        '[0923]', (tester) async {
      // End to end, through the sink the app builds for itself rather than one
      // a test handed it — so this is the line a support reader would actually
      // find.
      final secrets = TomInMemorySecretStore();
      await seedContainer(secrets);

      await tester.pumpWidget(
        WebworkApp(
          auditLog: AgentMemoryAuditLog(),
          aiTransports: (_) => const [],
          secrets: WipedSecretStore(),
          dataDirectory: dir.path,
        ),
      );
      await tester.pumpAndSettle();

      final logFile = File('${dir.path}/logs/webwork.log');
      expect(logFile.existsSync(), isTrue);
      final operations = [
        for (final line in const LineSplitter().convert(
          logFile.readAsStringSync(),
        ))
          if (line.trim().isNotEmpty)
            (jsonDecode(line) as Map<String, Object?>)['operation'],
      ];
      expect(operations, contains('settings.container.locked'));
    });

    testWidgets('WONEPRPC113-L8: a notice reported before the shell exists is '
        'still shown [0923]', (tester) async {
      // The mount-time drain, and why it is there. This root happens to
      // hydrate asynchronously, so the shell is always listening by the time a
      // settings notice is pushed — but a root that reported one *before*
      // pumping would otherwise notify a listener that does not exist yet and
      // lose it for the session. That is not hypothetical: it is the exact
      // failure the D11 §4.1 and D13 §8 drains in this widget were added for,
      // and a queue with only a listener path would reintroduce it the day a
      // second composition root reports something during its own build.
      final keys = WebworkKeyController(
        provider: TomKdbxKeyProvider(),
        store: TomInMemoryKeyStore(),
      );
      final app = WebworkAppState(
        workspace: WebworkWorkspaceController(),
        lifecycle: WebworkLifecycleController(
          keys: keys,
          backends: const [TomLocalFileSystemStorage()],
        ),
        keys: keys,
      );
      addTearDown(app.dispose);

      app.reportNotice(
        TomDiagnosticNotice(
          operation: 'settings.container.locked',
          fields: const {'locator': 'settings.webwork.kdbx'},
          message:
              'Your settings could not be opened. '
              'Your documents are unaffected.',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: WebworkAppScope(
            state: app,
            child: const Scaffold(body: SafeArea(child: WebworkShell())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-app-notice')), findsOneWidget);
      expect(app.notices, isEmpty);
    });

    testWidgets('WONEPRPC113-L7: a launch whose keychain is intact says '
        'nothing at all [0923]', (tester) async {
      // The other half of "once": a notice that also fires on the ordinary
      // path is one a user learns to dismiss unread, and this is the path
      // every launch takes.
      final secrets = TomInMemorySecretStore();
      await seedContainer(secrets);

      await tester.pumpWidget(
        WebworkApp(
          auditLog: AgentMemoryAuditLog(),
          aiTransports: (_) => const [],
          secrets: secrets,
          dataDirectory: dir.path,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-app-notice')), findsNothing);
      final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
      expect(app.notices, isEmpty);
      // And the settings really were read, so the silence is the good kind.
      expect(app.annotations!.identity.authorId, 'ada');
    });
  });
}

/// Storage that cannot be read from — a device path that has gone away.
class _RefusingStorage implements TomStorage {
  const _RefusingStorage();

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw const TomStorageException(
        'settings',
        'the location is unreachable',
      );
}
