/// wonetesta18 — D13 §12.5 / D4 §2.2: the AI trail view.
///
/// * V1–V3 — the view: every entry kind, two concurrent sessions in two tabs
///   and the All tab, closing a tab, the filter, Copy.
/// * V4–V5 — thinking and long tool results collapse and expand; the view
///   follows new entries until the reader scrolls up.
/// * V6 — the header: memory, a written file, and the memory-only switch.
/// * P1–P5 — the panel in the shell: docked below the editing area, absent
///   without trails, opened by a starting run (and not when auto-open is off),
///   the splitter writing once per drag, the layout reset, the settings
///   switch, and the phone's bottom sheet from the chip.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _root = '00000000-0000-4000-8000-0000000018a1';
const _locator = 'mem:/data/trail.webwork';

void _run(
  WebworkAiTrails trails,
  String session,
  String run, {
  WebworkAiTask task = WebworkAiTask.agent,
  bool end = true,
  String answer = 'The answer has **bold** text.',
}) {
  trails
    ..record(session, WebworkAiRunStarted(task: task, transportId: 'hosted'),
        runId: run)
    ..record(session, const WebworkAiUserPrompt(instruction: 'Rename it'),
        runId: run)
    ..record(session, const WebworkAiSystemInit(model: 'claude-test'),
        runId: run)
    ..record(session, const WebworkAiThinkingDelta('First I look.\nThen I act.'),
        runId: run)
    ..record(session, WebworkAiTextDelta(answer), runId: run)
    ..record(
      session,
      WebworkAiToolCall(
        callId: '$run-c1',
        name: 'webwork_get_section',
        arguments: const {'sectionId': 'abc'},
      ),
      runId: run,
    )
    ..record(
      session,
      WebworkAiToolResult(
        callId: '$run-c1',
        isError: false,
        text: 'Chapter 1',
        fullLength: 9,
      ),
      runId: run,
    )
    ..record(
      session,
      WebworkAiToolCall(callId: '$run-c2', name: 'webwork_update_section'),
      runId: run,
    )
    ..record(
      session,
      WebworkAiToolResult(
        callId: '$run-c2',
        isError: true,
        text: 'E_NOT_FOUND',
        fullLength: 11,
      ),
      runId: run,
    )
    ..record(session, const WebworkAiRetry(attempt: 2, cause: 'overloaded'),
        runId: run)
    ..record(session, const WebworkAiUsage(
        inputTokens: 120, outputTokens: 40, costUsd: 0.0021), runId: run);
  if (end) {
    trails.record(
      session,
      const WebworkAiRunEnded(WebworkAiRunOutcome.completed,
          toolCalls: 2, duration: Duration(milliseconds: 2300)),
      runId: run,
    );
  }
}

Widget _view(WebworkAiTrailController controller) => MaterialApp(
      home: Scaffold(body: WebworkAiTrailView(controller: controller)),
    );

