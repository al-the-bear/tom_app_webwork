/// Support for the UI flow tests (wonetesta6): boot the real desktop root,
/// drive it, and keep a screenshot of every step for a person or an agent to
/// look at afterwards.
///
/// Every step also asserts on the widget tree, so a flow is green or red on its
/// own; the pictures are the evidence a reviewer reads. They go to
/// `testlog/ui_flows/<flow>/<nn>_<step>.png` (gitignored).
///
/// The flows run headless under `flutter test` rather than as a desktop
/// integration test: the real root (`WebworkApp`) is booted exactly as the
/// app boots it, with real fonts loaded so a screenshot is readable, and
/// real file and isolate work is waited for with `runAsync`. A desktop
/// integration run needs its window in front — macOS does not draw an
/// occluded app, and two runs on a workstation in use stalled at 0 % CPU
/// waiting for a frame — so a flow that depends on it is a flow that fails
/// for a reason that has nothing to do with the app.
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_agent_sdk/tom_core_agent_sdk.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_core_llm/tom_core_llm.dart';

/// Where the screenshots of every flow go.
final Directory uiFlowRoot = Directory(
  '${Directory.current.path}/testlog/ui_flows',
);

/// One flow: its booted app, its data directory and its numbered screenshots.
class UiFlow {
  UiFlow(this.name)
    : _dir = Directory('${uiFlowRoot.path}/$name'),
      data = Directory.systemTemp.createTempSync('webwork_flow_$name');

  final String name;
  final Directory _dir;

  /// The app's data directory — device settings, journals, caches.
  final Directory data;

  /// Where this flow's documents live.
  late final Directory docs = Directory('${data.path}/docs')
    ..createSync(recursive: true);

  final GlobalKey _boundary = GlobalKey();
  int _step = 0;

  /// The answers the fake AI gives, in order.
  final FakeAiTransport ai = FakeAiTransport();

  /// Boots the real desktop root at [size] and returns its app state.
  ///
  /// [transport] replaces the scripted [ai]; [trailDirectory] is where the
  /// root writes the §12.6 trail files (by default under its data directory).
  Future<WebworkAppState> boot(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
    AgentSdkServerTransport? transport,
    String? trailDirectory,
  }) async {
    if (_step == 0 && _dir.existsSync()) _dir.deleteSync(recursive: true);
    _dir.createSync(recursive: true);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: _boundary,
        child: WebworkApp(
          dataDirectory: data.path,
          auditLog: AgentMemoryAuditLog(),
          secrets: TomInMemorySecretStore(),
          // The stand-in transport's state is the test's, so its sessions run here.
          aiSessions: AgentSdkSessionManager(
            hosting: AgentSdkSessionHosting.inProcess,
          ),
          aiTransports: (_) => [transport ?? ai],
          trailDirectory: trailDirectory,
        ),
      ),
    );
    await settle(tester);
    return WebworkAppState.of(tester.element(find.byType(WebworkShell)));
  }

  /// Tears the root down — the "quit" of a relaunch — and waits for it.
  Future<void> quit(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  }

  /// Saves a PNG of the whole window as step [step].
  Future<void> shot(WidgetTester tester, String step) async {
    await settle(tester);
    _step++;
    final boundary =
        _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final file = File(
      '${_dir.path}/${_step.toString().padLeft(2, '0')}_$step.png',
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      file.writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  /// Runs real asynchronous work — file I/O, an isolate — to completion.
  ///
  /// An error [work] throws is rethrown here: `runAsync` would otherwise
  /// report it to the test as a failure of its own and return null, so a step
  /// that expects a refusal could never catch one.
  Future<T> real<T>(WidgetTester tester, Future<T> Function() work) async {
    final outcome = await tester.runAsync(() async {
      try {
        return (value: await work(), error: null, stack: null);
      } catch (error, stack) {
        return (value: null, error: error, stack: stack);
      }
    });
    if (outcome!.error case final error?) {
      Error.throwWithStackTrace(error, outcome.stack!);
    }
    return outcome.value as T;
  }
}

/// Lets the frame settle; a view that keeps scheduling frames (a spinner, a
/// ticking clock) is given a bounded number of frames instead of failing.
Future<void> settle(WidgetTester tester) async {
  try {
    await tester.pumpAndSettle(
      const Duration(milliseconds: 50),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 5),
    );
  } on FlutterError {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }
}

