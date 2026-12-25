/// The Webwork golden harness: the real shell, the real registration, a
/// stopped clock — over `tom_ui_testing`'s harness (`testing.dart`), which
/// loads the real fonts, keeps failure images in `testlog/goldens/`, skips a
/// known-red case with its reason, and checks every picture for content,
/// contrast and machine paths before comparing it.
///
/// The shell state runs on [goldenClock], so nothing in a shot depends on the
/// day or the zone, and every body is drawn through the bare registration.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_ui_testing/tom_ui_testing.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

/// The clock every golden is drawn with: stopped on the fixture day, reading
/// days at UTC+01:00 (Europe/Berlin in March).
///
/// The calendar opens on the app's [WebworkAppState.clock] and shows every
/// time in its frame (D9 §3.5), so with the clock fixed a shot is the same
/// whatever the day and the zone of the machine taking it.
final CalendarClock goldenClock = CalendarClock.fixed(
  DateTime.utc(2026, 3, 18, 9),
  offset: const Duration(hours: 1),
);

/// The desktop window every tab shot is taken in.
const Size goldenDesktopSize = Size(1280, 800);

/// The phone window (D4 §3.9, below 600 lp).
const Size goldenPhoneSize = Size(390, 844);

/// The shell state every golden is drawn in.
WebworkAppState buildGoldenState() {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    clock: goldenClock,
  );
  registerWebworkContentViews(state);
  return state;
}

/// Pumps the real shell at [size] with [document] open under [locator] and
/// [sectionId] in a tab.
Future<WebworkAppState> pumpGoldenShell(
  WidgetTester tester, {
  required WebworkDocument document,
  required String locator,
  required String sectionId,
  Size size = goldenDesktopSize,
  Brightness brightness = Brightness.light,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final state = buildGoldenState();
  addTearDown(state.dispose);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      // The roots' own themes, so a shot shows what a user sees.
      theme: webworkLightTheme(),
      darkTheme: webworkDarkTheme(),
      themeMode:
          brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    ),
  );
  state.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: document),
  );
  state.workspace.openSection(locator: locator, sectionId: sectionId);
  await tester.pumpAndSettle();
  return state;
}

/// Asserts [marker] is drawn in the editor area and that the shell matches
/// [goldenName] (`expectTomShot`).
///
/// Scoped to the editor area: the Explorer and the TOC name every section, so
/// an unscoped search for a headline-like marker passes on the tree while the
/// body shows nothing — which is how a container tab reading "(empty
/// section)" first passed here.
Future<void> expectShot(
  WidgetTester tester, {
  required String marker,
  required String reason,
  required String goldenName,
}) =>
    expectTomShot(
      tester,
      shot: find.byType(WebworkShell),
      content: find.byType(WebworkSectionEditor),
      marker: marker,
      reason: reason,
      path: 'macos/$goldenName.png',
    );

/// Cases whose shot shows a defect, keyed by golden name: the todo that makes
/// the case green and what the shot shows today.
///
/// A known-red case is skipped with that sentence rather than baselined — a
/// baseline of a defect would make the defect the expected output. The todo
/// that fixes it removes the entry, regenerates the shot and reviews it.
const Map<String, String> knownRedCases = {};

/// A golden case named after its shot, skipped with its reason on a
/// platform other than macOS or while [knownRedCases] lists it.
void goldenTestWidgets(
  String description,
  String goldenName,
  Future<void> Function(WidgetTester tester) body,
) =>
    tomGoldenTestWidgets(description, goldenName, body,
        knownRed: knownRedCases);
