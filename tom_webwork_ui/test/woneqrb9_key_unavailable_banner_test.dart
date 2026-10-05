/// woneqrb9 — the Settings area says that the device's secret store could not
/// be reached, and offers to ask it again.
///
/// A fifth state beside woneprpd155's four: the §1.4 bootstrap asked the
/// keychain and it could not answer. The banner names the store, says that
/// this session's edits are not saved and that documents are unaffected, and
/// carries a "Try again" that runs the root's bootstrap again and adopts the
/// state it reports. A locked container's start-fresh is not offered here:
/// there is no file to replace, only a store to ask.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

WebworkAppState _state(WebworkSettingsStorageStatus status) {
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
    'WONEQRB9-9: the banner names the secret store, exonerates the '
    'documents, offers "Try again" and not start-fresh, and adopts the '
    'state a successful retry reports [1005]',
    (tester) async {
      var asked = 0;
      final status = WebworkSettingsStorageStatus(
        state: WebworkSettingsStorageState.keyUnavailable,
        location: '/data/settings.webwork.kdbx',
        onStartFresh: ({required keepBackup}) async => null,
        onRetry: () async {
          asked++;
          return WebworkSettingsStorageState.writable;
        },
      );
      await _pump(tester, _state(status));

      expect(_banner(WebworkSettingsStorageState.keyUnavailable),
          findsOneWidget);
      expect(find.textContaining('secret store'), findsOneWidget);
      expect(find.textContaining('not saved'), findsOneWidget);
      expect(find.textContaining('documents are unaffected'), findsOneWidget);
      expect(find.text('/data/settings.webwork.kdbx'), findsOneWidget);
      expect(status.canRetry, isTrue);
      expect(status.canStartFresh, isFalse,
          reason: 'there is no file to replace, only a store to ask');
      expect(find.byKey(const Key('webwork-settings-start-fresh')),
          findsNothing);

      await tester.tap(find.byKey(const Key('webwork-settings-retry-key')));
      await tester.pumpAndSettle();
      expect(asked, 1);
      expect(status.state, WebworkSettingsStorageState.writable);
      expect(status.canRetry, isFalse);
      for (final state in WebworkSettingsStorageState.values) {
        expect(_banner(state), findsNothing,
            reason: 'writable with nothing kept shows no banner');
      }
      expect(find.byKey(const Key('webwork-settings-retry-key')),
          findsNothing);
    },
  );

  testWidgets(
    'WONEQRB9-10: a retry the store still refuses keeps the banner and says '
    'so once, in a snack bar; a status given no retry offers none [1005]',
    (tester) async {
      final status = WebworkSettingsStorageStatus(
        state: WebworkSettingsStorageState.keyUnavailable,
        onRetry: () async => WebworkSettingsStorageState.keyUnavailable,
      );
      await _pump(tester, _state(status));
      await tester.tap(find.byKey(const Key('webwork-settings-retry-key')));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(status.state, WebworkSettingsStorageState.keyUnavailable);
      expect(_banner(WebworkSettingsStorageState.keyUnavailable),
          findsOneWidget);
      expect(
        find.byKey(
            const Key('webwork-settings-retry-key-still-unavailable')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('webwork-settings-retry-key')),
          findsOneWidget, reason: 'still offered: the store may come back');

      // A root that cannot ask again — none exists — gets a banner with no
      // button, and `retry` refuses rather than pretending.
      final mute = WebworkSettingsStorageStatus(
        state: WebworkSettingsStorageState.keyUnavailable,
      );
      await _pump(tester, _state(mute));
      expect(_banner(WebworkSettingsStorageState.keyUnavailable),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-settings-retry-key')),
          findsNothing);
      expect(mute.canRetry, isFalse);
      await expectLater(mute.retry(), throwsStateError);
    },
  );
}
