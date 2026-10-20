/// woneprp12 — the D3 §1.2 `sync` settings group.
///
/// Two claims are under test and they are different in kind. The first is that
/// the group's **semantics** are the ones D3 §1.2 states: a 300 s default, a
/// silently-applied 60 s floor whose effect is readable back, targets that mean
/// *every* location when empty, per-document directions, and a wave-3
/// `relayAccount` a wave-1 build preserves rather than strips. The second is
/// that the group reaches the settings container as a **caller** of the generic
/// `readFragment`/`writeFragment` pair (seam S23) — so the binding is one
/// extension and `TomKdbxSettingsStore` never learns the name `sync`.
///
/// The second claim is the one worth a test, because it is the one a future
/// change can quietly break: it is always easier to add a `syncSettings` field
/// to the store than to keep the registry open.
library;

import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

const locatorA = 'github:acme/notes/handbook.webwork.kdbx';
const locatorB = 'file:/Users/x/library/journal.webwork';

void main() {
  final credentials = Credentials(ProtectedValue.fromString('pw'));
  TomKdbxSettingsStore newSettings() =>
      TomKdbxSettingsStore(KdbxFormat().create(credentials, 'settings'),
        namespace: webworkSettingsNamespace)
        ..markAsSettings();

  // ───────────────────────────────────────────────────────────────────────
  group('A the group\'s defaults', () {
    test('W12-1: an absent group is the defaults, not an error', () {
      final settings = WebworkSyncSettings.decode(null);
      expect(settings.enabled, isTrue);
      expect(settings.pollInterval, const Duration(seconds: 300));
      expect(settings.targets, isEmpty);
      expect(settings.toMap(), isNot(contains('direction')));
      expect(settings.relayAccount, isNull);
    });

    test('W12-2: a blank fragment and an empty mapping agree with it', () {
      expect(WebworkSyncSettings.decode('  \n').pollInterval,
          WebworkSyncSettings.defaults.pollInterval);
      expect(WebworkSyncSettings.decode('{}').enabled,
          WebworkSyncSettings.defaults.enabled);
    });

    test('W12-3: empty targets means every location, not none', () {
      final settings = WebworkSyncSettings();
      expect(settings.syncsLocator(locatorA), isTrue);
      expect(settings.syncsLocator(locatorB), isTrue);
    });

    test('W12-4: a named target excludes everything outside it', () {
      final settings = WebworkSyncSettings(targets: {'github:acme/notes'});
      expect(settings.syncsLocator(locatorA), isTrue);
      expect(settings.syncsLocator(locatorB), isFalse);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('B the poll-interval floor', () {
    test('W12-5: a sub-floor request is clamped and says so', () {
      final settings = WebworkSyncSettings(pollInterval: Duration(seconds: 5));
      expect(settings.pollInterval, const Duration(seconds: 60));
      expect(settings.requestedPollInterval, const Duration(seconds: 5));
      expect(settings.pollIntervalWasClamped, isTrue);
    });

    test('W12-6: the request survives a round trip, so a later floor honours it',
        () {
      final encoded = WebworkSyncSettings(pollInterval: Duration(seconds: 5))
          .encode();
      final decoded = WebworkSyncSettings.decode(encoded);
      expect(decoded.requestedPollInterval, const Duration(seconds: 5));
      expect(decoded.pollInterval, const Duration(seconds: 60));
    });

    test('W12-7: an above-floor value is untouched and not flagged', () {
      final settings = WebworkSyncSettings(pollInterval: Duration(minutes: 10));
      expect(settings.pollInterval, const Duration(minutes: 10));
      expect(settings.pollIntervalWasClamped, isFalse);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('C per-document direction', () {
    test('W12-8: anything unnamed is two-way', () {
      expect(WebworkSyncSettings().directionFor(locatorA),
          WebworkSyncDirection.twoWay);
    });

    test('W12-9: withDirection sets an override', () {
      final settings = WebworkSyncSettings()
          .withDirection(locatorA, WebworkSyncDirection.pullOnly);
      expect(settings.directionFor(locatorA), WebworkSyncDirection.pullOnly);
      expect(settings.directionFor(locatorB), WebworkSyncDirection.twoWay);
    });

    test('W12-10: setting two-way removes the override rather than storing it',
        () {
      final settings = WebworkSyncSettings()
          .withDirection(locatorA, WebworkSyncDirection.pushOnly)
          .withDirection(locatorA, WebworkSyncDirection.twoWay);
      expect(settings.toMap(), isNot(contains('direction')));
      expect(settings.encode(), isEmpty);
    });

    test('W12-11: the phase predicates read as what the loop initiates', () {
      expect(WebworkSyncDirection.twoWay.pulls, isTrue);
      expect(WebworkSyncDirection.twoWay.pushes, isTrue);
      expect(WebworkSyncDirection.pullOnly.pulls, isTrue);
      expect(WebworkSyncDirection.pullOnly.pushes, isFalse);
      expect(WebworkSyncDirection.pushOnly.pulls, isFalse);
      expect(WebworkSyncDirection.pushOnly.pushes, isTrue);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('D the codec', () {
    test('W12-12: all-defaults encodes to nothing', () {
      expect(WebworkSyncSettings().encode(), isEmpty);
      expect(WebworkSyncSettings().toMap(), isEmpty);
    });

    test('W12-13: a full group round-trips', () {
      final original = WebworkSyncSettings(
        enabled: false,
        pollInterval: const Duration(seconds: 900),
        targets: {'github:acme/notes', 'file:/Users/x/library'},
        directions: {
          locatorA: WebworkSyncDirection.pullOnly,
          locatorB: WebworkSyncDirection.pushOnly,
        },
        relayAccount: 'relay-1',
      );
      final decoded = WebworkSyncSettings.decode(original.encode());
      expect(decoded.enabled, isFalse);
      expect(decoded.pollInterval, const Duration(seconds: 900));
      expect(decoded.targets,
          unorderedEquals(['github:acme/notes', 'file:/Users/x/library']));
      expect(decoded.directionFor(locatorA), WebworkSyncDirection.pullOnly);
      expect(decoded.directionFor(locatorB), WebworkSyncDirection.pushOnly);
      expect(decoded.relayAccount, 'relay-1');
      expect(decoded.encode(), original.encode());
    });

    test('W12-14: a wave-1 build preserves the wave-3 relay account', () {
      // The point: wave 1 has no relay backend, so it must not treat an
      // unusable setting as an unknown one and drop it on the next write.
      const fragment = 'relayAccount: relay-7\n';
      final decoded = WebworkSyncSettings.decode(fragment);
      expect(decoded.relayAccount, 'relay-7');
      expect(decoded.encode(), contains('relay-7'));
    });

    test('W12-15: an unknown key is rejected rather than silently dropped', () {
      expect(
        () => WebworkSyncSettings.decode('enabled: true\nturbo: yes\n'),
        throwsA(isA<WebworkFormatException>()),
      );
    });

    test('W12-16: a wrongly-typed value is rejected', () {
      expect(() => WebworkSyncSettings.decode('enabled: sometimes\n'),
          throwsA(isA<WebworkFormatException>()));
      expect(() => WebworkSyncSettings.decode('pollInterval: soon\n'),
          throwsA(isA<WebworkFormatException>()));
      expect(() => WebworkSyncSettings.decode('targets: github:acme\n'),
          throwsA(isA<WebworkFormatException>()));
      expect(() => WebworkSyncSettings.decode('direction:\n  $locatorA: sideways\n'),
          throwsA(isA<WebworkFormatException>()));
    });

    test('W12-17: only non-default values are emitted', () {
      final map = WebworkSyncSettings(enabled: false).toMap();
      expect(map.keys, ['enabled']);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('E the settings-container binding (seam S23)', () {
    test('W12-18: the group round-trips through the settings KDBX', () {
      final store = newSettings();
      store.syncSettings = WebworkSyncSettings(
        enabled: false,
        pollInterval: const Duration(seconds: 120),
      ).withDirection(locatorA, WebworkSyncDirection.pullOnly);

      final read = store.syncSettings;
      expect(read.enabled, isFalse);
      expect(read.pollInterval, const Duration(seconds: 120));
      expect(read.directionFor(locatorA), WebworkSyncDirection.pullOnly);
    });

    test('W12-19: an unwritten group reads as the defaults', () {
      expect(newSettings().syncSettings.pollInterval,
          WebworkSyncSettings.defaults.pollInterval);
    });

    test('W12-20: writing the defaults removes the entry', () {
      final store = newSettings();
      store.syncSettings = WebworkSyncSettings(enabled: false);
      expect(store.entries(WebworkSyncSettings.groupName), hasLength(1));
      store.syncSettings = WebworkSyncSettings();
      expect(store.readFragment(WebworkSyncSettings.groupName), isNull);
    });

    test('W12-21: the store still knows no group names', () {
      // The registry claim, stated as a test rather than as prose: the binding
      // is an extension, so the identical bytes are reachable through the
      // generic pair without the store having a `sync` case.
      final store = newSettings();
      store.syncSettings =
          WebworkSyncSettings(pollInterval: const Duration(seconds: 900));
      expect(
        store.readFragment('sync'),
        WebworkSyncSettings(pollInterval: const Duration(seconds: 900)).encode(),
      );
      expect(store.groupNames, contains('sync'));
    });

    test('W12-22: it survives a save/reopen of the container', () async {
      final store = newSettings();
      store.syncSettings = WebworkSyncSettings(
        targets: {'github:acme/notes'},
        relayAccount: 'relay-3',
      );
      final bytes = await store.saveBytes();
      final reopened = TomKdbxSettingsStore(
        await KdbxFormat().read(Uint8List.fromList(bytes), credentials),
          namespace: webworkSettingsNamespace,
      );
      expect(reopened.syncSettings.targets, ['github:acme/notes']);
      expect(reopened.syncSettings.relayAccount, 'relay-3');
    });
  });
}
