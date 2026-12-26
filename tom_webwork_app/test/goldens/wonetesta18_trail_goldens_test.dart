/// wonetesta18 — golden shots of the D13 §12.5 trail view in the real desktop
/// root, light and dark: the bottom panel's AI tab with two
/// sessions under All, one session's tab with its thinking open and a failed
/// tool call, and the phone's bottom sheet.
///
/// The trail is recorded straight into the session manager's trails on a
/// fixed clock, so every entry kind is on screen and the times do not move.
/// Every case asserts what it shows before it compares pixels. Run with the
/// other goldens: `flutter test --tags golden test/goldens`.
@Tags(['golden'])
@Timeout(Duration(minutes: 10))
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_agentic/agent_sdk.dart';
import 'package:tom_ui_testing/tom_ui_testing.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_llm/tom_llm.dart';

import '../ui_flows/support/ui_flow.dart' show FakeAiTransport, settle, waitFor;
import 'support/golden_harness.dart';
import 'package:tom_webwork_export/tom_webwork_export.dart';

/// The real root's data directory, relative to the package so no shot
/// names this machine (wonetestb20).
final Directory _data = Directory('testlog/trail_goldens_data');

/// The trail files' directory, relative to the package and gitignored.
const String _trails = 'testlog/trail_goldens_trails';

final GlobalKey _boundary = GlobalKey();

/// Records one finished run of every entry kind in [session].
void _record(
  LlmTrails trails,
  String session,
  String run, {
  required WebworkAiTask task,
  required String instruction,
  required String answer,
  bool failingTool = false,
  bool ended = true,
}) {
  trails
    ..record(
      session,
      LlmRunStarted(purpose: (task).name, providerId: 'hosted-cli'),
      runId: run,
    )
    ..record(
      session,
      LlmUserPrompt(
        instruction: instruction,
        contextSectionIds: const ['a', 'b'],
        contextLength: 1840,
        excludedCount: 1,
      ),
      runId: run,
    )
    ..record(
      session,
      const LlmSystemInit(model: 'claude-sonnet-4-5'),
      runId: run,
    )
    ..record(
      session,
      const LlmThinkingDelta(
        'The notes have three headings. I should read the second section '
        'before I answer.\nThen summarize in three bullets.',
      ),
      runId: run,
    )
    ..record(
      session,
      LlmToolCall(
        callId: '$run-1',
        name: 'webwork_get_section',
        arguments: const {'sectionId': '7f3c9e21', 'depth': 1},
      ),
      runId: run,
    )
    ..record(
      session,
      LlmToolResult(
        callId: '$run-1',
        isError: false,
        text:
            '# Garden\nWater the south bed at dawn; the herbs every '
            'second day.',
        fullLength: 64,
      ),
      runId: run,
    );
  if (failingTool) {
    trails
      ..record(
        session,
        LlmToolCall(
          callId: '$run-2',
          name: 'webwork_update_section',
          arguments: const {'sectionId': '0000', 'headline': 'Garden plan'},
        ),
        runId: run,
      )
      ..record(
        session,
        LlmToolResult(
          callId: '$run-2',
          isError: true,
          text: 'E_NOT_FOUND: no section 0000 in this document.',
          fullLength: 46,
        ),
        runId: run,
      )
      ..record(
        session,
        const LlmRetry(attempt: 2, cause: 'the API is overloaded'),
        runId: run,
      );
  }
  trails.record(session, LlmTextDelta(answer), runId: run);
  if (!ended) return;
  trails
    ..record(
      session,
      const LlmUsage(inputTokens: 2412, outputTokens: 318, costUsd: 0.0119),
      runId: run,
    )
    ..record(
      session,
      LlmRunCompleted(
        report: _report,
        rounds: 3,
        toolCalls: failingTool ? 2 : 1,
        duration: const Duration(milliseconds: 6400),
      ),
      runId: run,
    );
}

Future<WebworkAppState> _boot(
  WidgetTester tester, {
  Size size = goldenDesktopSize,
  Brightness brightness = Brightness.light,
}) async {
  if (_data.existsSync()) _data.deleteSync(recursive: true);
  _data.createSync(recursive: true);
  addTearDown(() {
    if (_data.existsSync()) _data.deleteSync(recursive: true);
    final trails = Directory(_trails);
    if (trails.existsSync()) trails.deleteSync(recursive: true);
  });
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  // Local times, so the header reads the same on any machine.
  var minute = 0;
  final trails = LlmTrails(
    clock: () => DateTime(2026, 10, 12, 14, 30, minute++ ~/ 4),
  );
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: WebworkApp(
        dataDirectory: _data.path,
        auditLog: AgentMemoryAuditLog(),
        secrets: TomInMemorySecretStore(),
        aiSessions: AgentSdkSessionManager(
          hosting: AgentSdkSessionHosting.inProcess,
          trails: trails,
        ),
        aiTransports: (_) => [FakeAiTransport()],
        // Relative, so the header's file name reads the same on any machine.
        trailDirectory: _trails,
      ),
    ),
  );
  final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
  await waitFor(tester, () => app.aiTrail.isAvailable, what: 'the trail');
  return app;
}

