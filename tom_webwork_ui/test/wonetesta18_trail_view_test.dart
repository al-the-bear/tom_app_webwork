/// wonetesta18 — D13 §12.5 / D4 §2.2: the AI trail view in the shell. The
/// view itself — its entries, tabs, filter, Copy, the header and the sessions
/// — is `tom_reusable_ui`'s and tested there (`test/trail_view_test.dart`).
///
/// * P1–P5 — the panel in the shell: docked below the editing area, absent
///   without trails, opened by a starting run (and not when auto-open is off),
///   the splitter writing once per drag, the layout reset, the settings
///   switch, and the phone's bottom sheet from the chip.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_core_llm/tom_core_llm.dart';

const _root = '00000000-0000-4000-8000-0000000018a1';
const _locator = 'mem:/data/trail.webwork';

void _run(
  LlmTrails trails,
  String session,
  String run, {
  WebworkAiTask task = WebworkAiTask.agent,
  bool end = true,
  String answer = 'The answer has **bold** text.',
}) {
  trails
    ..record(session, LlmRunStarted(purpose: (task).name, providerId: 'hosted'),
        runId: run)
    ..record(session, const LlmUserPrompt(instruction: 'Rename it'),
        runId: run)
    ..record(session, const LlmSystemInit(model: 'claude-test'),
        runId: run)
    ..record(session, const LlmThinkingDelta('First I look.\nThen I act.'),
        runId: run)
    ..record(session, LlmTextDelta(answer), runId: run)
    ..record(
      session,
      LlmToolCall(
        callId: '$run-c1',
        name: 'webwork_get_section',
        arguments: const {'sectionId': 'abc'},
      ),
      runId: run,
    )
    ..record(
      session,
      LlmToolResult(
        callId: '$run-c1',
        isError: false,
        text: 'Chapter 1',
        fullLength: 9,
      ),
      runId: run,
    )
    ..record(
      session,
      LlmToolCall(callId: '$run-c2', name: 'webwork_update_section'),
      runId: run,
    )
    ..record(
      session,
      LlmToolResult(
        callId: '$run-c2',
        isError: true,
        text: 'E_NOT_FOUND',
        fullLength: 11,
      ),
      runId: run,
    )
    ..record(session, const LlmRetry(attempt: 2, cause: 'overloaded'),
        runId: run)
    ..record(session, const LlmUsage(
        inputTokens: 120, outputTokens: 40, costUsd: 0.0021), runId: run);
  if (end) {
    trails.record(
      session,
      LlmRunCompleted(report: _report, toolCalls: 2, duration: Duration(milliseconds: 2300)),
      runId: run,
    );
  }
}

WebworkAppState _state({TomAiTrailController? trail}) {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: [MemoryStorage(MemoryRemote())],
      codecs: const [WebworkBundleDocumentCodec()],
    ),
    keys: keys,
    aiTrail: trail,
  );
}

Future<WebworkAppState> _shell(
  WidgetTester tester, {
  TomAiTrailController? trail,
  Size size = const Size(1200, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final state = _state(trail: trail);
  addTearDown(state.dispose);
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: state,
      child: const Scaffold(body: WebworkShell()),
    ),
  ));
  state.workspace.openDocument(WebworkOpenDocument(
    locator: _locator,
    document: WebworkDocument.of(rootId: _root, sections: [
      WebworkSection(
        id: _root,
        headline: 'Notes',
        type: WebworkSectionType.text,
        content: {'text': 'Body.'},
      ),
    ]),
  ));
  state.workspace.openSection(locator: _locator, sectionId: _root);
  await tester.pump();
  return state;
}

