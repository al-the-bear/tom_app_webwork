/// wonetestb22 — D13 §12.1 / §12.5: runs started from the shell are docked
/// in their sessions' trail tabs, so a second session's run can be started
/// while the first streams, both run at once, and the user switches between
/// them and watches each.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_testkit/fake_ai_run.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'support/ai_run_host.dart';

const idRoot = '00000000-0000-4000-8000-0000000b2200';
const idA = '00000000-0000-4000-8000-0000000b2201';
const idB = '00000000-0000-4000-8000-0000000b2202';
const locator = '/docs/garden.webwork';

/// A provider whose every request streams until the test ends it.
class _LiveProvider extends WebworkAiProvider {
  final List<WebworkAiRequest> requests = [];

  /// The open stream of each request, by session.
  final Map<String, StreamController<String>> live = {};
  int cancels = 0;

  @override
  bool get isAvailable => true;

  @override
  String? get unavailableReason => null;

  @override
  WebworkAiCapabilities get capabilities => const WebworkAiCapabilities(
        canComplete: true,
        canEmbed: false,
        canUseTools: true,
        maxContextTokens: 8000,
      );

  @override
  Stream<WebworkAiTrailEvent> run(WebworkAiRequest request) {
    requests.add(request);
    late final StreamController<String> controller;
    controller = StreamController<String>(onCancel: () {
      if (!controller.isClosed) cancels++;
    });
    live[request.sessionId ?? webworkAiSessionFor(request.task)] = controller;
    return fakeAiRun(request, controller.stream);
  }

  @override
  Future<List<double>> embed(String text) => throw UnsupportedError('no');
}

WebworkSection _text(String id, String headline) => WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      content: {'format': webworkDocFormat, 'blocks': <Object?>[]},
    );

({WebworkAppState app, _LiveProvider provider}) _harness() {
  final provider = _LiveProvider();
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    ai: WebworkAiController(provider: provider),
  );
  final document = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Garden',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: idA)),
        WebworkChild(ref: WebworkRef(sectionId: idB)),
      ],
    ),
    _text(idA, 'Beds'),
    _text(idB, 'Watering'),
  ])
    ..markClean();
  app.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: document),
  );
  app.workspace.openSection(locator: locator, sectionId: idA);
  return (app: app, provider: provider);
}

Future<void> _mount(WidgetTester tester, WebworkAppState app) async {
  tester.view.physicalSize = const Size(900, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: app,
      child: const Scaffold(body: SafeArea(child: AiRunHost())),
    ),
  ));
  await tester.pumpAndSettle();
}

