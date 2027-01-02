/// wonetesta22 — UI flow tests for the D13 §12.5 AI trail view, two sessions
/// running at once, the D36 §11 quest view and D36 §10 todo transfer, driving
/// the real desktop root and keeping a screenshot of every step.
///
/// The AI is a stand-in that **replays** a run event by event, released by the
/// test, so a step can look at the trail between two events. The replayed run
/// is a real one: `test/fixtures/trail_runs/hosted_agent_run.json` is the
/// recorded hosted Agent SDK run (wonetesta16), translated by the transports'
/// own translator (`tom_core_agentic/tool/write_trail_replay.dart`). The D13 §5
/// summarize run extends it with what a single recording cannot supply on
/// demand — two more tool calls, one of them failing, a result longer than
/// the trail's preview, and an API retry — composed in [_richRun] and named as
/// composed there.
///
/// Three flows:
///
/// 1. **The trail** — a D13 §5 summarize run started from a section's AI menu
///    fills the docked panel event by event; then an agent run on a second
///    document and a second summarize run on the first run at the same time,
///    in two session tabs; closing the summarize dialog cancels its run; the
///    tabs are switched, the bottom panel's AI tab resized by its separator,
///    closed and reopened from the status chip.
/// 2. **The quest view** — opened from the Workspace tree's row menu over a
///    quest folder the app writes its own trail files into, its sub-tabs and
///    sessions switched.
/// 3. **Todo transfer** — a section's todo list and a todo file side by side:
///    a copy by the clipboard into the file, a drag back into the section, a
///    cut of a selection into the file, and the file saved and valid on disk.
///
/// Every step asserts on the widget tree, and on disk where a step writes, so
/// a flow is green or red by itself; the screenshots under
/// `testlog/ui_flows/<flow>/` are for looking at afterwards
/// (`support/ui_flow.dart`).
///
/// Run with `flutter test --tags ui-flow`.
@Tags(['ui-flow'])
@Timeout(Duration(minutes: 20))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agentic/agent_sdk.dart';
import 'package:tom_todo_ui/tom_todo_ui.dart';
import 'package:tom_forge_quest_view/tom_forge_quest_view.dart' show ForgeQuestLogTab;
import 'package:tom_ui_testing/tom_ui_testing.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';
import 'package:yaml/yaml.dart' as yaml;
import 'package:tom_llm/tom_llm.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

import 'support/ui_flow.dart';
import 'package:tom_webwork_export/tom_webwork_export.dart';

// ---------------------------------------------------------------------------
// The replaying transport.
// ---------------------------------------------------------------------------

/// The recorded hosted agent run, as trail events.
List<LlmEvent> _recorded() => [
      for (final map in jsonDecode(File(
        'test/fixtures/trail_runs/hosted_agent_run.json',
      ).readAsStringSync()) as List)
        LlmEvent.fromMap((map as Map).cast<String, Object?>()),
    ];

/// The TOC a composed tool call answers with — longer than the trail's
/// 600-character preview, so its card offers *Expand*.
final String _longToc = [
  for (var i = 1; i <= 40; i++)
    '${'  ' * (i % 3)}$i. Garden notes, part $i — beds, water and compost',
].join('\n');

const String _notFound =
    'E_NOT_FOUND: no section missing-section in this document.';

/// The summarize run: the recording's init, thinking and tool exchange, then
/// a composed stretch — a TOC call with a long result, a call that fails, an
/// API retry, a Markdown answer — and the recording's usage, with an end that
/// counts the three calls.
List<LlmEvent> _richRun() {
  final recorded = _recorded();
  final upToResult =
      recorded.indexWhere((e) => e is LlmToolResult) + 1;
  return [
    ...recorded.take(upToResult),
    // Composed from here.
    const LlmToolCall(callId: 'replay-toc', name: 'webwork_get_toc'),
    LlmToolResult(
      callId: 'replay-toc',
      isError: false,
      text: _longToc,
      fullLength: _longToc.length,
    ),
    const LlmToolCall(
      callId: 'replay-missing',
      name: 'webwork_get_section',
      arguments: {'sectionId': 'missing-section'},
    ),
    const LlmToolResult(
      callId: 'replay-missing',
      isError: true,
      text: _notFound,
      fullLength: _notFound.length,
    ),
    const LlmRetry(
      attempt: 2,
      delay: Duration(seconds: 2),
      cause: 'overloaded_error: the API is overloaded',
    ),
    const LlmTextDelta('The garden notes cover **two** beds:\n\n'),
    const LlmTextDelta(
        '- the south bed, watered at dawn\n- the herbs, every second day'),
    ...recorded.whereType<LlmUsage>(),
    LlmRunCompleted(report: _report, rounds: 4, toolCalls: 3, duration: Duration(milliseconds: 9400)),
  ];
}