void main() {
  testWidgets('WONETESTA18-P1: a root without trails has no panel and no chip '
      '[1012]',
      (tester) async {
    await _shell(tester);
    expect(find.byKey(const Key('tom-ai-trail-chip')), findsNothing);
    expect(find.byKey(const Key('tom-ai-trail-panel')), findsNothing);
  });

  testWidgets('WONETESTA18-P2: a starting run opens the panel and writes the '
      'state; with auto-open off it stays closed [1012]', (tester) async {
    final trails = LlmTrails();
    final writes = <(bool, double)>[];
    final c = TomAiTrailController(trails: trails)
      ..persistPanel = (open, height) async {
        writes.add((open, height));
        return true;
      };
    final state = await _shell(tester, trail: c);
    expect(find.byKey(const Key('tom-ai-trail-chip')), findsOneWidget);
    expect(find.byKey(const Key('tom-ai-trail-panel')), findsNothing);

    _run(trails, 'default', 'r', end: false);
    await tester.pump();
    final panel = find.byKey(const Key('tom-ai-trail-panel'));
    expect(panel, findsOneWidget);
    expect(writes, [(true, TomAiTrailController.defaultHeight)]);
    // Below the editing area, the full width of the panes.
    final editor = tester.getRect(find.byType(WebworkEditorPane).first);
    final rect = tester.getRect(panel);
    expect(rect.top, greaterThanOrEqualTo(editor.bottom));
    expect(rect.left, editor.left);
    expect(tester.widget<Text>(
        find.byKey(const Key('tom-ai-trail-chip-count'))).data, '1');

    await tester.tap(find.byKey(const Key('tom-ai-trail-close')));
    await tester.pump();
    expect(panel, findsNothing);

    await c.applyAutoOpen(false);
    _run(trails, 'chat', 's');
    await tester.pump();
    expect(panel, findsNothing);
    expect(state.aiTrail.isOpen, isFalse);
  });

  testWidgets('WONETESTA18-P3: dragging the splitter resizes the panel and '
      'writes the height once, when the drag ends [1012]', (tester) async {
    final writes = <(bool, double)>[];
    final c = TomAiTrailController(trails: LlmTrails())
      ..adopt(open: true, height: 200)
      ..persistPanel = (open, height) async {
        writes.add((open, height));
        return true;
      };
    await _shell(tester, trail: c);
    expect(tester.getSize(find.byKey(const Key('tom-ai-trail-panel'))).height,
        200);
    await tester.drag(
        find.byKey(const Key('tom-ai-trail-splitter')), const Offset(0, -80));
    await tester.pump();
    expect(tester.getSize(find.byKey(const Key('tom-ai-trail-panel'))).height,
        closeTo(280, 0.5));
    expect(writes, hasLength(1));
    expect(writes.single.$2, closeTo(280, 0.5));
  });

  testWidgets('WONETESTA18-P4: the layout reset closes the panel at its '
      'default height; the settings switch writes auto-open [1012]',
      (tester) async {
    final autoOpen = <bool>[];
    final c = TomAiTrailController(trails: LlmTrails())
      ..adopt(open: true, height: 320)
      ..persistAutoOpen = (value) async {
        autoOpen.add(value);
        return true;
      };
    final state = await _shell(tester, trail: c);
    state.workspace.setActivityArea(WebworkActivityArea.settings);
    await tester.pump();
    await tester.tap(find.text('This device'));
    await tester.pumpAndSettle();

    final toggle = find.byKey(const Key('webwork-settings-ai-trail-auto-open'));
    await tester.scrollUntilVisible(toggle, 100,
        scrollable: find.descendant(
            of: find.byKey(const Key('webwork-settings-panel')),
            matching: find.byType(Scrollable)).first);
    await tester.tap(toggle);
    await tester.pump();
    expect(autoOpen, [false]);
    expect(c.autoOpen, isFalse);

    final reset = find.byKey(const Key('webwork-settings-layout-reset'));
    await tester.scrollUntilVisible(reset, -100,
        scrollable: find.descendant(
            of: find.byKey(const Key('webwork-settings-panel')),
            matching: find.byType(Scrollable)).first);
    await tester.tap(reset);
    await tester.pumpAndSettle();
    expect(c.isOpen, isFalse);
    expect(c.height, TomAiTrailController.defaultHeight);
  });

  testWidgets('WONETESTA18-P5: on the phone the chip counts running sessions '
      'and opens the trail as a bottom sheet [1012]', (tester) async {
    final trails = LlmTrails();
    final c = TomAiTrailController(trails: trails);
    await _shell(tester, trail: c, size: const Size(360, 800));
    _run(trails, 'default', 'a', end: false);
    _run(trails, 'chat', 'b', end: false);
    await tester.pump();
    expect(find.byKey(const Key('tom-ai-trail-panel')), findsNothing);
    expect(tester.widget<Text>(
        find.byKey(const Key('tom-ai-trail-chip-count'))).data, '2');

    await tester.tap(find.byKey(const Key('tom-ai-trail-chip')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('tom-ai-trail-sheet')), findsOneWidget);
    expect(find.byKey(const Key('tom-ai-trail-tab-chat')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tom-ai-trail-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('tom-ai-trail-sheet')), findsNothing);
  });
}

const _report = LlmCallReport(
  providerId: 'fake',
  modelId: '',
  anchorHash: '',
  promptHash: '',
  tokensIn: 0,
  tokensOut: 0,
  retries: 0,
  wallClockMs: 0,
);