/// Picks [item] from the frame's AI menu. Pumps rather than settles: a run
/// already streaming shows a spinner that never settles.
Future<void> _menu(WidgetTester tester, String item) async {
  await tester.tap(find.byKey(const Key('webwork-action-ai')));
  await _frames(tester);
  await tester.tap(find.byKey(Key(item)));
  await _frames(tester);
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Summarize on Beds, streaming in `default`; then the agent on Watering.
Future<void> _twoRuns(
  WidgetTester tester,
  ({WebworkAppState app, _LiveProvider provider}) h,
) async {
  await _mount(tester, h.app);
  await _menu(tester, 'webwork-ai-summarize');
  h.provider.live[webworkAiDefaultSession]!.add('Three beds');
  await _frames(tester);

  // The shell stays usable: another section opens, and its menu works.
  h.app.workspace.openSection(locator: locator, sectionId: idB);
  await _frames(tester);
  await _menu(tester, 'webwork-ai-agent');
  await tester.enterText(
    find.byKey(const Key('webwork-agent-run-instruction')),
    'Water the beds',
  );
  await tester.tap(find.byKey(const Key('webwork-agent-run-start')));
  await _frames(tester);
}

void main() {
  testWidgets('WONETESTB22-C1: a summarize and an agent run started from the '
      'UI stream in two sessions at once, each in its own tab [1019]',
      (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    await _twoRuns(tester, h);

    expect(h.provider.requests.map((r) => r.sessionId),
        [webworkAiDefaultSession, webworkAiChatSession]);
    expect(h.provider.cancels, 0,
        reason: 'starting the second run left the first running');
    final trail = h.app.aiTrail;
    expect(trail.isRunning(webworkAiDefaultSession), isTrue);
    expect(trail.isRunning(webworkAiChatSession), isTrue);
    expect(find.byKey(const Key('webwork-ai-trail-running-default')),
        findsOneWidget);
    expect(find.byKey(const Key('webwork-ai-trail-running-chat')),
        findsOneWidget);

    // The first run still streams while the second works.
    h.provider.live[webworkAiDefaultSession]!.add(', two paths.');
    await _frames(tester);
    await tester.tap(find.byKey(const Key('webwork-ai-trail-tab-default')));
    await _frames(tester);
    expect(
      tester.widget<Text>(find.byKey(const Key('webwork-ai-streaming'))).data,
      'Three beds, two paths.',
    );

    // Each ends on its own: the summary waits for a decision, marked on its
    // tab, while the agent is still working.
    await h.provider.live[webworkAiDefaultSession]!.close();
    await _frames(tester);
    expect(trail.needsDecision(webworkAiDefaultSession), isTrue);
    expect(find.byKey(const Key('webwork-ai-trail-deciding-default')),
        findsOneWidget);
    expect(find.byKey(const Key('webwork-ai-result')), findsOneWidget);
    expect(trail.isRunning(webworkAiChatSession), isTrue);

    await h.provider.live[webworkAiChatSession]!.close();
    await _frames(tester);
    await tester.tap(find.byKey(const Key('webwork-ai-trail-tab-chat')));
    await _frames(tester);
    expect(find.byKey(const Key('webwork-agent-run-accept')), findsOneWidget);
  });

  testWidgets('WONETESTB22-C2: a second run in a busy session is refused '
      'with a notice, and the first keeps running [1019]', (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    await _mount(tester, h.app);
    await _menu(tester, 'webwork-ai-summarize');
    await _menu(tester, 'webwork-ai-categorize');

    expect(h.provider.requests, hasLength(1));
    expect(h.provider.cancels, 0);
    expect(find.textContaining('already has a run'), findsOneWidget);
    expect(h.app.aiTrail.isRunning(webworkAiDefaultSession), isTrue);
  });

  testWidgets('WONETESTB22-C3: switching tabs keeps a run as it is, and the '
      'All tab lists every run and opens its tab [1019]', (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    await _mount(tester, h.app);
    await _menu(tester, 'webwork-ai-summarize');
    await _menu(tester, 'webwork-ai-agent');
    await tester.enterText(
      find.byKey(const Key('webwork-agent-run-instruction')),
      'Half an instruction',
    );

    await tester.tap(find.byKey(const Key('webwork-ai-trail-tab-all')));
    await _frames(tester);
    expect(find.byKey(const Key('webwork-ai-trail-run-default')),
        findsOneWidget);
    expect(find.byKey(const Key('webwork-ai-trail-run-chat')), findsOneWidget);
    expect(find.text('Agent: waiting for an instruction.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('webwork-ai-trail-run-chat')));
    await _frames(tester);
    expect(h.app.aiTrail.selected, webworkAiChatSession);
    expect(
      tester
          .widget<TextField>(
              find.byKey(const Key('webwork-agent-run-instruction')))
          .controller!
          .text,
      'Half an instruction',
    );
  });

  testWidgets('WONETESTB22-C4: closing the panel leaves a run running; '
      'discarding it cancels it [1019]', (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    await _mount(tester, h.app);
    await _menu(tester, 'webwork-ai-summarize');
    expect(h.app.aiTrail.isOpen, isTrue, reason: 'starting opens the panel');

    await h.app.aiTrail.setOpen(false);
    await _frames(tester);
    expect(h.provider.cancels, 0);
    expect(h.app.aiTrail.isRunning(webworkAiDefaultSession), isTrue);

    await tester.tap(find.byKey(const Key('webwork-ai-cancel')));
    await _frames(tester);
    expect(h.provider.cancels, 1);
    expect(h.app.aiTrail.dockedRun(webworkAiDefaultSession), isNull);
  });

  testWidgets('WONETESTB22-C5: a shell with no trail manager gains the trail '
      'panel when a run is docked [1019]', (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: WebworkAppScope(
        state: h.app,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    ));
    await tester.pumpAndSettle();
    expect(h.app.aiTrail.isAvailable, isFalse);
    expect(find.byKey(const Key('webwork-ai-trail-panel')), findsNothing);

    await _menu(tester, 'webwork-ai-summarize');
    expect(find.byKey(const Key('webwork-ai-trail-panel')), findsOneWidget);
    expect(find.byKey(const Key('webwork-ai-trail-dock-default')),
        findsOneWidget);
  });

  testWidgets('WONETESTB22-C6: on a phone, starting a run opens the trail '
      'sheet with the run docked in it [1019]', (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: WebworkAppScope(
        state: h.app,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    ));
    await tester.pumpAndSettle();

    await _menu(tester, 'webwork-ai-summarize');
    expect(find.byKey(const Key('webwork-ai-trail-sheet')), findsOneWidget);
    expect(find.byKey(const Key('webwork-ai-trail-dock-default')),
        findsOneWidget);

    // Closing the sheet leaves the run running.
    h.provider.live[webworkAiDefaultSession]!.add('Partial');
    await _frames(tester);
    await tester.tapAt(const Offset(195, 40));
    await _frames(tester);
    expect(find.byKey(const Key('webwork-ai-trail-sheet')), findsNothing);
    expect(h.provider.cancels, 0);
    expect(h.app.aiTrail.isRunning(webworkAiDefaultSession), isTrue);
  });
}