void _twoSessions(WebworkAppState app) {
  final trails = app.aiTrail.trails!;
  _record(
    trails,
    'default',
    'r1',
    task: WebworkAiTask.summarize,
    instruction: 'Summarize the garden notes.',
    answer:
        'The notes cover **three** beds:\n\n'
        '- the south bed, watered at dawn\n'
        '- the north bed\n'
        '- the herbs, every second day',
  );
  _record(
    trails,
    'chat',
    'r2',
    task: WebworkAiTask.agent,
    instruction: 'Rename the plan section.',
    answer: 'I could not find section `0000`; nothing was renamed.',
    failingTool: true,
    ended: false,
  );
}

Future<void> _shot(WidgetTester tester, String name) async {
  await settle(tester);
  expect(tester.takeException(), isNull);
  await expectTomGolden(tester, find.byKey(_boundary), 'macos/trail_$name.png');
}

void _case(
  String id,
  String description,
  Future<void> Function(WidgetTester) body,
) => testWidgets(
  '$id: $description [1012]',
  (tester) async {
    if (tomGoldenSkipReason case final reason?) {
      markTestSkipped(reason);
      return;
    }
    await body(tester);
  },
  variant: TargetPlatformVariant.only(TargetPlatform.macOS),
);

void main() {
  setUpAll(() async {
    await loadTomGoldenFonts();
    useTomTestlogComparator('test/goldens/wonetesta18_trail_goldens_test.dart');
  });

  for (final brightness in Brightness.values) {
    final dark = brightness == Brightness.dark;
    _case(
      'WONETESTA18-G${dark ? 2 : 1}',
      'the bottom panel\'s AI tab, two sessions under All '
          '(${brightness.name})',
      (tester) async {
        final app = await _boot(tester, brightness: brightness);
        _twoSessions(app);
        await settle(tester);
        expect(find.byKey(webworkAiTabBodyKey), findsOneWidget);
        expect(
          find.byKey(const Key('tom-ai-trail-tab-chat')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('tom-ai-trail-running-chat')),
          findsOneWidget,
        );
        // Scrolled to the newest entries: the chat run's failed call.
        expect(find.text('webwork_update_section'), findsOneWidget);
        await _shot(tester, dark ? 'all_dark' : 'all');
      },
    );

    _case(
      'WONETESTA18-G${dark ? 4 : 3}',
      'one session: its header, thinking open, the Markdown answer and the '
          'run summary (${brightness.name})',
      (tester) async {
        final app = await _boot(tester, brightness: brightness);
        _twoSessions(app);
        // The AI tab is as tall as the bottom panel (D4 §2.11), at most half
        // the window: maximized over the middle section, the whole run shows.
        app.areaLayout.maximize(
          TomAreaMaximizable.bottomPanel,
          TomAreaMaximizeMode.coverMiddle,
        );
        app.aiTrail.select('default');
        await settle(tester);
        await tester.tap(
          find.byKey(const Key('tom-ai-trail-thinking-toggle')),
        );
        await settle(tester);
        expect(
          find.byKey(const Key('tom-ai-trail-thinking-text')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('tom-ai-trail-summary')),
          findsOneWidget,
        );
        expect(find.text('Summarize the garden notes.'), findsOneWidget);
        await _shot(tester, dark ? 'session_dark' : 'session');
      },
    );

    _case(
      'WONETESTA18-G${dark ? 6 : 5}',
      'the phone: the bottom sheet from the status chip '
          '(${brightness.name})',
      (tester) async {
        final app = await _boot(
          tester,
          size: goldenPhoneSize,
          brightness: brightness,
        );
        _twoSessions(app);
        await settle(tester);
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('tom-ai-trail-chip-count')),
              )
              .data,
          '1',
        );
        await tester.tap(find.byKey(const Key('tom-ai-trail-chip')));
        await settle(tester);
        expect(find.byKey(const Key('tom-ai-trail-sheet')), findsOneWidget);
        await _shot(tester, dark ? 'phone_dark' : 'phone');
      },
    );
  }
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