/// Waits in real time until [condition] holds, pumping frames.
///
/// Each round gives real time to real work (`runAsync`) and then a frame, so
/// a save's file I/O or a script's isolate can finish and its result be
/// drawn.
Future<void> waitFor(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 60),
  String what = 'the condition',
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for $what');
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await settle(tester);
}

/// Taps [finder] after scrolling it into view.
Future<void> tapOn(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder.first);
  await settle(tester);
  await tester.tap(finder.first);
  await settle(tester);
}

/// Opens the context menu of the tree row for [sectionId] and picks [actionId].
Future<void> treeAction(
  WidgetTester tester,
  String sectionId,
  String actionId,
) async {
  final row = find.byKey(Key('webwork-tree-row-$sectionId'));
  final expandable = find.byKey(Key('webwork-tree-expand-$sectionId'));
  final target = tester.any(row) ? row : expandable;
  await tester.ensureVisible(target);
  // The row's long press opens the same menu as a right click
  // (`_showRowMenu`); a synthetic secondary tap opened it only the first time.
  await tester.longPress(target);
  await settle(tester);
  await tapOn(tester, find.byKey(Key('webwork-tree-$actionId')));
}

/// Creates a section of [type] named [headline] under [parentId] through the
/// "New section…" action — the tree row selected, then its shortcut, Alt+N —
/// and returns its id.
Future<String> newSection(
  WidgetTester tester,
  WebworkAppState app,
  String locator, {
  required String parentId,
  required WebworkSectionType type,
  required String headline,
}) async {
  final before = app.workspace.documents[locator]!.sections.keys.toSet();
  // The action the tree row's menu and the Alt+N shortcut run, started on
  // the parent's tab; its dialog is then driven as a user drives it.
  app.workspace.openSection(locator: locator, sectionId: parentId);
  await settle(tester);
  final running = webworkAction('webwork.newSection').run(
    tester.element(find.byType(WebworkShell)),
    app,
    WebworkActionFocus.editorOf(app),
  );
  await settle(tester);
  expect(find.byKey(const Key('webwork-new-section-dialog')), findsOneWidget);
  await tester.enterText(
    find.byKey(const Key('webwork-new-section-headline')),
    headline,
  );
  await tester.tap(find.byKey(const Key('webwork-new-section-type')));
  await settle(tester);
  await tester.tap(find.text(webworkSectionTypeLabel(type)).last);
  await settle(tester);
  await tester.tap(find.byKey(const Key('webwork-new-section-create')));
  await settle(tester);
  await running;
  await settle(tester);
  final created = app.workspace.documents[locator]!.sections.keys
      .toSet()
      .difference(before);
  expect(created, hasLength(1), reason: 'one $type section was created');
  return created.single;
}

/// A scripted AI transport: answers each completion with the next answer.
class FakeAiTransport implements AgentSdkServerTransport {
  /// Lives only where it was made: its state is the test's.
  @override
  AgentSdkServerTransport Function()? get sessionCopy => null;

  final List<String> answers = [];
  final List<AgentSdkCompletionRequest> received = [];
  bool _connected = false;

  @override
  String get id => 'ui-flow-fake';

  @override
  LlmCapabilities get capabilities => const LlmCapabilities(
    canComplete: true,
    canEmbed: false,
    maxContextTokens: 100000,
  );

  @override
  bool get isConnected => _connected;

  @override
  String? get unavailableReason => null;

  @override
  String? get selectionNotice => null;

  @override
  Future<bool> probe() async => true;

  @override
  Future<void> connect() async => _connected = true;

  @override
  Stream<AgentSdkCompletionEvent> complete(AgentSdkCompletionRequest request) {
    received.add(request);
    final answer = answers.isEmpty ? 'An answer.' : answers.removeAt(0);
    return Stream.value(AgentSdkTrailed(LlmTextDelta(answer)));
  }

  @override
  Future<void> close() async => _connected = false;
}
