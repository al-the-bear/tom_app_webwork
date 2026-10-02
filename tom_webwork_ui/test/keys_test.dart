/// swd20 — P8 key flow (spec_app_shell §4.2): key material → kdbx credentials,
/// the in-memory key store, and controller hydrate / override registration.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const locator = '/docs/secret.webwork.kdbx';

void main() {
  group('WebworkKeyMaterial', () {
    test('empty material is detected and refuses to build credentials', () {
      const empty = WebworkKeyMaterial();
      expect(empty.isEmpty, isTrue);
      expect(empty.isResolvable, isFalse);
      // A `StateError`, not an `ArgumentError`: the call takes no arguments,
      // and what forbids it is the receiver's own state.
      expect(() => empty.toCredentials(), throwsStateError);
    });

    test('a named but unread key file is not empty and not resolvable', () {
      // The shape the `keys` group reads back: D3 §1.3 stores the *path*, never
      // the bytes, so material loaded from settings routinely names a key file
      // it has not opened. Keeping this apart from `isEmpty` is what lets
      // `hydrate` skip such an entry instead of throwing on it.
      const named = WebworkKeyMaterial(keyFileLocator: '/keys/doc.key');
      expect(named.isEmpty, isFalse);
      expect(named.isResolvable, isFalse);
      expect(() => named.toCredentials(), throwsStateError);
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

  group('WebworkInMemoryKeyStore', () {
    test('stores and clears the default key', () async {
      final store = WebworkInMemoryKeyStore();
      expect(await store.loadDefaultKey(), isNull);
      await store.saveDefaultKey(const WebworkKeyMaterial(passphrase: 'd'));
      expect((await store.loadDefaultKey())!.passphrase, 'd');
      await store.saveDefaultKey(null);
      expect(await store.loadDefaultKey(), isNull);
    });

    test('stores and removes per-file overrides', () async {
      final store = WebworkInMemoryKeyStore();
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
      final store = WebworkInMemoryKeyStore();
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
      final store = WebworkInMemoryKeyStore();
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
      final store = WebworkInMemoryKeyStore();
      final provider = WebworkKeyProvider();
      final controller =
          WebworkKeyController(provider: provider, store: store);

      await controller.registerOverride(
          locator, const WebworkKeyMaterial(passphrase: 'file'),
          remember: false);

      expect(provider.hasOverrideFor(locator), isTrue);
      expect(await store.loadOverrides(), isEmpty);
    });

    test('forgetOverride clears the override in memory and in the store',
        () async {
      final store = WebworkInMemoryKeyStore();
      final provider = WebworkKeyProvider();
      final controller =
          WebworkKeyController(provider: provider, store: store);
      await controller.registerOverride(
          locator, const WebworkKeyMaterial(passphrase: 'file'));

      await controller.forgetOverride(locator);
      expect(await store.loadOverrides(), isEmpty);
      // The in-memory half matters as much as the persisted one: dropping only
      // the stored copy would keep opening the file for the rest of the session
      // and look like the forget had done nothing until the next launch.
      expect(provider.hasOverrideFor(locator), isFalse);
      expect(controller.collaborationProvider.hasOverrideFor(locator), isFalse);
    });

    test('hydrate copies the document default across when no collaboration '
        'key is configured', () async {
      final store = WebworkInMemoryKeyStore();
      await store.saveDefaultKey(const WebworkKeyMaterial(passphrase: 'root'));

      final documents = WebworkKeyProvider();
      final controller =
          WebworkKeyController(provider: documents, store: store);
      await controller.hydrate();

      // Splitting the P8 scopes must not make a single-key setup stop opening
      // its sidecars, so the collaboration scope inherits until it is told
      // otherwise. The scope is a second registry of the same binding, and it
      // holds the same key — compared by what the key *is*, since each
      // registry derives its own credentials from the material.
      final collaboration =
          controller.collaborationProvider as WebworkKeyProvider;
      expect(collaboration, isNot(same(documents)));
      expect(collaboration.defaultKey!.getHash(),
          documents.defaultKey!.getHash());
    });

    test('a configured collaboration default is kept independent', () async {
      final store = WebworkInMemoryKeyStore();
      await store.saveDefaultKey(const WebworkKeyMaterial(passphrase: 'docs'));
      await store.saveCollaborationDefaultKey(
          const WebworkKeyMaterial(passphrase: 'shared'));

      final documents = WebworkKeyProvider();
      final collaboration = WebworkKeyProvider();
      final controller = WebworkKeyController(
        provider: documents,
        collaborationProvider: collaboration,
        store: store,
      );
      await controller.hydrate();

      expect(collaboration.hasDefault, isTrue);
      expect(collaboration.defaultKey!.getHash(),
          isNot(documents.defaultKey!.getHash()));
    });

    test('hydrate skips an override whose key file was never read', () async {
      final store = WebworkInMemoryKeyStore();
      // What the `keys` group hands back for a key-file override: a path, no
      // bytes. Building credentials from it would throw; the flow's answer is
      // to leave the file without an override so the W11 prompt asks.
      await store.saveOverride(
          locator, const WebworkKeyMaterial(keyFileLocator: '/keys/doc.key'));

      final provider = WebworkKeyProvider();
      final controller =
          WebworkKeyController(provider: provider, store: store);
      await controller.hydrate();

      expect(provider.hasOverrideFor(locator), isFalse);
    });

    test('registerOverride registers in both scopes', () async {
      final store = WebworkInMemoryKeyStore();
      final controller = WebworkKeyController(
          provider: WebworkKeyProvider(), store: store);

      await controller.registerOverride(
          locator, const WebworkKeyMaterial(passphrase: 'file'));

      // A locator names exactly one file, so there is no ambiguity about which
      // scope the answer belongs to — it belongs to whichever one asks.
      expect(controller.provider.hasOverrideFor(locator), isTrue);
      expect(controller.collaborationProvider.hasOverrideFor(locator), isTrue);
    });
  });
}
