/// woneprpc114 — the roaming `preferences` group, editable at last.
///
/// Both of its fields were *read and honoured* before they could be set: the
/// theme reached the `MaterialApp` and the default categories reached a new
/// document's root, and nothing in the product could change either. That is a
/// worse state than not having them, because the effect is visible and its
/// cause is not.
///
/// The group is also the one D3 §1.2 group with no feature controller to live
/// on. Every other section here writes through the controller that *uses* the
/// value — `sync` through the sync controller, `identity` and `collaboration`
/// through the annotation controller. `preferences` is consumed by the
/// composition **root**, which builds the `MaterialApp` above the shell, so
/// `WebworkPreferencesController` is where the two meet rather than a home for
/// behaviour of its own.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

WebworkAppState buildState({WebworkPreferencesController? preferences}) {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    preferences: preferences,
  );
}

Widget host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(
          body: SafeArea(child: WebworkPreferencesSettingsSection()),
        ),
      ),
    );

Future<void> chooseTheme(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const Key('webwork-settings-theme')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> typeCategories(WidgetTester tester, String text) async {
  await tester.enterText(
      find.byKey(const Key('webwork-settings-default-categories')), text);
  await tester.tap(find.byKey(const Key('webwork-settings-preferences-apply')));
  await tester.pumpAndSettle();
}

void main() {
  // ───────────────────────────────────────────────────────────────────────
  group('P1 the section shows what is in force, and changes it', () {
    testWidgets('WONEPRPC114-P1: it renders the group it was given [0923]',
        (tester) async {
      final preferences = WebworkPreferencesController(
        preferences: const WebworkRoamingPreferences(
          themeMode: WebworkThemeMode.dark,
          defaultCategories: ['project-alpha', 'docs'],
        ),
      );
      final state = buildState(preferences: preferences);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));

      expect(find.text('Dark'), findsOneWidget);
      // Canonical order, not the order the group happened to hold them in:
      // D1 §5.1 treats these as a set, and showing the stored order would
      // teach the user that the order is information.
      expect(
        tester
            .widget<TextField>(
                find.byKey(const Key('webwork-settings-default-categories')))
            .controller!
            .text,
        'docs, project-alpha',
      );
    });

    testWidgets('WONEPRPC114-P2: choosing a theme applies it and writes it '
        '[0923]', (tester) async {
      final written = <WebworkRoamingPreferences>[];
      final preferences = WebworkPreferencesController(
        persist: (value) async {
          written.add(value);
          return true;
        },
      );
      final state = buildState(preferences: preferences);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));

      await chooseTheme(tester, 'Dark');

      // Applied — a theme's effect *is* its feedback, so there is no Apply
      // press between the choice and the change.
      expect(preferences.preferences.themeMode, WebworkThemeMode.dark);
      expect(written.single.themeMode, WebworkThemeMode.dark);
      // …and nothing claims it was not saved, because it was.
      expect(find.byKey(const Key('webwork-settings-preferences-unsaved')),
          findsNothing);
    });

    testWidgets('WONEPRPC114-P3: categories are stored as the set they mean '
        '[0923]', (tester) async {
      final written = <WebworkRoamingPreferences>[];
      final preferences = WebworkPreferencesController(
        persist: (value) async {
          written.add(value);
          return true;
        },
      );
      final state = buildState(preferences: preferences);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));

      await typeCategories(tester, ' zeta , alpha,  , alpha ');

      expect(written.single.canonicalCategories, ['alpha', 'zeta']);
      // Echoed back canonicalized, so what the user sees is what was stored.
      // Two devices that typed the same two categories in opposite orders must
      // produce the same fragment and never conflict over nothing.
      expect(
        tester
            .widget<TextField>(
                find.byKey(const Key('webwork-settings-default-categories')))
            .controller!
            .text,
        'alpha, zeta',
      );
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('P2 a write that could not land says so', () {
    testWidgets('WONEPRPC114-P4: refused — applied now, gone at restart '
        '[0923]', (tester) async {
      // D3 §1.3 permits no plaintext settings copy, so until a §1.4 key exists
      // there is nowhere to keep this. "Your change is live and will not
      // survive a restart" is a materially different promise from "saved", and
      // the section makes the smaller one.
      final preferences =
          WebworkPreferencesController(persist: (_) async => false);
      final state = buildState(preferences: preferences);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));

      expect(find.byKey(const Key('webwork-settings-preferences-unsaved')),
          findsNothing,
          reason: 'not shown before a write is attempted — "not saved yet" '
              'and "refused" are not one message');

      await chooseTheme(tester, 'Light');

      expect(find.byKey(const Key('webwork-settings-preferences-unsaved')),
          findsOneWidget);
      // The value still took effect. Refusing to honour a preference the user
      // just chose would be a worse answer than an unsaved one.
      expect(preferences.preferences.themeMode, WebworkThemeMode.light);
    });

    testWidgets('WONEPRPC114-P5: a build that persists nothing reads the same '
        '[0923]', (tester) async {
      // The browser root: D3 §5 leaves it no container to write to. "No write
      // path bound" and "the write was refused" are the same answer to the
      // user, so they are the same answer to the section.
      final preferences = WebworkPreferencesController();
      final state = buildState(preferences: preferences);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));

      await chooseTheme(tester, 'Dark');

      expect(find.byKey(const Key('webwork-settings-preferences-unsaved')),
          findsOneWidget);
      expect(preferences.preferences.themeMode, WebworkThemeMode.dark);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('P3 the setting does something', () {
    test('WONEPRPC114-P8: a new document starts with the default categories '
        '(D1 §5.1) [0923]', () {
      // Found while writing the section's helper text, which claimed this:
      // `defaultCategories` had **no consumer at all**. A setting that is
      // editable, saved, and silently does nothing is the same crime as one
      // that is honoured and cannot be set — the state this item was written
      // to fix — only dressed up as a working feature.
      final keys = WebworkKeyController(
        provider: WebworkKeyProvider(),
        store: TomInMemoryKeyStore(),
      );
      final lifecycle = WebworkLifecycleController(
        keys: keys,
        backends: const [TomLocalFileSystemStorage()],
      );

      final document = lifecycle.newDocument(
        title: 'Notes',
        rootId: '00000000-0000-4000-8000-00000000c114',
        categories: const WebworkRoamingPreferences(
          defaultCategories: ['zeta', 'alpha'],
        ).canonicalCategories,
      );

      expect(document.sections[document.rootId]!.categories,
          ['alpha', 'zeta']);
      // And a document created before any preference exists carries none —
      // an empty list, not a category called "".
      expect(
        lifecycle
            .newDocument(
              title: 'Notes',
              rootId: '00000000-0000-4000-8000-00000000c115',
              categories: WebworkRoamingPreferences.defaults.canonicalCategories,
            )
            .sections['00000000-0000-4000-8000-00000000c115']!
            .categories,
        isEmpty,
      );
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('P4 reading is not writing', () {
    test('WONEPRPC114-P6: `adopt` changes the value and writes nothing [0923]',
        () async {
      // The launch path. Hydrating through the persisting path would author a
      // settings revision on every start-up, so a user who never opened this
      // panel would still commit one — and on a shared location, a conflict —
      // purely by running the app.
      var writes = 0;
      final preferences = WebworkPreferencesController(persist: (_) async {
        writes++;
        return true;
      });
      var notified = 0;
      preferences.addListener(() => notified++);

      preferences.adopt(const WebworkRoamingPreferences(
          themeMode: WebworkThemeMode.dark));
      expect(preferences.preferences.themeMode, WebworkThemeMode.dark);
      expect(writes, 0);
      expect(notified, 1);

      // Adopting what is already in force is not a change, so it is not a
      // notification either — the root rebuilds a `MaterialApp` on these.
      preferences.adopt(const WebworkRoamingPreferences(
          themeMode: WebworkThemeMode.dark));
      expect(notified, 1);

      expect(await preferences.apply(WebworkRoamingPreferences.defaults),
          isTrue);
      expect(writes, 1);
    });

    testWidgets('WONEPRPC114-P7: the section follows an adopt it did not make '
        '[0923]', (tester) async {
      // Hydration lands after the first frame, so the panel can be on screen
      // showing the defaults when the container is finally read.
      final preferences = WebworkPreferencesController();
      final state = buildState(preferences: preferences);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      expect(find.text('Follow the system'), findsOneWidget);

      preferences.adopt(const WebworkRoamingPreferences(
          themeMode: WebworkThemeMode.dark));
      await tester.pump();

      expect(find.text('Dark'), findsOneWidget);
    });
  });
}
