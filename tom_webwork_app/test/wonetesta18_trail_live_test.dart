/// wonetesta18 — D13 §12.5 in the real desktop root: an AI action's thinking,
/// tool calls and results appear in the trail panel **while the run is going**,
/// two concurrent sessions show in two tabs, and the panel's state lands in
/// the device file.
///
/// The transport is a stand-in that releases one event at a time, so the
/// test can look at the panel between two of them — which is what "live"
/// means. Its sessions run in-process, its state being the test's.
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_agentic/agent_sdk.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_llm/tom_llm.dart';

import 'ui_flows/support/ui_flow.dart' show settle, waitFor;
import 'package:tom_webwork_export/tom_webwork_export.dart';

/// A transport whose every completion is a stream the test feeds.
class _SteppedTransport implements AgentSdkServerTransport {
  final List<StreamController<AgentSdkCompletionEvent>> runs = [];
  bool _connected = false;

  @override
  AgentSdkServerTransport Function()? get sessionCopy => null;

  @override
  String get id => 'stepped';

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
  Stream<AgentSdkCompletionEvent> complete(AgentSdkCompletionRequest r) {
    final run = StreamController<AgentSdkCompletionEvent>();
    runs.add(run);
    return run.stream;
  }

  @override
  Future<void> close() async => _connected = false;
}

void main() {
  testWidgets('WONETESTA18-L1: a run streams into the panel event by event; a '
      'second session shows in a second tab; the panel state is written to '
      'the device file [1012]', (tester) async {
    final data = Directory(
      '${Directory.current.path}/testlog/wonetesta18_trail_live_data',
    );
    if (data.existsSync()) data.deleteSync(recursive: true);
    data.createSync(recursive: true);
    addTearDown(() {
      if (data.existsSync()) data.deleteSync(recursive: true);
    });
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final transport = _SteppedTransport();
    await tester.pumpWidget(
      WebworkApp(
        dataDirectory: data.path,
        auditLog: AgentMemoryAuditLog(),
        secrets: TomInMemorySecretStore(),
        aiSessions: AgentSdkSessionManager(
          hosting: AgentSdkSessionHosting.inProcess,
        ),
        aiTransports: (_) => [transport],
      ),
    );
    final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
    await waitFor(
      tester,
      () => app.ai.isAvailable && app.aiTrail.isAvailable,
      what: 'AI to be available',
    );
    expect(find.byKey(const Key('tom-ai-trail-panel')), findsNothing);

    // A §5 action, through the shell's own controller.
    final summary = app.ai.start(
      webworkAiRequest(
        task: WebworkAiTask.summarize,
        instruction: 'Summarize the notes.',
      ),
    );
    await waitFor(
      tester,
      () => transport.runs.length == 1,
      what: 'the run to reach the transport',
    );
    final run = transport.runs.first;

    // Opened by the run starting (auto-open is on by default).
    expect(find.byKey(const Key('tom-ai-trail-panel')), findsOneWidget);
    expect(find.text('Summarize the notes.'), findsOneWidget);

    run.add(
      const AgentSdkTrailed(LlmThinkingDelta('Looking at the notes first.')),
    );
    await settle(tester);
    expect(find.text('Thinking'), findsOneWidget);
    expect(find.text('Looking at the notes first.'), findsOneWidget);

    run.add(
      const AgentSdkTrailed(
        LlmToolCall(
          callId: 'c1',
          name: 'webwork_get_section',
          arguments: {'sectionId': 'notes'},
        ),
      ),
    );
    await settle(tester);
    expect(find.text('webwork_get_section'), findsOneWidget);
    expect(
      tester
          .widget<Text>(
            find.descendant(
            of: find.byKey(const Key('tom-ai-trail-tool-status-c1')),
            matching: find.byType(Text),
          ),
          )
          .data,
      'running',
    );

    run.add(
      const AgentSdkTrailed(
        LlmToolResult(
          callId: 'c1',
          isError: false,
          text: 'Three notes.',
          fullLength: 12,
        ),
      ),
    );
    await settle(tester);
    expect(
      tester
          .widget<Text>(
            find.descendant(
            of: find.byKey(const Key('tom-ai-trail-tool-status-c1')),
            matching: find.byType(Text),
          ),
          )
          .data,
      'done',
    );
    expect(find.text('Three notes.'), findsOneWidget);

    // While the default session is running, the chat session starts too.
    final chat = app.ai.provider.run(
      webworkAiRequest(
        task: WebworkAiTask.agent,
        instruction: 'Tidy the headlines.',
      ),
    );
    var chatEnded = false;
    unawaited(chat.toList().then((_) => chatEnded = true));
    await waitFor(
      tester,
      () => transport.runs.length == 2,
      what: 'the chat run to reach the transport',
    );
    expect(
      find.byKey(const Key('tom-ai-trail-tab-default')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('tom-ai-trail-tab-chat')), findsOneWidget);
    expect(
      find.byKey(const Key('tom-ai-trail-running-default')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('tom-ai-trail-running-chat')),
      findsOneWidget,
    );
    expect(app.aiTrail.runningCount, 2);

    run.add(const AgentSdkTrailed(LlmTextDelta('Three short notes.')));
    unawaited(run.close());
    transport.runs[1].add(const AgentSdkTrailed(LlmTextDelta('Done.')));
    unawaited(transport.runs[1].close());
    var summaryEnded = false;
    unawaited(summary.done.then((_) => summaryEnded = true));
    await waitFor(
      tester,
      () => summaryEnded && chatEnded,
      what: 'both runs to end',
    );
    await settle(tester);
    expect(
      find.byKey(const Key('tom-ai-trail-running-default')),
      findsNothing,
    );
    expect(find.text('Three short notes.'), findsOneWidget);
    expect(find.byKey(const Key('tom-ai-trail-summary')), findsNWidgets(2));

    // The panel's open state reached the device file.
    await waitFor(tester, () {
      final file = File('${data.path}/${WebworkDeviceKeys.fileName}');
      return file.existsSync() &&
          file.readAsStringSync().contains('aiTrailPanel');
    }, what: 'the panel state to be written');
  });
}
