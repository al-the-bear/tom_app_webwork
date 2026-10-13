/// The golden harness: real fonts, the real shell, the real registration.
///
/// A golden is only worth having if a person (or an agent) can look at it and
/// say whether it is right. Flutter's test binding draws every glyph as an
/// Ahem box unless a font is loaded, so a shot of a text section would show
/// grey bars whatever the section held — exactly the case this harness exists
/// to catch. [loadGoldenFonts] loads Roboto and the Material icon font from the
/// Flutter SDK the test runs on, and registers Roboto under the monospace
/// family names the bodies ask for too, so code and formulas are readable
/// rather than missing.
///
/// Goldens are compared on macOS only: font rasterisation differs per
/// platform, and a baseline that passes on one host and fails on the next is a
/// baseline nobody trusts. [goldenSkipReason] says so on other hosts.
///
/// A failed comparison writes its images to `testlog/goldens/` (gitignored),
/// never beside the test, so a failure leaves nothing for a commit to sweep up.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

import 'contrast_check.dart';

export 'contrast_check.dart';

/// Why a golden case does not run here, or null where it does.
final String? goldenSkipReason = Platform.isMacOS
    ? null
    : 'goldens are baselined on macOS only (font rasterisation differs per '
        'platform)';

/// The day every calendar shot opens on.
///
/// `WebworkCalendarView` opens on the device's today unless told otherwise,
/// so a shot taken through the bare registration would change every day.
/// See [registerGoldenContentViews].
final DateTime goldenCalendarDay = DateTime(2026, 3, 18);

/// The local offset the calendar baselines were taken at (Europe/Berlin in
/// March).
const Duration goldenCalendarOffset = Duration(hours: 1);

/// The desktop window every tab shot is taken in.
const Size goldenDesktopSize = Size(1280, 800);

/// The phone window (D4 §3.9, below 600 lp).
const Size goldenPhoneSize = Size(390, 844);

String _flutterRoot() {
  final env = Platform.environment['FLUTTER_ROOT'];
  if (env != null && env.isNotEmpty) return env;
  // `flutter test` runs the test inside the SDK's own engine; the executable
  // sits under <root>/bin/cache/artifacts/engine/<platform>/.
  var dir = File(Platform.resolvedExecutable).parent;
  while (dir.parent.path != dir.path) {
    if (File(p.join(dir.path, 'bin', 'flutter')).existsSync()) return dir.path;
    dir = dir.parent;
  }
  throw StateError('the Flutter SDK root could not be located; set FLUTTER_ROOT');
}

Future<void> _load(String family, List<String> files) async {
  final dir = p.join(
    _flutterRoot(),
    'bin',
    'cache',
    'artifacts',
    'material_fonts',
  );
  final loader = FontLoader(family);
  for (final name in files) {
    final bytes = File(p.join(dir, name)).readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}

/// Loads the fonts every golden is drawn with. Call once, in `setUpAll`.
Future<void> loadGoldenFonts() async {
  const roboto = [
    'Roboto-Regular.ttf',
    'Roboto-Bold.ttf',
    'Roboto-Italic.ttf',
    'Roboto-BoldItalic.ttf',
    'Roboto-Medium.ttf',
    'Roboto-Light.ttf',
  ];
  await _load('Roboto', roboto);
  // The test binding's default family and the monospace names the bodies use:
  // readable text matters more here than the exact face.
  for (final family in const [
    // The test engine's default family: what a TextStyle with no family —
    // appflowy_editor's own — resolves to under `flutter test`.
    'FlutterTest',
    'Ahem',
    '.SF UI Text',
    '.SF UI Display',
    '.AppleSystemUIFont',
    // What Material resolves to under the iOS target platform, which the
    // phone shots are drawn as.
    'CupertinoSystemText',
    'CupertinoSystemDisplay',
    '.SF Pro Text',
    '.SF Pro Display',
    'monospace',
    'Courier',
    'Menlo',
    'RobotoMono',
    'Roboto Mono',
  ]) {
    await _load(family, roboto);
  }
  await _load('MaterialIcons', const ['MaterialIcons-Regular.otf']);
}

/// Sends a failed comparison's images to `testlog/goldens/` instead of a
/// `failures/` folder beside the test.
class TestlogGoldenComparator extends LocalFileComparator {
  TestlogGoldenComparator(super.testFile, this.failureDir);

  /// Where failure images go.
  final Uri failureDir;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final result = await GoldenFileComparator.compareLists(
      imageBytes,
      await getGoldenBytes(golden),
    );
    if (result.passed) {
      result.dispose();
      return true;
    }
    final error = await generateFailureOutput(result, golden, failureDir);
    result.dispose();
    throw FlutterError(error);
  }
}

