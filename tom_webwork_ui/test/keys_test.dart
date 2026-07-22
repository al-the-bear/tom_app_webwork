/// swd20 — P8 key flow (spec_app_shell §4.2): key material → kdbx credentials,
/// the in-memory key store, and controller hydrate / override registration.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const locator = '/docs/secret.webwork.kdbx';

void main() {
  group('WebworkKeyMaterial', () {
    test('empty material is detected and refuses to build credentials', () {
      const empty = WebworkKeyMaterial();
      expect(empty.isEmpty, isTrue);
      expect(() => empty.toCredentials(), throwsArgumentError);
    });

    test('a blank passphrase with no key file counts as empty', () {
      const blank = WebworkKeyMaterial(passphrase: '');
      expect(blank.isEmpty, isTrue);
    });

    test('a passphrase builds credentials', () {
      const material = WebworkKeyMaterial(passphrase: 'hunter2');
      expect(material.isEmpty, isFalse);
      expect(material.toCredentials(), isA<Credentials>());
    });

    test('a key file alone builds credentials', () {
      final material = WebworkKeyMaterial(
        keyFileBytes: Uint8List.fromList([1, 2, 3, 4]),
      );
      expect(material.isEmpty, isFalse);
      expect(material.toCredentials(), isA<Credentials>());
    });
  });

  group('InMemoryWebworkKeyStore', () {
    test('stores and clears the default key', () async {
      final store = InMemoryWebworkKeyStore();
      expect(await store.loadDefaultKey(), isNull);
      await store.saveDefaultKey(const WebworkKeyMaterial(passphrase: 'd'));
      expect((await store.loadDefaultKey())!.passphrase, 'd');
      await store.saveDefaultKey(null);
      expect(await store.loadDefaultKey(), isNull);
    });

    test('stores and removes per-file overrides', () async {
      final store = InMemoryWebworkKeyStore();
      await store.saveOverride(
          locator, const WebworkKeyMaterial(passphrase: 'x'));
      expect((await store.loadOverrides())[locator]!.passphrase, 'x');
      await store.removeOverride(locator);
      expect(await store.loadOverrides(), isEmpty);
    });
  });

  group('WebworkKeyController', () {
    test('hydrate loads the default key and overrides into the provider',
        () async {
      final store = InMemoryWebworkKeyStore();
      await store.saveDefaultKey(const WebworkKeyMaterial(passphrase: 'root'));
      await store.saveOverride(
          locator, const WebworkKeyMaterial(passphrase: 'file'));

      final provider = WebworkKeyProvider();
      final controller =
          WebworkKeyController(provider: provider, store: store);
      await controller.hydrate();

      expect(provider.defaultKey, isNotNull);
      expect(provider.hasOverrideFor(locator), isTrue);
    });

    test('registerOverride with remember persists to the store', () async {
      final store = InMemoryWebworkKeyStore();
      final provider = WebworkKeyProvider();
      final controller =
          WebworkKeyController(provider: provider, store: store);

      await controller.registerOverride(
          locator, const WebworkKeyMaterial(passphrase: 'file'),
          remember: true);

      expect(provider.hasOverrideFor(locator), isTrue);
      expect((await store.loadOverrides()).containsKey(locator), isTrue);
    });

    test('registerOverride without remember stays session-only', () async {
      final store = InMemoryWebworkKeyStore();
      final provider = WebworkKeyProvider();
      final controller =
          WebworkKeyController(provider: provider, store: store);

      await controller.registerOverride(
          locator, const WebworkKeyMaterial(passphrase: 'file'),
          remember: false);

      expect(provider.hasOverrideFor(locator), isTrue);
      expect(await store.loadOverrides(), isEmpty);
    });

    test('forgetOverride clears the persisted override', () async {
      final store = InMemoryWebworkKeyStore();
      final provider = WebworkKeyProvider();
      final controller =
          WebworkKeyController(provider: provider, store: store);
      await controller.registerOverride(
          locator, const WebworkKeyMaterial(passphrase: 'file'));

      await controller.forgetOverride(locator);
      expect(await store.loadOverrides(), isEmpty);
    });
  });
}
