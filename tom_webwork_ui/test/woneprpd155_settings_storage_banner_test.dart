/// woneprpd155 — the Settings area says when its edits cannot be kept.
///
/// A locked container (a wiped keychain) used to get one snack bar at start-up
/// and then a normal-looking Settings area that accepted edits it could not
/// save. The state now leads the panel for the whole session, the no-key and
/// browser cases each say what they are, and the one way out of a locked
/// container is a confirmed start-fresh that keeps the old file by default.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

WebworkAppState _state(WebworkSettingsStorageStatus? status) {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: WebworkInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [WebworkLocalFileSystemStorage()],
    ),
    keys: keys,
    settingsStorage: status,
  );
}

Future<void> _pump(WidgetTester tester, WebworkAppState state) async {
  addTearDown(state.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(
          body: SizedBox(
            width: 420,
            height: 900,
            child: WebworkSettingsPanel(),
          ),
        ),
      ),
    ),
  );
}

Finder _banner(WebworkSettingsStorageState state) =>
    find.byKey(Key('webwork-settings-storage-${state.name}'));

void main() {
  testWidgets(
    'WONEPRPD155-U1: a writable container, or none bound, shows no banner '
    '[1001]',
    (tester) async {
      await _pump(tester, _state(WebworkSettingsStorageStatus()));
      for (final state in WebworkSettingsStorageState.values) {
        expect(_banner(state), findsNothing);
      }
      await _pump(tester, _state(null));
      expect(find.byKey(const Key('webwork-settings-panel')), findsOneWidget);
      for (final state in WebworkSettingsStorageState.values) {
        expect(_banner(state), findsNothing);
      }
    },
  );

  testWidgets(
    'WONEPRPD155-U2: no key yet and a browser build say two different '
    'things, neither offering to start fresh [1001]',
    (tester) async {
      await _pump(
        tester,
        _state(
          WebworkSettingsStorageStatus(
            state: WebworkSettingsStorageState.keyPending,
            onStartFresh: ({required keepBackup}) async => null,
          ),
        ),
      );
      expect(_banner(WebworkSettingsStorageState.keyPending), findsOneWidget);
      expect(find.textContaining('no settings key yet'), findsOneWidget);
      expect(
        find.byKey(const Key('webwork-settings-start-fresh')),
        findsNothing,
      );

      await _pump(
        tester,
        _state(
          WebworkSettingsStorageStatus(
            state: WebworkSettingsStorageState.notPersisted,
          ),
        ),
      );
      expect(_banner(WebworkSettingsStorageState.notPersisted), findsOneWidget);
      expect(find.textContaining('cannot run in a browser'), findsOneWidget);
      expect(find.textContaining('no settings key yet'), findsNothing);
    },
  );

  testWidgets('WONEPRPD155-U3: a locked container explains itself, says how to '
      'recover, and starts fresh only when confirmed — keeping the old file by '
      'default [1001]', (tester) async {
    bool? keptAsked;
    final status = WebworkSettingsStorageStatus(
      state: WebworkSettingsStorageState.locked,
      location: '/data/settings.webwork.kdbx',
      onStartFresh: ({required keepBackup}) async {
        keptAsked = keepBackup;
        return keepBackup
            ? '/data/settings.webwork.kdbx.locked-20261001-143005'
            : null;
      },
    );
    await _pump(tester, _state(status));
    expect(_banner(WebworkSettingsStorageState.locked), findsOneWidget);
    expect(find.textContaining('restore the keychain'), findsOneWidget);
    expect(find.textContaining('documents are unaffected'), findsOneWidget);

    // Cancel does nothing.
    await tester.tap(find.byKey(const Key('webwork-settings-start-fresh')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('webwork-settings-start-fresh-cancel')),
    );
    await tester.pumpAndSettle();
    expect(keptAsked, isNull);
    expect(status.state, WebworkSettingsStorageState.locked);

    // Confirmed with the default: the old file is kept.
    await tester.tap(find.byKey(const Key('webwork-settings-start-fresh')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('webwork-settings-start-fresh-confirm')),
    );
    await tester.pumpAndSettle();
    expect(keptAsked, isTrue);
    expect(status.state, WebworkSettingsStorageState.writable);
    expect(_banner(WebworkSettingsStorageState.writable), findsOneWidget);
    expect(find.textContaining('locked-20261001-143005'), findsOneWidget);
  });

  testWidgets(
    'WONEPRPD155-U4: unticking the copy starts fresh without one [1001]',
    (tester) async {
      bool? keptAsked;
      final status = WebworkSettingsStorageStatus(
        state: WebworkSettingsStorageState.locked,
        onStartFresh: ({required keepBackup}) async {
          keptAsked = keepBackup;
          return null;
        },
      );
      await _pump(tester, _state(status));
      await tester.tap(find.byKey(const Key('webwork-settings-start-fresh')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('webwork-settings-start-fresh-keep')),
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const Key('webwork-settings-start-fresh-confirm')),
      );
      await tester.pumpAndSettle();
      expect(keptAsked, isFalse);
      expect(status.state, WebworkSettingsStorageState.writable);
      expect(
        _banner(WebworkSettingsStorageState.writable),
        findsNothing,
        reason: 'nothing was kept, so there is nothing to point at',
      );
    },
  );

  testWidgets(
    'WONEPRPD155-U5: an unreadable file is said plainly, with no start-fresh '
    '[1001]',
    (tester) async {
      await _pump(
        tester,
        _state(
          WebworkSettingsStorageStatus(
            state: WebworkSettingsStorageState.unreadable,
            onStartFresh: ({required keepBackup}) async => null,
          ),
        ),
      );
      expect(_banner(WebworkSettingsStorageState.unreadable), findsOneWidget);
      expect(
        find.byKey(const Key('webwork-settings-start-fresh')),
        findsNothing,
      );
    },
  );
}