/// Installs [TestlogGoldenComparator] for the test file at [testFile].
void useTestlogComparator(String testFile) {
  final packageRoot = Directory.current.path;
  final failures = Directory(p.join(packageRoot, 'testlog', 'goldens'))
    ..createSync(recursive: true);
  goldenFileComparator = TestlogGoldenComparator(
    Uri.file(p.join(packageRoot, testFile)),
    Uri.directory(failures.path),
  );
}

/// The real content-view registration, with one deterministic override: the
/// calendar opens on [goldenCalendarDay] instead of the device's today. Every
/// other argument is the one `registerWebworkContentViews` passes.
void registerGoldenContentViews(WebworkAppState app) {
  registerWebworkContentViews(app);
  app.registry.register(
    WebworkSectionType.calendar,
    (context, data) => WebworkCalendarView(
      key: ValueKey(data.section.id),
      onBlockSelected: data.onBlockSelected,
      annotations: data.annotations,
      scope: data.scope,
      section: data.section,
      readOnly: data.readOnly,
      onChanged: data.onChanged,
      onActionFocus: data.onActionFocus,
      initialFocusedDay: goldenCalendarDay,
    ),
  );
}

/// The shell state every golden is drawn in.
WebworkAppState buildGoldenState() {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: WebworkInMemoryKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [WebworkLocalFileSystemStorage()],
    ),
    keys: keys,
  );
  registerGoldenContentViews(state);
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

/// Asserts [marker] is on screen and that the shell matches [goldenName].
///
/// The marker is checked first in an ordinary run, so an empty body fails with
/// [reason] rather than with "no such golden". Under `--update-goldens` the
/// shot is written first, so a failing case still leaves its picture behind
/// for review — that picture is evidence, never a baseline to commit.
Future<void> expectShot(
  WidgetTester tester, {
  required String marker,
  required String reason,
  required String goldenName,
}) async {
  Future<void> shot() => expectGolden(
        tester,
        find.byType(WebworkShell),
        'macos/$goldenName.png',
      );
  // Scoped to the editor area: the Explorer and the TOC name every section,
  // so an unscoped search for a headline-like marker passes on the tree while
  // the body shows nothing — which is how a container tab reading "(empty
  // section)" first passed here.
  void content() => expect(
        find.descendant(
          of: find.byType(WebworkSectionEditor),
          matching: find.textContaining(marker, findRichText: true),
        ),
        findsWidgets,
        reason: reason,
      );
  if (autoUpdateGoldenFiles) {
    await shot();
    content();
  } else {
    content();
    await shot();
  }
}

/// Cases whose shot shows a defect, keyed by golden name: the todo that makes
/// the case green and what the shot shows today.
///
/// A known-red case is skipped with that sentence rather than baselined — a
/// baseline of a defect would make the defect the expected output. The todo
/// that fixes it removes the entry, regenerates the shot and reviews it.
const Map<String, String> knownRedCases = {};

/// Why [goldenName] does not run: the platform rule, then [knownRedCases].
String? goldenSkipFor(String goldenName) {
  final platform = goldenSkipReason;
  if (platform != null) return platform;
  // A calendar shows each appointment in UTC and in the device's local time
  // (D9 §3.5), so its picture holds the host's offset on the fixture day.
  if (goldenName.startsWith('calendar') &&
      goldenCalendarDay.timeZoneOffset != goldenCalendarOffset) {
    return 'the calendar shots show device-local times and were baselined '
        'at UTC+01:00 on ${goldenCalendarDay.toIso8601String()}';
  }
  final red = knownRedCases[goldenName];
  return red == null ? null : 'KNOWN RED until $red';
}

/// A golden case named after its shot: skipped — with the reason in the
/// report, which `testWidgets`' boolean `skip` cannot carry — when
/// [goldenSkipFor] says so.
void goldenTestWidgets(
  String description,
  String goldenName,
  Future<void> Function(WidgetTester tester) body,
) {
  testWidgets(description, (tester) async {
    final skip = goldenSkipFor(goldenName);
    if (skip != null) {
      markTestSkipped(skip);
      return;
    }
    await body(tester);
  });
}

/// Compares [finder] with the golden at [path] — after the contrast check
/// (`expectReadable`, wonetestb4), so every golden case also asserts that
/// what it shows can be read. Every shot goes through here.
///
/// Under `--update-goldens` the picture is written first, so a case that
/// fails the check still leaves its evidence behind; that picture is not a
/// baseline to commit.
Future<void> expectGolden(WidgetTester tester, Finder finder, String path) async {
  // A file that forgot the comparator writes its failures beside the test,
  // where they get committed; say so instead of comparing.
  expect(goldenFileComparator, isA<TestlogGoldenComparator>(),
      reason: 'call useTestlogComparator in the file\'s setUpAll');
  if (autoUpdateGoldenFiles) {
    await expectLater(finder, matchesGoldenFile(path));
    expectReadable(tester, finder, shot: path);
    return;
  }
  expectReadable(tester, finder, shot: path);
  await expectLater(finder, matchesGoldenFile(path));
}
