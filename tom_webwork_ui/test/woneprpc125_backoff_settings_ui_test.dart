/// WONEPRPC125 — the rate-limit backoff is editable in the sync settings.
///
/// Exposed rather than left settings-file-only because the file is an
/// encrypted KDBX container nobody hand-edits: "file-only" would have meant
/// "unreachable". These tests hold the guards that make exposing it safe.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'woneprp12_sync_widgets_test.dart' as w12;

const _throttle = Key('webwork-settings-sync-backoff-throttle');
const _block = Key('webwork-settings-sync-backoff-block');
const _jitter = Key('webwork-settings-sync-backoff-jitter');
const _apply = Key('webwork-settings-sync-backoff-apply');
const _defaults = Key('webwork-settings-sync-backoff-defaults');
const _problem = Key('webwork-settings-sync-backoff-problem');

Future<void> _open(WidgetTester tester, WebworkAppState state) async {
  // The section alone: the full panel is a ListView, and a section below the
  // fold is never built.
  await tester.pumpWidget(
      w12.hostWidget(state, const SingleChildScrollView(
        child: WebworkSyncSettingsSection(),
      )));
  await tester.tap(find.byKey(const Key('webwork-settings-sync-backoff')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
      'C125-UI-1: collapsed by default, and saying the defaults are in force',
      (tester) async {
    final state = w12.buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(w12.hostWidget(state,
        const SingleChildScrollView(child: WebworkSyncSettingsSection())));

    expect(find.byKey(_throttle), findsNothing,
        reason: 'advanced, so not in the way of the common settings');
    expect(find.text('Measured defaults'), findsOneWidget);
  });

  testWidgets('C125-UI-2: an edit is applied to the loop and persisted',
      (tester) async {
    final written = <WebworkSyncSettings>[];
    final state = w12.buildState(persistSettings: (s) async {
      written.add(s);
      return true;
    });
    addTearDown(state.dispose);
    await _open(tester, state);

    await tester.enterText(find.byKey(_throttle), '90');
    await tester.enterText(find.byKey(_block), '40');
    await tester.enterText(find.byKey(_jitter), '50');
    await tester.tap(find.byKey(_apply));
    await tester.pumpAndSettle();

    const expected = TomBackoffPolicy(
      throttleFallback: Duration(seconds: 90),
      blockFallback: Duration(minutes: 40),
      jitterPercent: 50,
    );
    expect(state.sync.settings.backoff, expected,
        reason: 'the scheduler holds it, and hands it to every backend');
    expect(written.last.backoff, expected);
    expect(find.text('Custom: 90s / 40 min / 50%'), findsOneWidget);
  });

  testWidgets(
      'C125-UI-3: an inverted pair is refused with the reason, and nothing '
      'is applied', (tester) async {
    final state = w12.buildState();
    addTearDown(state.dispose);
    await _open(tester, state);

    await tester.enterText(find.byKey(_throttle), '600');
    await tester.enterText(find.byKey(_block), '1');
    await tester.tap(find.byKey(_apply));
    await tester.pumpAndSettle();

    expect(find.byKey(_problem), findsOneWidget);
    expect(
        tester.widget<Text>(find.byKey(_problem)).data, contains('block'));
    expect(state.sync.settings.backoff, TomBackoffPolicy.defaults);
  });

  testWidgets('C125-UI-4: the measured defaults are one button away, and the '
      'fields follow', (tester) async {
    final state = w12.buildState();
    addTearDown(state.dispose);
    state.sync.applySettings(state.sync.settings.copyWith(
        backoff: const TomBackoffPolicy(jitterPercent: 5)));
    await _open(tester, state);
    expect(tester.widget<TextField>(find.byKey(_jitter)).controller!.text, '5');

    await tester.tap(find.byKey(_defaults));
    await tester.pumpAndSettle();

    expect(state.sync.settings.backoff, TomBackoffPolicy.defaults);
    expect(tester.widget<TextField>(find.byKey(_jitter)).controller!.text, '25',
        reason: 'the fields show what is in force, not the last thing typed');
    expect(
        tester.widget<TextButton>(find.byKey(_defaults)).onPressed, isNull,
        reason: 'nothing to restore once the defaults are in force');
  });
}
