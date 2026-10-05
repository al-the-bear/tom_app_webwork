/// WONEQR54-8 — D28 §10: before a target is enabled for a plaintext bundle,
/// the sync settings say that anyone who can read the repository can read it.
///
/// Sync encrypts nothing (D-D28-8): a bundle on a remote is exactly as private
/// as the remote. The statement is made where sync is set for a document — on
/// each open document's row, and live under the targets field while a target
/// is typed, so it is on screen before the target is submitted. It is made for
/// the bundle forms and **not** for a `.webwork.kdbx` container, whose stored
/// bytes are ciphertext and about which the sentence would be false.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'woneprp12_sync_widgets_test.dart' as w12;

const _folder = 'github:acme/docs/notes.webwork';
const _zip = 'github:acme/docs/archive.webwork.zip';
const _vault = 'github:acme/docs/vault.webwork.kdbx';

Future<void> _show(WidgetTester tester, WebworkAppState state) =>
    tester.pumpWidget(w12.hostWidget(
      state,
      const SingleChildScrollView(child: WebworkSyncSettingsSection()),
    ));

void main() {
  testWidgets(
      'WONEQR54-8a: each open plaintext bundle carries the statement on its '
      'row; the KDBX container does not [1005]', (tester) async {
    final state = w12.buildState();
    addTearDown(state.dispose);
    for (final locator in const [_folder, _zip, _vault]) {
      state.workspace.openDocument(w12.opened(locator));
    }
    await _show(tester, state);
    await tester.pump();

    for (final locator in const [_folder, _zip]) {
      final statement =
          find.byKey(Key('webwork-settings-sync-plaintext-$locator'));
      expect(statement, findsOneWidget, reason: locator);
      expect(tester.widget<Text>(statement).data,
          contains('anyone who can read the repository can read it'));
      // Inside the row that sets the document's sync.
      expect(
        find.descendant(
          of: find.byKey(Key('webwork-settings-sync-direction-$locator')),
          matching: statement,
        ),
        findsOneWidget,
      );
    }
    expect(find.byKey(const Key('webwork-settings-sync-plaintext-$_vault')),
        findsNothing);
    expect(find.textContaining('anyone who can read the repository'),
        findsNWidgets(2),
        reason: 'once per plaintext document, and never for the vault');
  });

  testWidgets(
      'WONEQR54-8b: the statement is on screen while a plaintext target is '
      'typed, before it is enabled — and absent for a KDBX target or a '
      'prefix [1005]', (tester) async {
    final written = <WebworkSyncSettings>[];
    final state = w12.buildState(persistSettings: (settings) async {
      written.add(settings);
      return true;
    });
    addTearDown(state.dispose);
    await _show(tester, state);

    final field = find.byKey(const Key('webwork-settings-sync-targets'));
    await tester.enterText(field, '$_vault, github:acme/docs/');
    await tester.pump();
    expect(find.textContaining('anyone who can read the repository'),
        findsNothing,
        reason: 'ciphertext, and a prefix that names no document form');

    await tester.enterText(field, '$_vault, $_folder');
    await tester.pump();
    final statement =
        find.byKey(const Key('webwork-settings-sync-plaintext-target-$_folder'));
    expect(statement, findsOneWidget);
    expect(tester.widget<Text>(statement).data,
        '$_folder — $webworkPlaintextSyncStatement');
    expect(state.sync.settings.targets, isEmpty,
        reason: 'said before the target is enabled, not after');
    expect(written, isEmpty);

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(state.sync.settings.targets, {_vault, _folder});
    expect(statement, findsOneWidget, reason: 'and it stays said');
  });

  test('WONEQR54-8c: the classification behind both — bundle forms yes, KDBX '
      'and bare prefixes no [1005]', () {
    expect(webworkIsPlaintextSyncTarget(_folder), isTrue);
    expect(webworkIsPlaintextSyncTarget(_zip), isTrue);
    expect(webworkIsPlaintextSyncTarget('/home/me/docs/plan.webwork'), isTrue);
    expect(webworkIsPlaintextSyncTarget(_vault), isFalse);
    expect(webworkIsPlaintextSyncTarget('github:acme/docs/'), isFalse);
    expect(webworkIsPlaintextSyncTarget(''), isFalse);
    expect(webworkPlaintextSyncStatement,
        contains('anyone who can read the repository can read it'));
  });
}