/// A short summarize run, for the second, concurrent one.
const List<LlmEvent> _shortRun = [
  LlmThinkingDelta('The kitchen list is short; one paragraph will do.'),
  LlmTextDelta('A short summary.'),
  LlmRunCompleted(report: _report, rounds: 1),
];

/// One completion being replayed: the test releases its events.
class _Replay {
  _Replay(this.request, this.events) {
    _controller = StreamController<AgentSdkCompletionEvent>(
      onCancel: () => cancelled = true,
    );
  }

  final AgentSdkCompletionRequest request;
  final List<LlmEvent> events;
  late final StreamController<AgentSdkCompletionEvent> _controller;
  int _next = 0;

  /// The caller stopped listening — the run was cancelled.
  bool cancelled = false;

  Stream<AgentSdkCompletionEvent> get stream => _controller.stream;

  bool get done => _next >= events.length;

  /// Sends the next [n] events.
  void release([int n = 1]) {
    for (var i = 0; i < n && !done; i++) {
      _controller.add(AgentSdkTrailed(events[_next++]));
    }
    if (done) unawaited(_controller.close());
  }

  /// Sends events up to and including the first one [test] accepts.
  void releaseThrough(bool Function(LlmEvent) test) {
    while (!done) {
      final event = events[_next];
      release();
      if (test(event)) return;
    }
  }

  void releaseAll() => release(events.length);
}

/// A transport whose every completion replays the next queued script.
class _ReplayTransport implements AgentSdkServerTransport {
  final List<List<LlmEvent>> scripts = [];
  final List<_Replay> runs = [];
  bool _connected = false;

  @override
  AgentSdkServerTransport Function()? get sessionCopy => null;

  @override
  String get id => 'replay';

  @override
  // Tools, so the agent run is offered from the AI menu (wonetestb22).
  LlmCapabilities get capabilities => const LlmCapabilities(
        canComplete: true,
        canEmbed: false,
        canUseTools: true,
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
  Stream<AgentSdkCompletionEvent> complete(AgentSdkCompletionRequest r) {
    final replay = _Replay(
      r,
      scripts.isEmpty
          ? const [LlmTextDelta('An answer.')]
          : scripts.removeAt(0),
    );
    runs.add(replay);
    return replay.stream;
  }

  @override
  Future<void> close() async => _connected = false;
}

// ---------------------------------------------------------------------------
// Shared steps.
// ---------------------------------------------------------------------------

/// A new document named [name] with one section of [type] under its root.
Future<(String, String)> _document(
  WidgetTester tester,
  WebworkAppState app,
  UiFlow flow,
  String name, {
  required String rootId,
  required String title,
  required String headline,
  WebworkBodyKind type = WebworkBodyKind.richtext,
}) async {
  final locator = '${flow.docs.path}/$name.webwork';
  final document = app.lifecycle.newDocument(
    title: title,
    rootId: rootId,
    categories: const [],
  );
  final open =
      await flow.real(tester, () => app.lifecycle.create(locator, document));
  app.workspace.openDocument(open);
  await settle(tester);
  final id = await newSection(tester, app, locator,
      parentId: document.rootId, type: type, headline: headline);
  return (locator, id);
}

/// Opens [sectionId]'s AI menu and starts [item] (`webwork-ai-summarize`, …).
Future<void> _aiMenu(WidgetTester tester, String item) async {
  await tapOn(tester, find.byKey(const Key('webwork-action-ai')));
  await tapOn(tester, find.byKey(Key(item)));
}

/// The trail list's scrollable.
final Finder _trailScroll = find
    .descendant(
      of: find.byKey(const Key('tom-ai-trail-list')),
      matching: find.byType(Scrollable),
    )
    .first;

String _toolStatus(WidgetTester tester, String callId) => tester
    .widget<Text>(find.descendant(
            of: find.byKey(Key('tom-ai-trail-tool-status-$callId')),
            matching: find.byType(Text),
          ))
    .data!;

List<String> _summaries(WidgetTester tester) => [
      for (final t in tester.widgetList<Text>(
          find.descendant(
            of: find.byKey(const Key('tom-ai-trail-summary')),
            matching: find.byType(Text),
          )))
        t.data!,
    ];

/// The clipboard, as the platform channel sees it.
String? _clipboard;

void _mockClipboard(WidgetTester tester) {
  _clipboard = null;
  WebworkTodoClipboard.instance.reset();
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      switch (call.method) {
        case 'Clipboard.setData':
          _clipboard = (call.arguments as Map)['text'] as String?;
          return null;
        case 'Clipboard.getData':
          return _clipboard == null ? null : {'text': _clipboard};
      }
      return null;
    },
  );
  addTearDown(() => tester.binding.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, null));
}

