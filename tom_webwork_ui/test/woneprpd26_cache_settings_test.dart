/// woneprpd26 — the D3 §3 cache's settings surface.
///
/// D3 §3.2 says the app MUST *offer* cache encryption, which is a statement
/// about a control and not about a cipher: a cipher nobody can switch on is
/// not offered. The section is that control, with the quota beside it and the
/// button that empties the cache.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

WebworkAppState buildState({WebworkCacheController? cache}) {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: WebworkInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    cache: cache,
  );
}

Widget host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(
          body: SafeArea(
            child: SingleChildScrollView(child: WebworkCacheSettingsSection()),
          ),
        ),
      ),
    );

const section = Key('webwork-settings-cache');
const quota = Key('webwork-settings-cache-quota');
const apply = Key('webwork-settings-cache-apply');
const encrypted = Key('webwork-settings-cache-encrypted');
const clear = Key('webwork-settings-cache-clear');
const held = Key('webwork-settings-cache-held');
const unsaved = Key('webwork-settings-cache-unsaved');

void main() {
  testWidgets(
      'WONEPRPD26-U1: a build that keeps no cache on disk has no section, '
      'and one that does has it [0929]', (tester) async {
    final without = buildState();
    addTearDown(without.dispose);
    await tester.pumpWidget(host(without));
    expect(find.byKey(section), findsNothing);

    // The same probe, on a state that has the controller: the absence above
    // is the section's decision and not a key that matches nothing.
    final state = buildState(cache: WebworkCacheController());
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    expect(find.byKey(section), findsOneWidget);
  });

  testWidgets(
      'WONEPRPD26-U2: it shows the settings in force and what the cache '
      'holds [0929]', (tester) async {
    final state = buildState(
      cache: WebworkCacheController(
        settings: const TomCacheSettings(
          quotaBytes: 512 << 20,
          encrypted: true,
        ),
        heldBytes: () async => 3 << 20,
      ),
    );
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(find.byKey(quota)).controller!.text, '512');
    expect(tester.widget<SwitchListTile>(find.byKey(encrypted)).value, isTrue);
    expect(
      tester.widget<Text>(find.byKey(held)).data,
      'Holding 3.0 MiB of 512.0 MiB.',
    );
  });

  testWidgets(
      'WONEPRPD26-U3: a new limit and the switch are each applied through '
      'the root, which is told the whole setting [0929]', (tester) async {
    final applied = <TomCacheSettings>[];
    final state = buildState(
      cache: WebworkCacheController(persist: (settings) async {
        applied.add(settings);
        return true;
      }),
    );
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));

    await tester.enterText(find.byKey(quota), '256');
    await tester.tap(find.byKey(apply));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(encrypted));
    await tester.tap(find.byKey(encrypted));
    await tester.pumpAndSettle();

    expect(applied, const [
      TomCacheSettings(quotaBytes: 256 << 20),
      TomCacheSettings(quotaBytes: 256 << 20, encrypted: true),
    ]);
    expect(find.byKey(unsaved), findsNothing);
    expect(tester.widget<SwitchListTile>(find.byKey(encrypted)).value, isTrue);
  });

  testWidgets(
      'WONEPRPD26-U4: a limit that is not a size is refused where it was '
      'typed, and nothing is applied [0929]', (tester) async {
    final applied = <TomCacheSettings>[];
    final state = buildState(
      cache: WebworkCacheController(persist: (settings) async {
        applied.add(settings);
        return true;
      }),
    );
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));

    for (final text in ['', '0', '-3', 'plenty']) {
      await tester.enterText(find.byKey(quota), text);
      await tester.tap(find.byKey(apply));
      await tester.pumpAndSettle();
      expect(find.text('A whole number of MiB, at least 1.'), findsOneWidget,
          reason: '"$text"');
    }
    expect(applied, isEmpty);
  });

  testWidgets(
      'WONEPRPD26-U5: a write that was refused is said, and the setting '
      'stays in force [0929]', (tester) async {
    final controller = WebworkCacheController(persist: (_) async => false);
    final state = buildState(cache: controller);
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    expect(find.byKey(unsaved), findsNothing);

    await tester.ensureVisible(find.byKey(encrypted));
    await tester.tap(find.byKey(encrypted));
    await tester.pumpAndSettle();

    expect(find.byKey(unsaved), findsOneWidget);
    expect(controller.settings.encrypted, isTrue);
  });

  testWidgets(
      'WONEPRPD26-U6: emptying the cache calls the root and re-measures '
      '[0929]', (tester) async {
    var holding = 5 << 20;
    var cleared = 0;
    final state = buildState(
      cache: WebworkCacheController(
        heldBytes: () async => holding,
        clear: () async {
          cleared++;
          holding = 0;
        },
      ),
    );
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(held)).data, startsWith('Holding 5'));

    await tester.ensureVisible(find.byKey(clear));
    await tester.tap(find.byKey(clear));
    await tester.pumpAndSettle();

    expect(cleared, 1);
    expect(tester.widget<Text>(find.byKey(held)).data, startsWith('Holding 0'));
  });

  testWidgets(
      'WONEPRPD26-U7: with nothing to empty it with, the button is there '
      'and disabled [0929]', (tester) async {
    final state = buildState(cache: WebworkCacheController());
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));

    expect(tester.widget<TextButton>(find.byKey(clear)).onPressed, isNull);
  });

  testWidgets(
      'WONEPRPD26-U8: the settings panel carries the section [0929]',
      (tester) async {
    final state = buildState(cache: WebworkCacheController());
    addTearDown(state.dispose);
    await tester.pumpWidget(MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: WebworkSettingsPanel()),
      ),
    ));
    // A device setting: on the "This device" tab (D4 §5).
    await tester.tap(find.byKey(const Key('webwork-settings-tab-device')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(section),
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('webwork-settings-panel')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.byKey(section), findsOneWidget);
  });
}
