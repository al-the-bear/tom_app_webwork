/// woneprpc115 — the `locations` group acquires a consumer.
///
/// It was the only one of the six wave-1 D3 §1.2 groups with a store and
/// nothing calling it: `tokens` is read by the backends, `keys` by the P8
/// controller, `identity` and `preferences` by this root, `sync`,
/// `collaboration` and `scripting` by their own settings types. A group that
/// round-trips and is never read is a feature that exists in the file format
/// and nowhere else.
///
/// Three properties the store itself declares are pinned here at the level the
/// product actually uses them, because each is a rule a plausible
/// implementation breaks:
///
///  * a location is keyed by **URL and never by Title** — a `notes`
///    repository and a `notes` folder are not a mistake;
///  * a location entry carries **no Password** — the credential is a `tokens`
///    entry keyed by host, and a second home for a secret is a second thing
///    for D3 §1.3 to defend;
///  * **forgetting a location touches nothing stored at it** — the group is a
///    list of places the shell offers, not an access-control list.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kdbx/kdbx.dart';
import 'package:tom_webwork_app/src/app_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('webwork-loc-'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<WebworkAppSettings> open(InMemoryWebworkSecretStore secrets) =>
      WebworkAppSettings.local(
        keys: WebworkKeyProvider(),
        secrets: secrets,
        directory: dir.path,
      );

  // ───────────────────────────────────────────────────────────────────────
  group('L1 a registered location survives a relaunch', () {
    test('WONEPRPC115-L1: registering writes the group; hydrate reads it back '
        '[0923]', () async {
      final secrets = InMemoryWebworkSecretStore();
      final settings = await open(secrets);

      expect(settings.locations, isEmpty, reason: 'nothing on a first run');
      expect(
        await settings.register(const WebworkStorageLocation(
            displayName: 'Handbook', locator: 'github:acme/handbook')),
        isTrue,
      );
      // In effect immediately, whether or not the write landed — the rule
      // every group here follows.
      expect(settings.locations.single.locator, 'github:acme/handbook');

      final relaunched = await open(secrets);
      await relaunched.hydrate();
      expect(relaunched.locations.single.displayName, 'Handbook');
      expect(relaunched.locations.single.locator, 'github:acme/handbook');
    });

    test('WONEPRPC115-L2: the key is the URL, so two places may share a name '
        '[0923]', () async {
      // A user with a `notes` repository and a `notes` folder is not making a
      // mistake. Keying on the display name would silently merge them, and the
      // one that lost would be whichever was registered first.
      final secrets = InMemoryWebworkSecretStore();
      final settings = await open(secrets);

      await settings.register(const WebworkStorageLocation(
          displayName: 'notes', locator: 'github:acme/notes'));
      await settings.register(const WebworkStorageLocation(
          displayName: 'notes', locator: '/Users/ada/notes'));

      final relaunched = await open(secrets);
      await relaunched.hydrate();
      expect(
        relaunched.locations.map((l) => l.locator).toSet(),
        {'github:acme/notes', '/Users/ada/notes'},
      );
    });

    test('WONEPRPC115-L3: re-registering the same URL replaces, never '
        'duplicates [0923]', () async {
      final secrets = InMemoryWebworkSecretStore();
      final settings = await open(secrets);

      await settings.register(const WebworkStorageLocation(
          displayName: 'old', locator: 'github:acme/handbook'));
      await settings.register(const WebworkStorageLocation(
          displayName: 'new', locator: 'github:acme/handbook'));

      expect(settings.locations, hasLength(1));
      final relaunched = await open(secrets);
      await relaunched.hydrate();
      expect(relaunched.locations.single.displayName, 'new');
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('L2 what a location entry may not carry', () {
    test('WONEPRPC115-L4: no Password reaches the entry [0923]', () async {
      // The credential for a location is a `tokens` entry keyed by host.
      // Copying it here would give a secret a second home for §1.3 to defend,
      // and a second home is where the copies diverge after a revocation.
      final secrets = InMemoryWebworkSecretStore();
      final settings = await open(secrets);
      await settings.register(const WebworkStorageLocation(
          displayName: 'Handbook', locator: 'github:acme/handbook'));

      final relaunched = await open(secrets);
      final store = await relaunched.container.load();
      final entries = store.entries(WebworkStorageLocation.groupName).toList();
      expect(entries, hasLength(1));
      expect(entries.single.getString(KdbxKeyCommon.PASSWORD)?.getText(),
          anyOf(isNull, isEmpty));
      expect(entries.single.getString(KdbxKeyCommon.URL)!.getText(),
          'github:acme/handbook');
    });

    test('WONEPRPC115-L5: an entry with no URL is skipped, not reported '
        '[0923]', () async {
      // Somebody with a password manager can add an entry to this group by
      // hand. A malformed one should cost them a missing row, not an error
      // dialog on a launch that is otherwise fine.
      final secrets = InMemoryWebworkSecretStore();
      final settings = await open(secrets);
      await settings.register(const WebworkStorageLocation(
          displayName: 'Handbook', locator: 'github:acme/handbook'));

      // Reach past the store and make the hand-edit.
      final store = await settings.container.load();
      final group = store.group(WebworkStorageLocation.groupName);
      final orphan = KdbxEntry.create(store.file, group);
      group.addEntry(orphan);
      orphan.setString(KdbxKeyCommon.TITLE, PlainValue('typed by hand'));
      await settings.container.save();

      final relaunched = await open(secrets);
      await relaunched.hydrate();
      expect(relaunched.locations, hasLength(1));
      expect(relaunched.locations.single.locator, 'github:acme/handbook');
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('L3 forgetting is not deleting', () {
    test('WONEPRPC115-L6: forgetting a location leaves what is stored at it '
        '[0923]', () async {
      final secrets = InMemoryWebworkSecretStore();
      final settings = await open(secrets);

      // Something really stored *at* the location.
      final folder = Directory('${dir.path}/handbook')..createSync();
      File('${folder.path}/webwork.yaml').writeAsStringSync('webwork: {}\n');

      await settings.register(WebworkStorageLocation(
          displayName: 'Handbook', locator: folder.path));
      expect(await settings.forget(folder.path), isTrue);

      expect(settings.locations, isEmpty);
      expect(File('${folder.path}/webwork.yaml').existsSync(), isTrue,
          reason: 'the group is a list of places the shell offers, not a list '
              'of places the user is allowed to open');

      final relaunched = await open(secrets);
      await relaunched.hydrate();
      expect(relaunched.locations, isEmpty);
    });

    test('WONEPRPC115-L7: forgetting one nobody registered is not an error '
        '[0923]', () async {
      final settings = await open(InMemoryWebworkSecretStore());
      expect(await settings.forget('github:acme/nowhere'), isTrue);
      expect(settings.locations, isEmpty);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('L4 a build that persists nothing still remembers for the session',
      () {
    test('WONEPRPC115-L8: the in-memory registry reports every write as '
        'unsaved [0923]', () async {
      // The browser root (D3 §5). "Registered for this session" is the
      // truthful answer; a registry that returned true would be claiming
      // something the platform cannot do.
      final registry = InMemoryWebworkLocationRegistry();

      expect(
        await registry.register(const WebworkStorageLocation(
            displayName: 'Handbook', locator: 'github:acme/handbook')),
        isFalse,
      );
      expect(registry.locations.single.locator, 'github:acme/handbook');

      // Still keyed by locator, and still replacing rather than duplicating.
      await registry.register(const WebworkStorageLocation(
          displayName: 'renamed', locator: 'github:acme/handbook'));
      expect(registry.locations, hasLength(1));
      expect(registry.locations.single.displayName, 'renamed');

      expect(await registry.forget('github:acme/handbook'), isFalse);
      expect(registry.locations, isEmpty);
    });
  });
}