/// Gives real time to the file system and the browser's walk, a frame each.
Future<void> _realTime(WidgetTester tester, [int rounds = 20]) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 30));
  }
  await settle(tester);
}

/// Writes [files] under `<flow data>/notes` and returns that root.
Directory _writeTree(UiFlow flow, Map<String, String> files) {
  final root = Directory('${flow.data.path}/notes');
  for (final e in files.entries) {
    File('${root.path}/${e.key}')
      ..createSync(recursive: true)
      ..writeAsStringSync(e.value);
  }
  return root;
}

WebworkLocalWorkspaceHost _host(WebworkAppState app) =>
    app.workspaceHost! as WebworkLocalWorkspaceHost;

/// Registers [root] in the Workspace area and expands [folders].
Future<void> _addRoot(
  WidgetTester tester,
  WebworkAppState app,
  UiFlow flow,
  Directory root,
  List<String> folders,
) async {
  await tapOn(tester, find.byKey(TomAreaLayout.leftTabKey(WebworkAreaIds.workspaceTab)));
  final browser = _host(app).browser;
  await flow.real(tester, () => browser.addRoot(root.path, name: 'Notes'));
  await _realTime(tester);
  for (final folder in folders) {
    browser.toggle(folder);
  }
  await _realTime(tester);
}

const String _schema = '''{
  "\$schema": "http://json-schema.org/draft-07/schema#",
  "type": "object",
  "required": ["todos"],
  "properties": {
    "quest": {"type": ["string", "null"]},
    "updated": {"type": ["string", "null"]},
    "todos": {"type": "array", "items": {
      "type": "object",
      "required": ["id", "description", "status"]
    }}
  }
}''';

const String _questTodos = '''# Garden Quest - Todo List
# yaml-language-server: \$schema=../../schemas/todo.schema.json

quest: garden
updated: "2026-10-01"

todos:
  - id: gx1_ajka-plant
    title: Plant the spring beds
    description: Beans, peas and lettuce in the south bed.
    status: in-progress
    priority: high
  - id: gx2_ajka-water
    title: Water twice a week
    description: Mornings, before nine.
    status: not-started
''';

