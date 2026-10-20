/// woneqrb9 — a secret store that cannot be asked is a settings state, not a
/// crash.
///
/// WONEQR36-B24 pinned that a keychain failure is not swallowed by the store;
/// this suite pins what the bootstrap above it does with the failure. Against
/// flutter_secure_storage's method channel, answered here, a read that throws
/// and separately a write that throws each leave `WebworkAppSettings` in
/// `keyUnavailable`, with one `settings.key.unavailable` event carrying the
/// step, the failure's type and the platform's code — and never the secret —
/// and one queued notice. "Try again" after the channel recovers returns the
/// container to writable, and the `keys` group that was null while the store
/// was down exists afterwards, which is what lets a key remembered in the
/// meantime be carried into it.
///
/// **Deadline.** Each container open runs a KDBX key derivation.
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_reusable_ui/desktop.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _secureChannel =
    MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

/// What a locked login keychain answers through the plugin.
const _deniedCode = 'errSecInteractionNotAllowed';

/// The keychain as the test plays it: a map, with each call refusable.
class _Keychain {
  final entries = <String, String>{};
  bool readFails = false;
  bool writeFails = false;

  /// Every value a write was asked to store, refused or not — the secrets the
  /// log must not contain.
  final offered = <String>[];

  Future<Object?> handle(MethodCall call) async {
    final args = (call.arguments as Map).cast<String, Object?>();
    switch (call.method) {
      case 'read':
        if (readFails) {
          throw PlatformException(
              code: _deniedCode, message: 'User interaction is not allowed.');
        }
        return entries[args['key']! as String];
      case 'write':
        offered.add(args['value']! as String);
        if (writeFails) {
          throw PlatformException(
              code: _deniedCode, message: 'User interaction is not allowed.');
        }
        entries[args['key']! as String] = args['value']! as String;
        return null;
      case 'delete':
        entries.remove(args['key']);
        return null;
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late _Keychain keychain;
  late Directory dir;
  late TomInMemoryDiagnostics log;

  setUp(() {
    keychain = _Keychain();
    messenger.setMockMethodCallHandler(_secureChannel, keychain.handle);
    dir = Directory.systemTemp.createTempSync('woneqrb9-');
    log = TomInMemoryDiagnostics();
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(_secureChannel, null);
    dir.deleteSync(recursive: true);
  });

  Future<WebworkAppSettings> open() async {
    final settings = await WebworkAppSettings.local(
      keys: WebworkKeyProvider(),
      secrets: const TomPlatformSecretStore(
        keyPrefix: webworkSecretKeyPrefix,
        storage: FlutterSecureStorage(),
      ),
      directory: dir.path,
      diagnostics: log,
    );
    await settings.hydrate();
    return settings;
  }

  List<TomDiagnosticEvent> unavailable() => [
        for (final e in log.events)
          if (e.operation == 'settings.key.unavailable') e,
      ];

  /// Everything the log and the notices say, as text, for the "no secret"
  /// check.
  String everythingSaid(WebworkAppSettings settings) => [
        for (final e in log.events) jsonEncode(e.fields),
        for (final n in settings.notices) '${n.message} ${jsonEncode(n.fields)}',
      ].join('\n');

  test('WONEQRB9-5: a read the keychain refuses leaves the container in '
      'keyUnavailable, logged with the step, the type and the code [1005]',
      () async {
    keychain.readFails = true;
    final settings = await open();

    expect(settings.storageState, WebworkSettingsStorageState.keyUnavailable);
    final events = unavailable();
    expect(events, hasLength(1));
    expect(events.single.level, TomDiagnosticLevel.warn);
    expect(events.single.fields, {
      'locator': '${dir.path}/${WebworkSettingsContainer.fileName}',
      'step': 'read',
      'error': 'PlatformException',
      'code': _deniedCode,
    });
    // The keychain's prose is not a field: §7.1 keeps the structural facts.
    expect(jsonEncode(events.single.fields),
        isNot(contains('User interaction')));

    // Said once, and said with the fact that stops a user acting on the
    // wrong problem.
    final notices = settings.takeNotices();
    expect(notices, hasLength(1));
    expect(notices.single.operation, 'settings.key.unavailable');
    expect(notices.single.message, contains('secret store'));
    expect(notices.single.message, contains('documents are unaffected'));
    expect(settings.takeNotices(), isEmpty);

    // Nothing was minted over a read that failed; the store was never asked
    // to keep anything.
    expect(keychain.offered, isEmpty);
    expect(settings.keyStore, isNull,
        reason: 'no key, so no `keys` group: the controller keeps its '
            'session store (woneqrb1)');
    // A write this session is applied and reported unsaved, like every other
    // write without a key — and the container is not created.
    expect(await settings.persistSync(WebworkSyncSettings.defaults), isFalse);
    expect(
      File('${dir.path}/${WebworkSettingsContainer.fileName}').existsSync(),
      isFalse,
    );
  });

  test('WONEQRB9-6: a write the keychain refuses is the same state, and the '
      'secret it refused appears nowhere in what was logged or said [1005]',
      () async {
    keychain.writeFails = true;
    final settings = await open();

    expect(settings.storageState, WebworkSettingsStorageState.keyUnavailable);
    final events = unavailable();
    expect(events, hasLength(1));
    expect(events.single.fields['step'], 'write');
    expect(events.single.fields['error'], 'PlatformException');
    expect(events.single.fields['code'], _deniedCode);

    // The bootstrap minted a secret and offered it to the store. It is the
    // one thing this path must not leak.
    expect(keychain.offered, hasLength(1));
    final secret = keychain.offered.single;
    expect(secret, isNotEmpty);
    expect(everythingSaid(settings), isNot(contains(secret)));
    expect(settings.notices, hasLength(1));
  });

  test('WONEQRB9-7: "Try again" after the keychain recovers returns to '
      'writable; a retry that still fails logs again but says nothing new '
      '[1005]', () async {
    keychain.readFails = true;
    final settings = await open();
    expect(settings.storageState, WebworkSettingsStorageState.keyUnavailable);
    expect(settings.takeNotices(), hasLength(1));

    // Still refused: the same episode, so no second sentence — the person
    // who pressed the button is looking at the banner. The log has the line.
    await settings.retryBootstrap();
    expect(settings.storageState, WebworkSettingsStorageState.keyUnavailable);
    expect(unavailable(), hasLength(2));
    expect(settings.takeNotices(), isEmpty);

    // Unlocked.
    keychain.readFails = false;
    await settings.retryBootstrap();
    expect(settings.storageState, WebworkSettingsStorageState.writable);
    expect(unavailable(), hasLength(2), reason: 'success logs no failure');
    expect(settings.takeNotices(), isEmpty);
    // The one secret a device holds is now in the keychain under the handle
    // the device file records, and a write lands.
    expect(keychain.entries.keys.single,
        startsWith(webworkSecretKeyPrefix));
    expect(
      await settings.persistIdentity(
          const TomIdentity(displayName: 'Ada L', authorId: 'ada')),
      isTrue,
    );
    // A second launch over the recovered keychain reads it back: the retry
    // left the device where a launch over a working keychain would.
    final again = await open();
    expect(again.storageState, WebworkSettingsStorageState.writable);
    expect(again.identity.authorId, 'ada');
    expect(unavailable(), hasLength(2));
  });

  test('WONEQRB9-8: a key remembered while the store was down is kept for '
      'the session and carried into the `keys` group by the retry [1005]',
      () async {
    keychain.readFails = true;
    final settings = await open();
    // The decision this pins: with no key there is no `keys` group, so the
    // controller keeps its in-session store and the prompt reports
    // "remembered for this session" — the shape woneqrb1 gave early keys.
    expect(settings.keyStore, isNull);
    final controller = WebworkKeyController(
      provider: WebworkKeyProvider(),
      store: TomInMemoryKeyStore(),
    );
    const material = TomKeyMaterial(passphrase: 'correct horse');
    await controller.registerOverride('/docs/vault.webwork.kdbx', material);

    keychain.readFails = false;
    await settings.retryBootstrap();
    expect(settings.storageState, WebworkSettingsStorageState.writable);
    final group = settings.keyStore;
    expect(group, isNotNull);
    // What the roots do after a retry: adopt the group, which carries the
    // session's keys into it and commits them.
    await controller.adoptStore(group!);

    final relaunched = await open();
    final overrides = await relaunched.keyStore!.loadOverrides();
    expect(overrides.keys, contains('/docs/vault.webwork.kdbx'));
  });
}
