/// woneprpc115 — the picker that stands in front of the platform's file
/// dialog.
///
/// It answers three different things, and the whole reason it is a widget with
/// its own suite is that a caller which conflated any two of them would break
/// something a user does constantly:
///
///  * **null** — dismissed. Escape must not open a file dialog.
///  * **somewhere else, in a tier** — the host's own way of naming a place
///    there, one row per tier the host can reach (woneprpd156).
///  * **a registered location** — start there.
///
/// Plus one rule the row's wording carries: forgetting a location is not
/// deleting anything. The group is a list of places the shell offers.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const handbook = WebworkStorageLocation(
    displayName: 'Handbook', locator: 'github:acme/handbook');
const notes =
    WebworkStorageLocation(displayName: '', locator: '/Users/ada/notes');

/// Opens the picker from a button and records what it answered.
Future<void> pump(
  WidgetTester tester, {
  required List<WebworkStorageLocation> locations,
  required void Function(WebworkLocationPick?) onResult,
  Future<bool> Function(BuildContext, String)? onForget,
  List<WebworkStorageTier> tiers = const [
    WebworkStorageTier.localFolder,
    WebworkStorageTier.gitHub,
  ],
}) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () async => onResult(await showWebworkLocationPicker(
            context,
            locations: locations,
            onForget: onForget ?? (_, _) async => false,
            tiers: tiers,
          )),
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('WONEPRPC115-K1: picking a location answers its locator [0923]',
      (tester) async {
    WebworkLocationPick? answer;
    var called = false;
    await pump(
      tester,
      locations: const [handbook, notes],
      onResult: (value) {
        answer = value;
        called = true;
      },
    );

    expect(find.text('Handbook'), findsOneWidget);
    // A location with no display name falls back to its locator rather than
    // rendering a blank row — an entry created by hand in a password manager
    // need not have a Title.
    expect(find.text('/Users/ada/notes'), findsWidgets);

    await tester.tap(find.byKey(const Key('webwork-location-github:acme/handbook')));
    await tester.pumpAndSettle();
    expect(called, isTrue);
    expect(answer, isA<WebworkPickedLocation>());
    final picked = answer! as WebworkPickedLocation;
    expect(picked.locator, 'github:acme/handbook');
    expect(picked.tier, WebworkStorageTier.gitHub);
  });

  testWidgets('WONEPRPC115-K2: "somewhere else" answers its tier, dismissal '
      'answers null [1001]', (tester) async {
    // The distinction the caller depends on. Were these the same, pressing
    // Escape would open a file dialog, which is the opposite of what Escape
    // means.
    WebworkLocationPick? answer;
    var called = false;
    await pump(
      tester,
      locations: const [handbook],
      onResult: (value) {
        answer = value;
        called = true;
      },
    );
    await tester
        .tap(find.byKey(const Key('webwork-location-elsewhere-gitHub')));
    await tester.pumpAndSettle();
    expect(answer, isA<WebworkPickElsewhere>());
    expect((answer! as WebworkPickElsewhere).tier, WebworkStorageTier.gitHub);

    called = false;
    answer = const WebworkPickElsewhere(WebworkStorageTier.localFolder);
    await pump(
      tester,
      locations: const [handbook],
      onResult: (value) {
        answer = value;
        called = true;
      },
    );
    // Dismissed by tapping the barrier.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(called, isTrue);
    expect(answer, isNull);
  });

  testWidgets('WONEPRPC115-K3: forgetting removes the row and calls back '
      '[0923]', (tester) async {
    final forgotten = <String>[];
    await pump(
      tester,
      locations: const [handbook, notes],
      onResult: (_) {},
      onForget: (_, locator) async {
        forgotten.add(locator);
        return true;
      },
    );

    await tester.tap(find.byKey(
        const Key('webwork-location-forget-github:acme/handbook')));
    await tester.pumpAndSettle();

    expect(forgotten, ['github:acme/handbook']);
    // The row goes once the host answers that it forgot the location, not
    // when a settings write comes back — on a build that persists nothing,
    // nothing ever comes back.
    expect(find.byKey(const Key('webwork-location-github:acme/handbook')),
        findsNothing);
    expect(find.byKey(const Key('webwork-location-/Users/ada/notes')),
        findsOneWidget);
    // …and the sheet stays open, because forgetting one place is not choosing
    // another.
    expect(find.byKey(const Key('webwork-location-picker')), findsOneWidget);
  });

  testWidgets(
      'WONEPRPD156-K4: one row per tier the host reaches, and a registered '
      'location of either tier in the same list [1001]', (tester) async {
    await pump(
      tester,
      locations: const [handbook, notes],
      onResult: (_) {},
    );
    expect(find.byKey(const Key('webwork-location-elsewhere-localFolder')),
        findsOneWidget);
    expect(find.byKey(const Key('webwork-location-elsewhere-gitHub')),
        findsOneWidget);
    expect(find.byKey(const Key('webwork-location-github:acme/handbook')),
        findsOneWidget);
    expect(find.byKey(const Key('webwork-location-/Users/ada/notes')),
        findsOneWidget);

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await pump(
      tester,
      locations: const [],
      onResult: (_) {},
      tiers: const [WebworkStorageTier.gitHub],
    );
    expect(find.byKey(const Key('webwork-location-elsewhere-localFolder')),
        findsNothing);
    expect(find.byKey(const Key('webwork-location-elsewhere-gitHub')),
        findsOneWidget);
  });
}