void main() {
  setUpAll(loadTomGoldenFonts);

  testWidgets('WONETESTA22-F1: a summarize run fills the trail event by event; '
      'two sessions started from the UI run at once in two tabs; cancelling '
      'one in its tab leaves the other running; the panel is resized, closed '
      'and reopened [1019]', (tester) async {
    final flow = UiFlow('wonetesta22_trail');
    final ai = _ReplayTransport()..scripts.add(_richRun());
    final app = await flow.boot(tester, transport: ai);
    await waitFor(tester, () => app.ai.isAvailable && app.aiTrail.isAvailable,
        what: 'AI to be available');

    final (garden, notes) = await _document(tester, app, flow, 'garden',
        rootId: '00000000-0000-4000-8000-000000a22001', title: 'Garden', headline: 'Garden notes');
    final (kitchen, kitchenSection) = await _document(
        tester, app, flow, 'kitchen',
        rootId: '00000000-0000-4000-8000-000000a22002', title: 'Kitchen', headline: 'Kitchen list');
    app.tabs.openSection(locator: garden, sectionId: notes);
    await settle(tester);
    expect(find.byKey(webworkAiTabBodyKey), findsNothing);
    await flow.shot(tester, 'two_documents');

    // --- One run, watched as it fills. -----------------------------------
    await _aiMenu(tester, 'webwork-ai-summarize');
    await waitFor(tester, () => ai.runs.length == 1,
        what: 'the summarize run to reach the transport');
    final rich = ai.runs.single;
    expect(find.byKey(webworkAiTabBodyKey), findsOneWidget,
        reason: 'a starting run opens the panel');
    expect(find.byKey(const Key('tom-ai-trail-running-default')),
        findsOneWidget);
    // The AI tab shares the bottom panel with its tab strip and the docked
    // run: taller, so the trail's newest entries show beside the run.
    app.areaLayout.bottomHeight = 380;
    await settle(tester);
    await flow.shot(tester, 'run_started');

    rich.releaseThrough((e) => e is LlmSystemInit);
    rich.release(5);
    await settle(tester);
    expect(find.text('Thinking'), findsOneWidget);
    await flow.shot(tester, 'thinking');

    rich.releaseThrough((e) => e is LlmToolCall);
    await settle(tester);
    final recordedCall = rich.events.whereType<LlmToolCall>().first;
    expect(find.text('webwork_update_section'), findsOneWidget);
    expect(_toolStatus(tester, recordedCall.callId), 'running');
    await flow.shot(tester, 'tool_running');

    rich.releaseThrough((e) => e is LlmToolResult);
    await settle(tester);
    expect(_toolStatus(tester, recordedCall.callId), 'done');
    await flow.shot(tester, 'tool_done');

    rich.releaseThrough(
        (e) => e is LlmToolResult && e.callId == 'replay-toc');
    await settle(tester);
    expect(find.byKey(const Key('tom-ai-trail-tool-expand-replay-toc')),
        findsOneWidget,
        reason: 'a result longer than the preview is cut with Expand');
    await flow.shot(tester, 'long_result');

    rich.releaseThrough((e) => e is LlmRetry);
    await settle(tester);
    expect(find.textContaining('E_NOT_FOUND'), findsOneWidget);
    expect(find.textContaining('the API is overloaded'), findsOneWidget);
    await flow.shot(tester, 'tool_error_and_retry');

    rich.releaseAll();
    await waitFor(
      tester,
      () => find.byKey(const Key('webwork-ai-result')).evaluate().isNotEmpty,
      what: 'the summary to be shown',
    );
    expect(find.byKey(const Key('tom-ai-trail-running-default')),
        findsNothing);
    expect(_summaries(tester).single, startsWith('completed'));
    expect(_summaries(tester).single, contains('3 tool calls'));
    await flow.shot(tester, 'run_completed');

    await tapOn(tester, find.byKey(const Key('webwork-ai-cancel')));
    expect(find.byKey(const Key('webwork-ai-result')), findsNothing);
    final expand =
        find.byKey(const Key('tom-ai-trail-tool-expand-replay-toc'));
    await tester.scrollUntilVisible(expand, -200, scrollable: _trailScroll);
    await tapOn(tester, expand);
    expect(find.textContaining('part 40'), findsOneWidget);
    await flow.shot(tester, 'long_result_expanded');
    // Back to the bottom, where the view follows new entries again.
    await tester.drag(_trailScroll, const Offset(0, -20000));
    await settle(tester);

    // --- Two sessions at once, on two documents, both from the UI. -------
    // wonetestb22: a run is docked in its session's tab, so the shell stays
    // usable while it works and the second run is started beside it.
    ai.scripts
      ..add(_recorded())
      ..add(_shortRun);
    app.tabs.openSection(locator: kitchen, sectionId: kitchenSection);
    await settle(tester);
    await _aiMenu(tester, 'webwork-ai-agent');
    expect(app.aiTrail.selected, 'chat',
        reason: 'the agent run is docked in its session\'s tab');
    await tester.enterText(
      find.byKey(const Key('webwork-agent-run-instruction')),
      'Find the prime and write it as the headline.',
    );
    await flow.shot(tester, 'agent_asking');
    await tapOn(tester, find.byKey(const Key('webwork-agent-run-start')));
    await waitFor(tester, () => ai.runs.length == 2,
        what: 'the agent run to reach the transport');
    final agentRun = ai.runs[1];
    agentRun.release(4);

    // While the agent works, a second summarize on the other document.
    app.tabs.openSection(locator: garden, sectionId: notes);
    await settle(tester);
    await _aiMenu(tester, 'webwork-ai-summarize');
    await waitFor(tester, () => ai.runs.length == 3,
        what: 'the second summarize run to reach the transport');
    final second = ai.runs[2];
    second.release();
    await settle(tester);
    expect(app.aiTrail.runningCount, 2);
    expect(find.byKey(const Key('tom-ai-trail-running-default')),
        findsOneWidget);
    expect(find.byKey(const Key('tom-ai-trail-running-chat')),
        findsOneWidget);
    await flow.shot(tester, 'two_sessions_running');

    // The All tab says where each run is, and opens its tab.
    await tapOn(tester, find.byKey(const Key('tom-ai-trail-tab-all')));
    expect(find.byKey(const Key('tom-ai-trail-run-default')),
        findsOneWidget);
    expect(find.byKey(const Key('tom-ai-trail-run-chat')), findsOneWidget);
    await flow.shot(tester, 'all_runs_overview');
    await tapOn(tester, find.byKey(const Key('tom-ai-trail-run-default')));
    expect(app.aiTrail.selected, 'default');

    // Cancelling the summarize in its tab stops that run only.
    await tapOn(tester, find.byKey(const Key('webwork-ai-cancel')));
    await waitFor(tester, () => second.cancelled,
        what: 'the summarize run to be cancelled');
    await settle(tester);
    expect(find.byKey(const Key('tom-ai-trail-running-default')),
        findsNothing);
    expect(find.byKey(const Key('tom-ai-trail-running-chat')),
        findsOneWidget);
    expect(agentRun.cancelled, isFalse);
    expect(app.aiTrail.selected, 'default');
    expect(_summaries(tester).last, startsWith('cancelled'));
    await flow.shot(tester, 'summarize_cancelled');

    await tapOn(tester, find.byKey(const Key('tom-ai-trail-tab-chat')));
    expect(app.aiTrail.selected, 'chat');
    agentRun.releaseAll();
    await waitFor(
      tester,
      () => find
          .byKey(const Key('webwork-agent-run-accept'))
          .evaluate()
          .isNotEmpty,
      what: 'the agent run to be previewed',
    );
    expect(find.byKey(const Key('tom-ai-trail-running-chat')),
        findsNothing);
    expect(find.byKey(const Key('tom-ai-trail-deciding-chat')),
        findsOneWidget);
    expect(_summaries(tester).single, startsWith('completed'));
    await flow.shot(tester, 'tab_chat_completed');
    await tapOn(tester, find.byKey(const Key('webwork-agent-run-accept')));
    await tapOn(tester, find.byKey(const Key('webwork-agent-run-close')));
    expect(find.byKey(const Key('webwork-agent-run')), findsNothing);

    await tapOn(tester, find.byKey(const Key('tom-ai-trail-tab-all')));
    expect(app.aiTrail.selected, isNull);
    // Three runs, each closed by its summary (the list builds only what is
    // on screen, so they are counted in what it shows).
    expect(app.aiTrail.entries.whereType<LlmTrailSummaryEntry>(),
        hasLength(3));
    await flow.shot(tester, 'tab_all');

    // --- The panel: resized, closed, reopened. It is the bottom panel's
    // AI tab (D4 §2.11), resized by the bottom panel's separator. --------
    final before = app.areaLayout.bottomHeight;
    await tester.drag(find.byKey(TomAreaLayout.bottomSeparatorKey),
        const Offset(0, -160));
    await settle(tester);
    expect(app.areaLayout.bottomHeight, greaterThan(before + 100));
    final resized = app.areaLayout.bottomHeight;
    await flow.shot(tester, 'panel_resized');

    await tapOn(tester, find.byKey(const Key('tom-ai-trail-close')));
    expect(find.byKey(webworkAiTabBodyKey), findsNothing);
    expect(app.aiTrail.isOpen, isFalse);
    await flow.shot(tester, 'panel_closed');

    await tapOn(tester, find.byKey(const Key('tom-ai-trail-chip')));
    expect(find.byKey(webworkAiTabBodyKey), findsOneWidget);
    expect(app.areaLayout.bottomHeight, resized);
    await flow.shot(tester, 'panel_reopened');

    // The open state reached the device file (the height is the layout's).
    await waitFor(
      tester,
      () {
        final file =
            File('${flow.data.path}/${WebworkDeviceKeys.fileName}');
        if (!file.existsSync()) return false;
        final panel = (yaml.loadYaml(file.readAsStringSync()) as Map?)?[
            WebworkDeviceKeys.aiTrailPanelKey] as Map?;
        return panel?['open'] == true;
      },
      what: 'the panel state to be written',
    );
  });

  testWidgets('WONETESTA22-F2: the quest view, opened from the Workspace '
      'tree over a quest folder the app writes its trail into; sub-tabs and '
      'sessions switched [1012]', (tester) async {
    final flow = UiFlow('wonetesta22_quest_view');
    final root = _writeTree(flow, {
      'quests/garden/overview.garden.md':
          '# Garden quest\n\nPlan the beds, water them.\n',
      'quests/garden/progress.garden.md':
          '## 2026-10-12\n\n- Watered the south bed.\n',
      'quests/garden/history/garden.chat.prompts.md':
          '## 20261012_143000\n\nFind the prime.\n',
      'quests/garden/history/garden.default.prompts.md':
          '## 20261012_142000\n\nSummarize the garden notes.\n',
      'quests/garden/todos.garden.todo.yaml': _questTodos,
      'schemas/todo.schema.json': _schema,
      'trail/anthropic/garden/current_prompt.chat.literal.md':
          'Find the prime and write it as the headline.\n',
    });
    final quest = '${root.path}/quests/garden';
    final ai = _ReplayTransport()
      ..scripts.add(_richRun())
      ..scripts.add(_recorded());
    final app = await flow.boot(tester, transport: ai, trailDirectory: quest);
    await waitFor(tester, () => app.ai.isAvailable, what: 'AI');

    // One run in each session, so the folder holds the app's own trails.
    final summary = app.ai.start(webworkAiRequest(task: WebworkAiTask.summarize, instruction: 'Summarize the garden notes.'));
    var summaryEnded = false;
    unawaited(summary.done.then((_) => summaryEnded = true));
    // One after the other, so each takes its own script.
    await waitFor(tester, () => ai.runs.length == 1, what: 'the summary run');
    final agent = app.ai.provider.run(webworkAiRequest(task: WebworkAiTask.agent, instruction: 'Find the prime and write it as the headline.'));
    var agentEnded = false;
    unawaited(agent.toList().then((_) => agentEnded = true));
    await waitFor(tester, () => ai.runs.length == 2, what: 'the agent run');
    for (final run in ai.runs) {
      run.releaseAll();
    }
    await waitFor(tester, () => summaryEnded && agentEnded,
        what: 'both runs to end');
    await waitFor(
      tester,
      () =>
          File('$quest/live-trail.default.md').existsSync() &&
          File('$quest/live-trail.chat.md').existsSync(),
      what: 'the app to write both trail files',
    );
    await tapOn(tester, find.byKey(const Key('tom-ai-trail-close')));

    await _addRoot(tester, app, flow, root, ['quests', 'quests/garden']);
    await flow.shot(tester, 'tree');

    await tester.longPress(
        find.byKey(const Key('webwork-workspace-row-quests/garden')));
    await settle(tester);
    expect(find.text('Open quest view'), findsOneWidget);
    await flow.shot(tester, 'row_menu');
    await tapOn(tester, find.text('Open quest view'));
    await _realTime(tester);
    expect(find.byKey(const Key('forge-quest-tab-mdTrail')), findsOneWidget);
    await flow.shot(tester, 'md_trail_default');
    // MD Trail shows the default session's file, which this run wrote.
    expect(find.textContaining('The garden notes cover', findRichText: true),
        findsWidgets);

    Future<void> subTab(ForgeQuestLogTab tab) async {
      await tapOn(tester, find.byKey(Key('forge-quest-tab-${tab.name}')));
      await _realTime(tester);
    }

    String shown() {
      final source = find.byKey(const Key('forge-quest-source'));
      return source.evaluate().isEmpty
          ? ''
          : tester.widget<SelectableText>(source).textSpan!.toPlainText();
    }

    Future<void> session(String id) async {
      await tapOn(tester, find.byKey(const Key('forge-quest-session')));
      await tapOn(tester, find.text(id).last);
      await _realTime(tester);
    }

    await subTab(ForgeQuestLogTab.trail);
    expect(shown(), contains('Summarize the garden notes.'));
    await flow.shot(tester, 'trail_default');

    await session('chat');
    expect(shown(), contains('webwork_update_section'));
    expect(shown(), isNot(contains('Summarize the garden notes.')));
    await flow.shot(tester, 'trail_chat');

    await subTab(ForgeQuestLogTab.prompts);
    expect(shown(), contains('Find the prime.'));
    await flow.shot(tester, 'prompts_chat');

    await session('default');
    expect(shown(), contains('Summarize the garden notes.'));
    await flow.shot(tester, 'prompts_default');

    await subTab(ForgeQuestLogTab.progress);
    expect(shown(), contains('Watered the south bed.'));
    await flow.shot(tester, 'progress');

    // Current Prompt picks a variant, not a session; the first is the chat
    // session's literal prompt.
    await subTab(ForgeQuestLogTab.currentPrompt);
    expect(find.byKey(const Key('forge-quest-session')), findsNothing);
    expect(find.byKey(const Key('forge-quest-variant')), findsOneWidget);
    expect(shown(), contains('write it as the headline'));
    await flow.shot(tester, 'current_prompt');

    await subTab(ForgeQuestLogTab.todos);
    expect(find.text('Plant the spring beds'), findsWidgets);
    await flow.shot(tester, 'todos');
  });

  testWidgets('WONETESTA22-F3: todos copied, dragged and cut between a '
      'section and a todo file side by side; the file saved valid [1012]',
      (tester) async {
    final flow = UiFlow('wonetesta22_todo_transfer');
    final root = _writeTree(flow, {
      'quests/garden/todos.garden.todo.yaml': _questTodos,
      'schemas/todo.schema.json': _schema,
    });
    const filePath = 'quests/garden/todos.garden.todo.yaml';
    final app = await flow.boot(tester, size: const Size(1800, 1000));
    _mockClipboard(tester);
    final (locator, list) = await _document(tester, app, flow, 'handbook',
        rootId: '00000000-0000-4000-8000-000000a22003',
        title: 'Handbook',
        headline: 'Tasks',
        type: WebworkBodyKind.list);
    final section = app.workspace.documents[locator]!.sections[list]!;
    const codec = WebworkTodoCodec();
    const hoe = '0a000000-0000-4000-8000-000000a22011';
    const seeds = '0b000000-0000-4000-8000-000000a22012';
    codec.storeListInSection(
      section,
      WebworkTodoList(items: [
        TomItem(id: hoe, headline: 'Sharpen the hoe'),
        TomItem(id: seeds, headline: 'Buy seeds', tags: ['shop']),
      ]),
      label: const ForgeText.literal('Seed the list'),
    );
    await _addRoot(tester, app, flow, root, ['quests', 'quests/garden']);
    app.tabs
      ..openFile(root: root.path, path: filePath)
      ..openSection(locator: locator, sectionId: list, split: true);
    await _realTime(tester);
    final tab = WebworkFileTab(root: root.path, path: filePath);
    TomTodoFile file() =>
        TomTodoFile.parse(_host(app).openSessionFor(tab)!.text);
    List<TomItem> items() => codec.listFromSection(section).items;
    Finder sectionRow(String id) => find.byWidgetPredicate(
        (w) => w is TomTodoRow && w.item.id == id);
    await flow.shot(tester, 'side_by_side');

    // Copy a section todo, paste it into the file.
    await tapOn(
        tester,
        find.descendant(
            of: sectionRow(seeds), matching: find.byTooltip('Todo options')));
    await tapOn(tester, find.byKey(const Key('tom-todo-row-copy')));
    await _realTime(tester);
    expect(webworkParseTodoTransferText(_clipboard!)!.single.id, seeds);
    await tapOn(tester, find.byKey(const Key('tom-todo-paste')).first);
    await _realTime(tester);
    expect(find.byKey(const Key('webwork-todo-transfer-dialog')),
        findsOneWidget);
    await flow.shot(tester, 'paste_into_file_confirm');
    await tapOn(tester, find.byKey(const Key('webwork-todo-transfer-ok')));
    await _realTime(tester);
    final pasted =
        file().items.firstWhere((t) => t.headline == 'Buy seeds');
    expect(pasted.id, startsWith('gx3_'));
    expect(pasted.links.external.single.description,
        'copied from Handbook § Tasks, item $seeds');
    expect(items().map((t) => t.id), contains(seeds));
    await flow.shot(tester, 'pasted_into_file');

    // Drag a file todo into the section: a move.
    final gesture = await tester.startGesture(tester.getCenter(
        find.byKey(const Key('webwork-todo-file-drag-gx2_ajka-water'))));
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.moveTo(
        tester.getCenter(find.byKey(Key('webwork-todo-drop-$list'))));
    await tester.pump(const Duration(milliseconds: 50));
    await flow.shot(tester, 'dragging_into_section');
    await gesture.up();
    await settle(tester);
    expect(find.byKey(const Key('webwork-todo-transfer-dialog')),
        findsOneWidget);
    await flow.shot(tester, 'drop_confirm');
    await tapOn(tester, find.byKey(const Key('webwork-todo-transfer-ok')));
    await _realTime(tester);
    expect(file().items.map((t) => t.id), isNot(contains('gx2_ajka-water')));
    expect(items().map((t) => t.id), contains('gx2_ajka-water'));
    await flow.shot(tester, 'moved_into_section');

    // Cut a selection of two section todos into the file.
    await tapOn(
        tester, find.byKey(const Key('tom-todo-select-mode')).last);
    await tapOn(tester, find.byKey(Key('todo-select-$hoe')));
    await tapOn(tester, find.byKey(const Key('todo-select-gx2_ajka-water')));
    await flow.shot(tester, 'selection');
    await tapOn(tester, find.byKey(const Key('tom-todo-cut')).last);
    await _realTime(tester);
    expect(items().map((t) => t.id), [seeds]);
    await tapOn(tester, find.byKey(const Key('tom-todo-paste')).first);
    await _realTime(tester);
    await tapOn(tester, find.byKey(const Key('webwork-todo-transfer-ok')));
    await _realTime(tester);
    final titles = [for (final t in file().items) t.headline];
    expect(titles, containsAll(['Sharpen the hoe', 'Water twice a week']));
    await flow.shot(tester, 'cut_into_file');

    // Saved, and valid on disk.
    final saved = await flow.real(tester, () async {
      final context = tester.element(find.byType(WebworkShell));
      return _host(app).save(context, tab);
    });
    expect(saved, isTrue);
    await _realTime(tester);
    final onDisk = TomTodoFile.parse(
        File('${root.path}/$filePath').readAsStringSync());
    expect([for (final t in onDisk.items) t.headline],
        containsAll(['Buy seeds', 'Sharpen the hoe', 'Water twice a week']));
    expect(find.text('Valid'), findsOneWidget);
    await flow.shot(tester, 'file_saved');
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
