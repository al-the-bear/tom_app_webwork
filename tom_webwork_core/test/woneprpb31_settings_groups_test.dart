/// woneprpb31 — the remaining D3 §1.2 settings groups, and the §1.4 bootstrap.
///
/// The point of this suite is **not** that four more groups work. It is that
/// adding them cost the store nothing. `scripting` was added by the same pass
/// that wrote `WebworkKdbxSettingsStore`, which is the weakest possible
/// evidence that seam S23's registry is open; four groups of three different
/// shapes — per-host entries, per-scope protected values, one-entry YAML
/// fragments — written afterwards is the real test. Group G is therefore the
/// load-bearing one: it reads the store's own source and asserts it still names
/// no group.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:kdbx/kdbx.dart' as kdbx;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

import '../tool/package_seams.dart' show stripDartComments;
import 'package:tom_webwork_testkit/memory_remote.dart';

void main() {
  final credentials = Credentials(ProtectedValue.fromString('settings-pw'));

  WebworkKdbxSettingsStore newSettings() =>
      WebworkKdbxSettingsStore.create(KdbxFormat(), credentials);

  // ───────────────────────────────────────────────────────────────────────
  group('A the `keys` group — P8 lives here', () {
    test('B31-1: the two default scopes round-trip through the store',
        () async {
      final settings = newSettings();
      final keys = WebworkKdbxKeyStore(settings);

      await keys.saveDefaultKey(
        const WebworkKeyMaterial(passphrase: 'doc-default'),
      );
      await keys.saveCollaborationDefaultKey(
        const WebworkKeyMaterial(passphrase: 'collab-default'),
      );

      expect((await keys.loadDefaultKey())!.passphrase, 'doc-default');
      expect(
        (await keys.loadCollaborationDefaultKey())!.passphrase,
        'collab-default',
      );
      // §1.2: Title = scope. Two scopes, two entries, one group.
      expect(settings.entries(WebworkKdbxKeyStore.groupName), hasLength(2));
      expect(settings.groupNames, contains(WebworkKdbxKeyStore.groupName));
    });

    test('B31-2: a per-file override is keyed by the locator, not the Title',
        () async {
      final settings = newSettings();
      final keys = WebworkKdbxKeyStore(settings);
      const locator = 'mem:/repo/handbook.webwork.kdbx';

      await keys.saveOverride(
        locator,
        const WebworkKeyMaterial(passphrase: 'per-file'),
      );

      // The entry the user sees in a password manager carries a readable
      // Title — but the lookup must not depend on it, so renaming it in
      // TomPass may not break the override.
      final entry = settings
          .entries(WebworkKdbxKeyStore.groupName)
          .singleWhere((e) => e.getString(kdbx.KdbxKeyCommon.URL) != null);
      entry.setString(kdbx.KdbxKeyCommon.TITLE, PlainValue('renamed by hand'));

      final overrides = await keys.loadOverrides();
      expect(overrides.keys, [locator]);
      expect(overrides[locator]!.passphrase, 'per-file');

      await keys.removeOverride(locator);
      expect(await keys.loadOverrides(), isEmpty);
    });

    test('B31-3: the passphrase is protected, the key-file locator is not',
        () async {
      final settings = newSettings();
      final keys = WebworkKdbxKeyStore(settings);
      await keys.saveDefaultKey(const WebworkKeyMaterial(
        passphrase: 'secret',
        keyFileLocator: 'mem:/repo/keyfile.bin',
      ));

      final entry = settings.requireEntryByTitle(
        WebworkKdbxKeyStore.groupName,
        WebworkKdbxKeyStore.documentsDefaultScope,
      );
      // D3 §1.3: the secret is a ProtectedValue. The *path* to a key file is
      // not the secret — the bytes are, and the bytes are never stored.
      expect(entry.getString(kdbx.KdbxKeyCommon.PASSWORD), isA<ProtectedValue>());
      expect(
        entry.getString(WebworkKdbxKeyStore.keyFileField),
        isA<PlainValue>(),
      );
      expect(
        (await keys.loadDefaultKey())!.keyFileLocator,
        'mem:/repo/keyfile.bin',
      );
    });

    test('B31-4: a null default key forgets the scope', () async {
      final keys = WebworkKdbxKeyStore(newSettings());
      await keys.saveDefaultKey(const WebworkKeyMaterial(passphrase: 'x'));
      await keys.saveDefaultKey(null);
      expect(await keys.loadDefaultKey(), isNull);
    });

    test('B31-5: material that states only a key-file locator is not resolvable',
        () async {
      final keys = WebworkKdbxKeyStore(newSettings());
      await keys.saveOverride(
        'mem:/a.webwork.kdbx',
        const WebworkKeyMaterial(keyFileLocator: 'mem:/k.bin'),
      );
      final material = (await keys.loadOverrides())['mem:/a.webwork.kdbx']!;
      // Not empty — it states something — but not enough to build credentials
      // from without reading the key file. The distinction is what lets the key
      // controller skip it instead of throwing at start-up.
      expect(material.isEmpty, isFalse);
      expect(material.isResolvable, isFalse);
      expect(material.toCredentials, throwsA(isA<StateError>()));
    });

    test('B31-6: with a storage backend the key-file locator resolves to bytes',
        () async {
      final remote = MemoryRemote();
      final storage = MemoryStorage(remote);
      remote.apply(
        'mem:/keys/master.bin',
        TomChangeset.singleFile(Uint8List.fromList([1, 2, 3, 4])),
        'seed',
      );

      final settings = newSettings();
      await WebworkKdbxKeyStore(settings).saveOverride(
        'mem:/a.webwork.kdbx',
        const WebworkKeyMaterial(keyFileLocator: 'mem:/keys/master.bin'),
      );

      final resolving = WebworkKdbxKeyStore(settings, keyFiles: storage);
      final material = (await resolving.loadOverrides())['mem:/a.webwork.kdbx']!;
      expect(material.keyFileBytes, [1, 2, 3, 4]);
      expect(material.isResolvable, isTrue);
    });

    test('B31-7: an unreadable key file degrades, it does not throw', () async {
      final storage = MemoryStorage(MemoryRemote());
      final settings = newSettings();
      await WebworkKdbxKeyStore(settings).saveOverride(
        'mem:/a.webwork.kdbx',
        const WebworkKeyMaterial(keyFileLocator: 'mem:/gone.bin'),
      );
      final resolving = WebworkKdbxKeyStore(settings, keyFiles: storage);
      final material = (await resolving.loadOverrides())['mem:/a.webwork.kdbx']!;
      expect(material.keyFileBytes, isNull);
      expect(material.isResolvable, isFalse);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('B the `identity` group — who an annotation is by', () {
    test('B31-8: display name and author id round-trip', () {
      final settings = newSettings();
      settings.identity = const WebworkIdentity(
        displayName: 'Alexis Kyaw',
        authorId: 'alexis',
      );
      expect(settings.identity.displayName, 'Alexis Kyaw');
      expect(settings.identity.authorId, 'alexis');
      expect(settings.entries(WebworkIdentity.groupName), hasLength(1));
    });

    test('B31-9: an absent group is the unknown identity, not an error', () {
      expect(newSettings().identity, WebworkIdentity.unknown);
      expect(WebworkIdentity.unknown.authorId, 'unknown');
    });

    test('B31-10: writing the unknown identity removes the entry', () {
      final settings = newSettings();
      settings.identity = const WebworkIdentity(
        displayName: 'A',
        authorId: 'a',
      );
      settings.identity = WebworkIdentity.unknown;
      expect(settings.entries(WebworkIdentity.groupName), isEmpty);
    });

    test('B31-11: a second entry does not make the group unreadable', () {
      // Same leniency `readFragment` applies: a container written by a build
      // with a different idea of the group still yields a value. Settings are
      // advisory, and an unreadable settings file is worse than a
      // conservatively-read one.
      final settings = newSettings();
      settings.identity = const WebworkIdentity(
        displayName: 'First',
        authorId: 'first',
      );
      settings
          .requireEntryByTitle(WebworkIdentity.groupName, 'Second')
          .setString(kdbx.KdbxKeyCommon.USER_NAME, PlainValue('second'));
      expect(settings.identity.authorId, 'first');
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('C the `locations` group — the known-repositories registry', () {
    test('B31-12: locations round-trip and are keyed by locator', () {
      final settings = newSettings();
      final locations = WebworkKdbxLocationStore(settings)
        ..put(const WebworkStorageLocation(
          displayName: 'Handbook',
          locator: 'github:al-the-bear/handbook',
        ))
        ..put(const WebworkStorageLocation(
          displayName: 'Local notes',
          locator: 'file:/Users/a/notes',
        ));

      expect(locations.locations, hasLength(2));
      expect(
        locations.locations
            .singleWhere((l) => l.locator == 'github:al-the-bear/handbook')
            .displayName,
        'Handbook',
      );

      // Two locations may share a display name; the locator is the identity.
      locations.put(const WebworkStorageLocation(
        displayName: 'Handbook',
        locator: 'file:/Users/a/notes',
      ));
      expect(locations.locations, hasLength(2));
      expect(
        locations.locations
            .singleWhere((l) => l.locator == 'file:/Users/a/notes')
            .displayName,
        'Handbook',
      );

      locations.remove('file:/Users/a/notes');
      expect(locations.locations, hasLength(1));
    });

    test('B31-13: a location holds no secret', () {
      final settings = newSettings();
      WebworkKdbxLocationStore(settings).put(const WebworkStorageLocation(
        displayName: 'Handbook',
        locator: 'github:al-the-bear/handbook',
      ));
      final entry = settings.entries(WebworkStorageLocation.groupName).single;
      expect(entry.getString(kdbx.KdbxKeyCommon.PASSWORD), isNull);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('D the roaming `preferences` group', () {
    test('B31-14: theme mode and category defaults round-trip', () {
      final settings = newSettings();
      settings.roamingPreferences = const WebworkRoamingPreferences(
        themeMode: WebworkThemeMode.dark,
        defaultCategories: ['project-alpha', 'documentation'],
      );
      final read = settings.roamingPreferences;
      expect(read.themeMode, WebworkThemeMode.dark);
      expect(read.defaultCategories, ['documentation', 'project-alpha']);
    });

    test('B31-15: the defaults encode to nothing, and nothing decodes to them',
        () {
      expect(WebworkRoamingPreferences.defaults.encode(), '');
      expect(
        WebworkRoamingPreferences.decode(null),
        WebworkRoamingPreferences.defaults,
      );
      final settings = newSettings();
      settings.roamingPreferences = WebworkRoamingPreferences.defaults;
      expect(settings.entries(WebworkRoamingPreferences.groupName), isEmpty);
    });

    test('B31-16: an unknown key is refused, as in every other group', () {
      // Consistency with `sync` and `collaboration` beats speculative
      // forward-compatibility: a group that silently drops what it cannot read
      // rewrites the user's settings the first time it saves.
      expect(
        () => WebworkRoamingPreferences.decode('themeMode: dark\nzoom: 2\n'),
        throwsA(isA<WebworkFormatException>()),
      );
      expect(
        () => WebworkRoamingPreferences.decode('themeMode: sepia\n'),
        throwsA(isA<WebworkFormatException>()),
      );
    });

    test('B31-17: the fragment is canonical', () {
      const prefs = WebworkRoamingPreferences(
        themeMode: WebworkThemeMode.light,
        defaultCategories: ['b', 'a'],
      );
      expect(prefs.encode(), WebworkRoamingPreferences.decode(prefs.encode()).encode());
      expect(prefs.encode().indexOf('defaultCategories'),
          lessThan(prefs.encode().indexOf('themeMode')));
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('E all six groups in one container', () {
    test('B31-18: they coexist and survive a save/reopen cycle', () async {
      final settings = newSettings();

      WebworkKdbxTokenStore(settings).put(const TomToken(
        host: 'github.com',
        secret: 'ghp_x',
        account: 'al-the-bear',
      ));
      await WebworkKdbxKeyStore(settings)
          .saveDefaultKey(const WebworkKeyMaterial(passphrase: 'doc-default'));
      settings.identity =
          const WebworkIdentity(displayName: 'Alexis', authorId: 'alexis');
      WebworkKdbxLocationStore(settings).put(const WebworkStorageLocation(
        displayName: 'Handbook',
        locator: 'github:al-the-bear/handbook',
      ));
      settings.roamingPreferences = const WebworkRoamingPreferences(
        themeMode: WebworkThemeMode.dark,
      );
      settings.scriptingSettings = ScriptingPermissionSet.fromMap({
        'agent': {'timeoutMs': 5000},
      });

      final bytes = Uint8List.fromList(await settings.saveBytes());
      final reopened = WebworkKdbxSettingsStore(
        await KdbxFormat().read(bytes, credentials),
      );

      expect(reopened.isSettingsContainer, isTrue);
      expect(
        reopened.groupNames,
        containsAll([
          WebworkKdbxTokenStore.groupName,
          WebworkKdbxKeyStore.groupName,
          WebworkIdentity.groupName,
          WebworkStorageLocation.groupName,
          WebworkRoamingPreferences.groupName,
          ScriptingPermissionSet.groupName,
        ]),
      );
      expect(
        (await WebworkKdbxTokenStore(reopened).tokenFor('github.com'))!.secret,
        'ghp_x',
      );
      expect(
        (await WebworkKdbxKeyStore(reopened).loadDefaultKey())!.passphrase,
        'doc-default',
      );
      expect(reopened.identity.authorId, 'alexis');
      expect(WebworkKdbxLocationStore(reopened).locations.single.displayName,
          'Handbook');
      expect(reopened.roamingPreferences.themeMode, WebworkThemeMode.dark);
      expect(
        reopened.scriptingSettings
            .forProfile(ScriptProfile.agent)
            .timeout,
        const Duration(milliseconds: 5000),
      );
    });

    test('B31-19: every §1.2 group name is declared by its own consumer', () {
      // The registry, read back. Each name is a `static const` on the type that
      // gives the group meaning — never on the store, which is the claim.
      expect(
        {
          WebworkKdbxTokenStore.groupName,
          WebworkKdbxKeyStore.groupName,
          WebworkIdentity.groupName,
          WebworkStorageLocation.groupName,
          WebworkRoamingPreferences.groupName,
          ScriptingPermissionSet.groupName,
          WebworkCollaborationSettings.groupName,
          WebworkSyncSettings.groupName,
        },
        {
          'tokens',
          'keys',
          'identity',
          'locations',
          'preferences',
          'scripting',
          'collaboration',
          'sync',
        },
      );
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('F the §1.4 bootstrap', () {
    late MemoryRemote remote;
    late MemoryStorage storage;
    const deviceLocator = 'mem:/support/device.webwork.yaml';
    const settingsLocator = 'mem:/support/settings.webwork.kdbx';

    setUp(() {
      remote = MemoryRemote();
      storage = MemoryStorage(remote);
    });

    WebworkSettingsBootstrap bootstrapWith(
      WebworkSecretStore secrets,
      WebworkKeyProvider keys,
    ) =>
        WebworkSettingsBootstrap(
          device: WebworkDeviceSettings(
            locator: deviceLocator,
            storage: storage,
          ),
          secrets: secrets,
          keys: keys,
          storage: storage,
          locator: settingsLocator,
        );

    test('B31-20: first run mints a key, records the handle, and opens',
        () async {
      final secrets = WebworkInMemorySecretStore();
      final keys = WebworkKeyProvider();
      final container = await bootstrapWith(secrets, keys).ensure();

      expect(container.hasKey, isTrue);
      final store = await container.load();
      expect(store.isSettingsContainer, isTrue);

      // The one per-device secret is in the secret store; only its handle is
      // in device settings (§1.4). Device settings hold no secret (§1.3).
      final device = WebworkDeviceSettings(
        locator: deviceLocator,
        storage: storage,
      );
      await device.load();
      final handle = device.settingsKeyHandle;
      expect(handle, isNotNull);
      final minted = await secrets.read(handle!);
      expect(minted, isNotNull);
      expect(
        utf8.decode(remote.snapshot(deviceLocator).values.single),
        isNot(contains(minted!)),
      );
    });

    test('B31-21: a minted key is not guessable', () async {
      final a = await bootstrapWith(
        WebworkInMemorySecretStore(),
        WebworkKeyProvider(),
      ).ensure();
      final secondRemote = MemoryRemote();
      storage = MemoryStorage(secondRemote);
      final b = await bootstrapWith(
        WebworkInMemorySecretStore(),
        WebworkKeyProvider(),
      ).ensure();
      expect(a.locator, b.locator);

      final secrets = WebworkInMemorySecretStore();
      await bootstrapWith(secrets, WebworkKeyProvider()).ensure();
      final device = WebworkDeviceSettings(
        locator: deviceLocator,
        storage: storage,
      );
      await device.load();
      final minted = (await secrets.read(device.settingsKeyHandle!))!;
      expect(minted.length, greaterThanOrEqualTo(32));
    });

    test('B31-22: a second run reuses the stored key and reads back the file',
        () async {
      final secrets = WebworkInMemorySecretStore();

      final first = await bootstrapWith(secrets, WebworkKeyProvider()).ensure();
      final store = await first.load();
      store.identity =
          const WebworkIdentity(displayName: 'Alexis', authorId: 'alexis');
      await first.save(message: 'first run');

      final second =
          await bootstrapWith(secrets, WebworkKeyProvider()).ensure();
      expect((await second.load()).identity.authorId, 'alexis');
      expect(remote.commits, hasLength(2)); // device settings + the container
    });

    test('B31-23: a lost secret does not silently replace the settings file',
        () async {
      final secrets = WebworkInMemorySecretStore();
      final first = await bootstrapWith(secrets, WebworkKeyProvider()).ensure();
      await first.load();
      await first.save();

      // The keychain was wiped; the handle in device settings still points at
      // nothing. The bootstrap mints again — and the *existing* container then
      // refuses to open, which is the honest outcome. An empty container
      // written over the user's settings would not be.
      await secrets.clear();
      final second =
          await bootstrapWith(secrets, WebworkKeyProvider()).ensure();
      await expectLater(
        second.load(),
        throwsA(isA<TomKeyRequiredException>()),
      );
      await expectLater(second.save(), completion(isNull));
    });

    test('B31-24: device settings preserve keys this build does not know', () async {
      final device = WebworkDeviceSettings(
        locator: deviceLocator,
        storage: storage,
      );
      await device.load();
      device['paneLayout'] = {'left': 240};
      device['someFutureKey'] = 'kept';
      await device.save();

      final reread = WebworkDeviceSettings(
        locator: deviceLocator,
        storage: storage,
      );
      await reread.load();
      expect(reread['someFutureKey'], 'kept');
      expect((reread['paneLayout'] as Map)['left'], 240);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('G the seam-S23 finding — the store still knows no group', () {
    late String source;

    setUpAll(() {
      final file = File(p.join(
        Directory.current.path,
        'lib',
        'src',
        'kdbx',
        'kdbx_settings_store.dart',
      ));
      expect(file.existsSync(), isTrue,
          reason: 'the settings store moved — this check must follow it');
      source = stripDartComments(file.readAsStringSync());
    });

    test('B31-25: no §1.2 group name appears in the store source', () {
      // Comments are stripped first, so the class doc may still *explain* the
      // registry — it is code that may not name a group.
      for (final group in const [
        'tokens',
        'keys',
        'identity',
        'locations',
        'preferences',
        'scripting',
        'collaboration',
        'sync',
        'conversion-service',
      ]) {
        expect(source, isNot(contains("'$group'")),
            reason: 'the store names the "$group" group — the registry closed');
        expect(source, isNot(contains('"$group"')),
            reason: 'the store names the "$group" group — the registry closed');
      }
    });

    test('B31-26: no group enum and no per-group switch', () {
      expect(source, isNot(matches(RegExp(r'\benum\b'))));
      expect(source, isNot(matches(RegExp(r'\bswitch\b'))));
    });

    test('B31-27: the store offers exactly the generic accessors', () {
      // Anti-vacuity for the two checks above: they would both pass on an
      // empty file. This asserts the generic surface the groups are built from
      // is still there to be built on.
      for (final member in const [
        'groupNames',
        'group(',
        'entries(',
        'entryByTitle(',
        'requireEntryByTitle(',
        'removeEntryByTitle(',
        'readFragment(',
        'writeFragment(',
      ]) {
        expect(source, contains(member));
      }
    });
  });
}
