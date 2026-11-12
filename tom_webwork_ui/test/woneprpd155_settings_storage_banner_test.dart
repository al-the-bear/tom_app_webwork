/// woneprpd155 — the Settings area says when its edits cannot be kept.
///
/// A locked container (a wiped keychain) used to get one snack bar at start-up
/// and then a normal-looking Settings area that accepted edits it could not
/// save. The state now leads the panel for the whole session, the no-key and
/// browser cases each say what they are, and the one way out of a locked
/// container is a confirmed start-fresh that keeps the old file by default.
/// The browser's container is unlocked with a passphrase typed per session
/// (kpass2, D3 §1.4), and a forgotten one starts fresh the same way.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

WebworkAppState _state(WebworkSettingsStorageStatus? status) {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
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
    'things, neither offering to start fresh [1113]',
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
            state: WebworkSettingsStorageState.passphraseRequired,
            onUnlock: (_) async => true,
          ),
        ),
      );
      expect(
        _banner(WebworkSettingsStorageState.passphraseRequired),
        findsOneWidget,
      );
      expect(find.textContaining('locked for this session'), findsOneWidget);
      expect(find.byKey(const Key('webwork-settings-unlock')), findsOneWidget);
      expect(
        find.byKey(const Key('webwork-settings-start-fresh')),
        findsNothing,
      );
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

  testWidgets(
    'KPASS2-U5: Unlock asks for the passphrase of an existing container, '
    'says when it is refused, and is gone once the settings open [1113]',
    (tester) async {
      final tried = <String>[];
      final status = WebworkSettingsStorageStatus(
        state: WebworkSettingsStorageState.passphraseRequired,
        passphraseExists: () async => true,
        onUnlock: (passphrase) async {
          tried.add(passphrase);
          return passphrase == 'right';
        },
      );
      await _pump(tester, _state(status));
      await tester.tap(find.byKey(const Key('webwork-settings-unlock')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('webwork-settings-passphrase-again')),
        findsNothing,
      );
      await tester.enterText(
        find.byKey(const Key('webwork-settings-passphrase')),
        'wrong',
      );
      await tester.tap(
        find.byKey(const Key('webwork-settings-passphrase-submit')),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('That passphrase does not open your settings.'),
        findsOneWidget,
      );
      expect(status.state, WebworkSettingsStorageState.passphraseRequired);

      await tester.enterText(
        find.byKey(const Key('webwork-settings-passphrase')),
        'right',
      );
      await tester.tap(
        find.byKey(const Key('webwork-settings-passphrase-submit')),
      );
      await tester.pumpAndSettle();
      expect(tried, ['wrong', 'right']);
      expect(status.state, WebworkSettingsStorageState.writable);
      expect(
        find.byKey(const Key('webwork-settings-passphrase-dialog')),
        findsNothing,
      );
      expect(
        _banner(WebworkSettingsStorageState.passphraseRequired),
        findsNothing,
      );
    },
  );

  testWidgets(
    'KPASS2-U6: a first unlock chooses the passphrase, and the two entries '
    'must agree [1113]',
    (tester) async {
      String? chosen;
      final status = WebworkSettingsStorageStatus(
        state: WebworkSettingsStorageState.passphraseRequired,
        passphraseExists: () async => false,
        onUnlock: (passphrase) async {
          chosen = passphrase;
          return true;
        },
      );
      await _pump(tester, _state(status));
      await tester.tap(find.byKey(const Key('webwork-settings-unlock')));
      await tester.pumpAndSettle();
      expect(find.text('Choose a settings passphrase'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('webwork-settings-passphrase')),
        'one',
      );
      await tester.enterText(
        find.byKey(const Key('webwork-settings-passphrase-again')),
        'two',
      );
      await tester.tap(
        find.byKey(const Key('webwork-settings-passphrase-submit')),
      );
      await tester.pumpAndSettle();
      expect(find.text('The two passphrases differ.'), findsOneWidget);
      expect(chosen, isNull);
      await tester.enterText(
        find.byKey(const Key('webwork-settings-passphrase-again')),
        'one',
      );
      await tester.tap(
        find.byKey(const Key('webwork-settings-passphrase-submit')),
      );
      await tester.pumpAndSettle();
      expect(chosen, 'one');
      expect(status.state, WebworkSettingsStorageState.writable);
    },
  );

  testWidgets(
    'KPASS2-U7: a forgotten passphrase starts fresh only when confirmed, '
    'then chooses a new one; the old file is kept by default [1113]',
    (tester) async {
      String? newPassphrase;
      bool? keptAsked;
      final status = WebworkSettingsStorageStatus(
        state: WebworkSettingsStorageState.passphraseRequired,
        location: 'this browser (IndexedDB)',
        passphraseExists: () async => true,
        onUnlock: (_) async => false,
        onReplacePassphrase: (passphrase, {required keepBackup}) async {
          newPassphrase = passphrase;
          keptAsked = keepBackup;
          return 'browser:settings.webwork.kdbx.locked-20261113-101500';
        },
      );
      await _pump(tester, _state(status));
      await tester.tap(find.byKey(const Key('webwork-settings-unlock')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('webwork-settings-passphrase-forgotten')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('webwork-settings-start-fresh-cancel')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Unlock your settings'), findsOneWidget,
          reason: 'cancelling leaves the unlock dialog as it was');

      await tester.tap(
        find.byKey(const Key('webwork-settings-passphrase-forgotten')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('webwork-settings-start-fresh-confirm')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Choose a new settings passphrase'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('webwork-settings-passphrase')),
        'fresh',
      );
      await tester.enterText(
        find.byKey(const Key('webwork-settings-passphrase-again')),
        'fresh',
      );
      await tester.tap(
        find.byKey(const Key('webwork-settings-passphrase-submit')),
      );
      await tester.pumpAndSettle();
      expect(newPassphrase, 'fresh');
      expect(keptAsked, isTrue);
      expect(status.state, WebworkSettingsStorageState.writable);
      expect(find.textContaining('locked-20261113-101500'), findsOneWidget);
    },
  );
}
