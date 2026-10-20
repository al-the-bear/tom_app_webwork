/// woneprpb31 — Webwork's D3 §1.2 settings groups over `tom_kdbx_store`'s
/// settings container.
///
/// The point of this suite is **not** that the groups work. It is that adding
/// them cost the store nothing: the store is `tom_kdbx_store`'s and knows no
/// Webwork group, so group G reads its source and asserts it still names none.
/// The store's own groups (`keys`, `identity`, `locations`) and its bootstrap
/// are held by that package's suite (KDBX-GROUPS-*, KDBX-BOOT-*).
library;

import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

import '../tool/package_seams.dart' show stripDartComments;

void main() {
  final credentials = Credentials(ProtectedValue.fromString('settings-pw'));

  TomKdbxSettingsStore newSettings() =>
      TomKdbxSettingsStore.create(
        KdbxFormat(),
        credentials,
        namespace: webworkSettingsNamespace,
      );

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

      TomKdbxTokenStore(settings).put(const TomToken(
        host: 'github.com',
        secret: 'ghp_x',
        account: 'al-the-bear',
      ));
      await TomKdbxKeyStore(settings)
          .saveDefaultKey(const TomKeyMaterial(passphrase: 'doc-default'));
      settings.identity =
          const TomIdentity(displayName: 'Alexis', authorId: 'alexis');
      TomKdbxLocationStore(settings).put(const TomStorageLocation(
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
      final reopened = TomKdbxSettingsStore(
        await KdbxFormat().read(bytes, credentials),
        namespace: webworkSettingsNamespace,
      );

      expect(reopened.isSettingsContainer, isTrue);
      expect(
        reopened.groupNames,
        containsAll([
          TomKdbxTokenStore.groupName,
          TomKdbxKeyStore.groupName,
          TomIdentity.groupName,
          TomStorageLocation.groupName,
          WebworkRoamingPreferences.groupName,
          ScriptingPermissionSet.groupName,
        ]),
      );
      expect(
        (await TomKdbxTokenStore(reopened).tokenFor('github.com'))!.secret,
        'ghp_x',
      );
      expect(
        (await TomKdbxKeyStore(reopened).loadDefaultKey())!.passphrase,
        'doc-default',
      );
      expect(reopened.identity.authorId, 'alexis');
      expect(TomKdbxLocationStore(reopened).locations.single.displayName,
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
          TomKdbxTokenStore.groupName,
          TomKdbxKeyStore.groupName,
          TomIdentity.groupName,
          TomStorageLocation.groupName,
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
  group('G the seam-S23 finding — the store still knows no group', () {
    late String source;

    setUpAll(() async {
      // The store is tom_kdbx_store's; its source is found where the package
      // resolves.
      final barrel = File.fromUri((await Isolate.resolvePackageUri(
        Uri.parse('package:tom_kdbx_store/tom_kdbx_store.dart'),
      ))!);
      final file = File(p.join(barrel.parent.path, 'src', 'settings_store.dart'));
      expect(file.existsSync(), isTrue,
          reason: 'the settings store moved — this check must follow it');
      source = stripDartComments(file.readAsStringSync());
    });

    test('B31-25: no Webwork §1.2 group name appears in the store source '
        '(tom_kdbx_store holds its own groups to the same rule)', () {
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
  });
}
