/// woneqr36 items 4 and 5 — the shell's halves.
///
/// Item 4 — D3 §6: forgetting a location from the `locations` picker is a
/// confirmed action. It always asks, says what goes, asks louder while the
/// journal holds unpushed changes for the location, and scrubs only once the
/// user agrees.
///
/// Item 5 — D3 §6: `WebworkAppState.protectedClipboard` clears a copied value
/// after the `preferences` group's `clipboardClearSeconds`, over Flutter's
/// clipboard, and only while it still holds the value.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const notes = TomStorageLocation(
    displayName: 'Notes', locator: 'github:acme/notes@main/docs');
const doc = 'github:acme/notes@main/docs/a.webwork';

class _Fixture {
  final locations = TomInMemoryLocationRegistry();
  final journal = TomMemoryCommitJournal();
  final keys = TomInMemoryKeyStore();
  final registry = TomMemoryKeyRegistry();
  late final cache = TomStorageCache(medium: TomMemoryBundleMedium());

  TomLocationForgetting get forgetting => TomLocationForgetting(
        locations: locations,
        keyStore: keys,
        keyRegistries: [registry],
        cache: cache,
        journal: journal,
      );

  Future<void> seed({bool unpushed = false}) async {
    await locations.register(notes);
    await keys.saveOverride(doc, const TomKeyMaterial(passphrase: 'k'));
    await cache.writeBlob('sha', Uint8List.fromList(utf8.encode('x')),
        owner: doc);
    if (unpushed) {
      await journal.append(
        locator: doc,
        changeset: TomChangeset(
            writes: {'webwork.yaml': Uint8List.fromList(utf8.encode('v2'))}),
        baseHead: 'h',
        version: 2,
      );
    }
  }
}

Future<void> _openPicker(WidgetTester tester, _Fixture f) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => showWebworkLocationPicker(
            context,
            locations: f.locations.locations,
            onForget: (context, locator) => runWebworkForgetLocation(
              context,
              forgetting: f.forgetting,
              location: locator,
              displayName: 'Notes',
            ),
            tiers: const [WebworkStorageTier.gitHub],
          ),
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  await tester.tap(
      find.byKey(Key('webwork-location-forget-${notes.locator}')));
  await tester.pumpAndSettle();
}

void main() {
  group('WONEQR36 forget location', () {
    testWidgets(
        'WONEQR36-B25: forgetting asks first; Keep is the default and leaves '
        'the location, its key and its cache alone [1002]', (tester) async {
      final f = _Fixture();
      await f.seed();
      await _openPicker(tester, f);

      expect(find.byKey(const Key('webwork-forget-location-dialog')),
          findsOneWidget);
      expect(find.text('Forget Notes?'), findsOneWidget);
      expect(find.byKey(const Key('webwork-forget-location-keys')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-forget-location-unpushed')),
          findsNothing);
      expect(find.text('Forget'), findsOneWidget);

      await tester.tap(find.byKey(const Key('webwork-forget-location-cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(Key('webwork-location-${notes.locator}')),
          findsOneWidget, reason: 'the row stays');
      expect(f.locations.locations, [notes]);
      expect(await f.keys.loadOverrides(), contains(doc));
    });

    testWidgets(
        'WONEQR36-B26: with unpushed changes the dialog names them and the '
        'action says it discards them; confirming scrubs everything [1002]',
        (tester) async {
      final f = _Fixture();
      await f.seed(unpushed: true);
      await _openPicker(tester, f);

      expect(find.byKey(const Key('webwork-forget-location-unpushed')),
          findsOneWidget);
      expect(find.text('• $doc'), findsOneWidget);
      expect(find.text('Forget and discard 1 change'), findsOneWidget);

      await tester
          .tap(find.byKey(const Key('webwork-forget-location-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(Key('webwork-location-${notes.locator}')),
          findsNothing);
      expect(f.locations.locations, isEmpty);
      expect(await f.journal.pending(), isEmpty);
      expect(await f.keys.loadOverrides(), isEmpty);
      expect(await f.cache.readBlob('sha'), isNull);
    });
  });

  group('WONEQR36 app clipboard', () {
    late String? clipboard;

    setUp(() {
      clipboard = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        switch (call.method) {
          case 'Clipboard.setData':
            clipboard = (call.arguments as Map)['text'] as String?;
            return null;
          case 'Clipboard.getData':
            return clipboard == null ? null : {'text': clipboard};
        }
        return null;
      });
    });
    tearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    testWidgets(
        'WONEQR36-B27: the app state\'s protected clipboard clears after the '
        'preference delay, and keeps what the user copied since [1002]',
        (tester) async {
      final keys = WebworkKeyController(
        provider: TomMemoryKeyRegistry(),
        store: TomInMemoryKeyStore(),
      );
      final app = WebworkAppState(
        workspace: WebworkWorkspaceController(),
        lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
        keys: keys,
      );
      addTearDown(app.dispose);
      app.preferences.adopt(const WebworkRoamingPreferences(
        clipboardClearSeconds: 5,
      ));

      final copy = await app.protectedClipboard.copy('hunter2');
      expect(copy.clearAfter, const Duration(seconds: 5));
      expect(clipboard, 'hunter2');
      await tester.pump(const Duration(seconds: 5));
      expect(clipboard, isEmpty);

      await app.protectedClipboard.copy('token');
      clipboard = 'my own text';
      await tester.pump(const Duration(seconds: 5));
      expect(clipboard, 'my own text');
    });
  });
}