WebworkAppState _state({WebworkAiTrailController? trail}) {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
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
  WebworkAiTrailController? trail,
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
  testWidgets('WONETESTA18-V1: every entry kind renders: header, thinking, '
      'Markdown text, tool cards with status and result, notices and the '
      'summary [1012]', (tester) async {
    final trails = WebworkAiTrails();
    final c = WebworkAiTrailController(trails: trails)..select('default');
    addTearDown(c.dispose);
    _run(trails, 'default', 'r1');
    trails.record('default', const WebworkAiStall(Duration(seconds: 120)),
        runId: 'r1');
    await tester.pumpWidget(_view(c));

    expect(find.text('Rename it'), findsOneWidget);
    expect(find.textContaining('agent · hosted · claude-test'), findsOneWidget);
    expect(find.text('Thinking'), findsOneWidget);
    // Collapsed: only the first line, dimmed.
    expect(find.byKey(const Key('webwork-ai-trail-thinking-text')),
        findsNothing);
    expect(find.text('First I look.'), findsOneWidget);
    // Markdown: the bold run is its own span.
    final answer = tester.widget<SelectableText>(find.byWidgetPredicate((w) =>
        w is SelectableText &&
        (w.textSpan?.toPlainText() ?? '') == 'The answer has bold text.'));
    final spans = <TextSpan>[];
    void collect(InlineSpan span) {
      if (span is TextSpan) {
        spans.add(span);
        span.children?.forEach(collect);
      }
    }

    collect(answer.textSpan!);
    final bold = spans.firstWhere((s) =>
        s.style?.fontWeight == FontWeight.bold && s.toPlainText() == 'bold');
    expect(bold.style?.fontWeight, FontWeight.bold);
    expect(find.text('webwork_get_section'), findsOneWidget);
    expect(find.textContaining('"sectionId": "abc"'), findsOneWidget);
    expect(tester.widget<Text>(
        find.byKey(const Key('webwork-ai-trail-tool-status-r1-c1'))).data,
        'done');
    expect(tester.widget<Text>(
        find.byKey(const Key('webwork-ai-trail-tool-status-r1-c2'))).data,
        'error');
    final error = tester.widget<SelectableText>(
        find.byKey(const Key('webwork-ai-trail-tool-result-r1-c2')));
    expect(error.style?.color,
        Theme.of(tester.element(find.byType(WebworkAiTrailView)))
            .colorScheme
            .error);
    expect(find.textContaining('Retrying (attempt 2): overloaded.'),
        findsOneWidget);
    expect(find.textContaining('Nothing arrived for 120 s'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('webwork-ai-trail-summary')))
        .data,
        'completed · 2.3 s · 2 tool calls · claude-test · 120 in · 40 out · '
        '\$0.0021');
  });

  testWidgets('WONETESTA18-V2: two concurrent sessions show in two tabs, each '
      'marked running, and interleaved under All with their names [1012]',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final trails = WebworkAiTrails();
    final c = WebworkAiTrailController(trails: trails);
    addTearDown(c.dispose);
    await tester.pumpWidget(_view(c));
    _run(trails, 'default', 'a', task: WebworkAiTask.summarize, end: false,
        answer: 'Summary text.');
    _run(trails, 'chat', 'b', end: false, answer: 'Chat text.');
    await tester.pump();

    expect(find.byKey(const Key('webwork-ai-trail-tab-all')), findsOneWidget);
    expect(find.byKey(const Key('webwork-ai-trail-tab-default')), findsOneWidget);
    expect(find.byKey(const Key('webwork-ai-trail-tab-chat')), findsOneWidget);
    expect(find.byKey(const Key('webwork-ai-trail-running-default')),
        findsOneWidget);
    expect(find.byKey(const Key('webwork-ai-trail-running-chat')),
        findsOneWidget);
    expect(c.runningCount, 2);
    // All: both answers, each entry badged with its session.
    expect(find.text('Summary text.'), findsOneWidget);
    expect(find.text('Chat text.'), findsOneWidget);
    expect(find.text('chat'), findsWidgets);

    await tester.tap(find.byKey(const Key('webwork-ai-trail-tab-chat')));
    await tester.pump();
    expect(find.text('Chat text.'), findsOneWidget);
    expect(find.text('Summary text.'), findsNothing);

    trails.record('chat', const WebworkAiRunEnded(WebworkAiRunOutcome.completed),
        runId: 'b');
    await tester.pump();
    expect(find.byKey(const Key('webwork-ai-trail-running-chat')), findsNothing);
    expect(c.runningCount, 1);
  });

  testWidgets('WONETESTA18-V3: closing a tab clears that session\'s trail; '
      'the filter hides a kind; Copy and Copy all reach the clipboard [1012]',
      (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    final trails = WebworkAiTrails();
    final c = WebworkAiTrailController(trails: trails);
    addTearDown(c.dispose);
    _run(trails, 'default', 'a');
    _run(trails, 'chat', 'b');
    await tester.pumpWidget(_view(c));

    await tester.tap(find.byKey(const Key('webwork-ai-trail-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-ai-trail-filter-tool')));
    await tester.pumpAndSettle();
    expect(find.text('webwork_get_section'), findsNothing);
    expect(c.hidden, {WebworkAiTrailEntryKind.tool});

    await tester.tap(find.byKey(const Key('webwork-ai-trail-copy-all')));
    await tester.pump();
    expect(copied.single, contains('[default] agent via hosted'));
    expect(copied.single, contains('[chat] The answer has **bold** text.'));
    expect(copied.single, isNot(contains('webwork_get_section')));

    final first = c.entries.first;
    await tester.tap(find.byKey(
        Key('webwork-ai-trail-copy-${webworkTrailEntryKey(first)}')));
    await tester.pump();
    expect(copied.last, first.plainText);

    await tester.tap(
        find.byKey(const Key('webwork-ai-trail-tab-close-default')));
    await tester.pump();
    expect(trails.sessions, ['chat']);
    expect(find.byKey(const Key('webwork-ai-trail-tab-default')), findsNothing);
  });

  testWidgets('WONETESTA18-V4: thinking and a long tool result expand and '
      'collapse [1012]', (tester) async {
    final trails = WebworkAiTrails();
    final c = WebworkAiTrailController(trails: trails)..select('default');
    addTearDown(c.dispose);
    trails
      ..record('default', const WebworkAiRunStarted(
          task: WebworkAiTask.agent, transportId: 't'), runId: 'r')
      ..record('default', const WebworkAiThinkingDelta('Line one.\nLine two.'),
          runId: 'r')
      ..record('default', const WebworkAiToolCall(callId: 'x', name: 'big'),
          runId: 'r')
      ..record('default', WebworkAiToolResult(
          callId: 'x', isError: false, text: 'y' * 1500, fullLength: 4000),
          runId: 'r');
    await tester.pumpWidget(_view(c));

    await tester.tap(find.byKey(const Key('webwork-ai-trail-thinking-toggle')));
    await tester.pump();
    expect(find.byKey(const Key('webwork-ai-trail-thinking-text')),
        findsOneWidget);

    SelectableText result() => tester.widget<SelectableText>(
        find.byKey(const Key('webwork-ai-trail-tool-result-x')));
    expect(result().data!.length, webworkTrailResultPreview + 1);
    expect(find.textContaining('The tool answered 4000 characters'),
        findsOneWidget);
    await tester.tap(find.byKey(const Key('webwork-ai-trail-tool-expand-x')));
    await tester.pump();
    expect(result().data!.length, 1500);
    expect(find.text('Collapse'), findsOneWidget);
  });

  testWidgets('WONETESTA18-V5: the view follows new entries, and stops while '
      'the reader has scrolled up [1012]', (tester) async {
    tester.view.physicalSize = const Size(800, 300);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final trails = WebworkAiTrails();
    final c = WebworkAiTrailController(trails: trails)..select('default');
    addTearDown(c.dispose);
    await tester.pumpWidget(_view(c));
    for (var i = 0; i < 6; i++) {
      _run(trails, 'default', 'r$i');
      await tester.pumpAndSettle();
    }
    ScrollPosition position() => tester
        .state<ScrollableState>(find.descendant(
            of: find.byKey(const Key('webwork-ai-trail-list')),
            matching: find.byType(Scrollable)).first)
        .position;
    expect(position().pixels, position().maxScrollExtent);

    position().jumpTo(0);
    await tester.pump();
    _run(trails, 'default', 'more');
    await tester.pumpAndSettle();
    expect(position().pixels, 0);

    position().jumpTo(position().maxScrollExtent);
    await tester.pump();
    _run(trails, 'default', 'again');
    await tester.pumpAndSettle();
    expect(position().pixels, position().maxScrollExtent);
  });

  testWidgets('WONETESTA18-V6: the header says where a session\'s trail is '
      'written, or that it is in memory, and asks before keeping a '
      'memory-only trail on disk [1012]', (tester) async {
    final trails = WebworkAiTrails();
    var kept = false;
    final c = WebworkAiTrailController(trails: trails)
      ..trailFileFor = (session) => switch (session) {
            'default' => const WebworkAiTrailFileStatus(
                path: '/w/live-trail.default.md',
                reason: 'set in settings',
              ),
            _ => WebworkAiTrailFileStatus(
                path: '/w/live-trail.chat.md',
                reason: 'the run drew on an encrypted document.',
                memoryOnly: true,
                keepOnDisk: () async => kept = true,
              ),
          };
    addTearDown(c.dispose);
    _run(trails, 'default', 'a');
    _run(trails, 'chat', 'b');
    await tester.pumpWidget(_view(c));
    expect(find.text('Every session, interleaved by time.'), findsOneWidget);

    c.select('default');
    await tester.pump();
    expect(tester.widget<Text>(find.byKey(const Key('webwork-ai-trail-file')))
        .data,
        'Written to /w/live-trail.default.md (set in settings).');

    c.select('chat');
    await tester.pump();
    await tester.tap(find.byKey(const Key('webwork-ai-trail-keep-on-disk')));
    await tester.pumpAndSettle();
    expect(find.textContaining('/w/live-trail.chat.md'), findsOneWidget);
    await tester.tap(
        find.byKey(const Key('webwork-ai-trail-keep-confirm-ok')));
    await tester.pumpAndSettle();
    expect(kept, isTrue);

    c.trailFileFor = null;
    c.select('default');
    await tester.pump();
    expect(find.byKey(const Key('webwork-ai-trail-memory')), findsOneWidget);
  });

  testWidgets('WONETESTA18-P1: a root without trails has no panel and no chip '
      '[1012]',
      (tester) async {
    await _shell(tester);
    expect(find.byKey(const Key('webwork-ai-trail-chip')), findsNothing);
    expect(find.byKey(const Key('webwork-ai-trail-panel')), findsNothing);
  });

  testWidgets('WONETESTA18-P2: a starting run opens the panel and writes the '
      'state; with auto-open off it stays closed [1012]', (tester) async {
    final trails = WebworkAiTrails();
    final writes = <(bool, double)>[];
    final c = WebworkAiTrailController(trails: trails)
      ..persistPanel = (open, height) async {
        writes.add((open, height));
        return true;
      };
    final state = await _shell(tester, trail: c);
    expect(find.byKey(const Key('webwork-ai-trail-chip')), findsOneWidget);
    expect(find.byKey(const Key('webwork-ai-trail-panel')), findsNothing);

    _run(trails, 'default', 'r', end: false);
    await tester.pump();
    final panel = find.byKey(const Key('webwork-ai-trail-panel'));
    expect(panel, findsOneWidget);
    expect(writes, [(true, WebworkAiTrailController.defaultHeight)]);
    // Below the editing area, the full width of the panes.
    final editor = tester.getRect(find.byType(WebworkEditorPane).first);
    final rect = tester.getRect(panel);
    expect(rect.top, greaterThanOrEqualTo(editor.bottom));
    expect(rect.left, editor.left);
    expect(tester.widget<Text>(
        find.byKey(const Key('webwork-ai-trail-chip-count'))).data, '1');

    await tester.tap(find.byKey(const Key('webwork-ai-trail-close')));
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
    final c = WebworkAiTrailController(trails: WebworkAiTrails())
      ..adopt(open: true, height: 200)
      ..persistPanel = (open, height) async {
        writes.add((open, height));
        return true;
      };
    await _shell(tester, trail: c);
    expect(tester.getSize(find.byKey(const Key('webwork-ai-trail-panel'))).height,
        200);
    await tester.drag(
        find.byKey(const Key('webwork-ai-trail-splitter')), const Offset(0, -80));
    await tester.pump();
    expect(tester.getSize(find.byKey(const Key('webwork-ai-trail-panel'))).height,
        closeTo(280, 0.5));
    expect(writes, hasLength(1));
    expect(writes.single.$2, closeTo(280, 0.5));
  });

  testWidgets('WONETESTA18-P4: the layout reset closes the panel at its '
      'default height; the settings switch writes auto-open [1012]',
      (tester) async {
    final autoOpen = <bool>[];
    final c = WebworkAiTrailController(trails: WebworkAiTrails())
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
    expect(c.height, WebworkAiTrailController.defaultHeight);
  });

  testWidgets('WONETESTA18-P5: on the phone the chip counts running sessions '
      'and opens the trail as a bottom sheet [1012]', (tester) async {
    final trails = WebworkAiTrails();
    final c = WebworkAiTrailController(trails: trails);
    await _shell(tester, trail: c, size: const Size(360, 800));
    _run(trails, 'default', 'a', end: false);
    _run(trails, 'chat', 'b', end: false);
    await tester.pump();
    expect(find.byKey(const Key('webwork-ai-trail-panel')), findsNothing);
    expect(tester.widget<Text>(
        find.byKey(const Key('webwork-ai-trail-chip-count'))).data, '2');

    await tester.tap(find.byKey(const Key('webwork-ai-trail-chip')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('webwork-ai-trail-sheet')), findsOneWidget);
    expect(find.byKey(const Key('webwork-ai-trail-tab-chat')), findsOneWidget);
    await tester.tap(find.byKey(const Key('webwork-ai-trail-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('webwork-ai-trail-sheet')), findsNothing);
  });
}
