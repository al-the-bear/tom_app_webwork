/// wonetesta16 — a **real** run reaches Webwork as its whole D13 §12.3 trail:
/// the far end's start, thinking, text, a tool call, its result, the usage and
/// the end — through each transport.
///
/// The offline suite (`wonetesta16_full_event_stream_test.dart`) replays
/// recorded SDK messages; this run is where they are recorded. With
/// `WEBWORK_AI_RECORD=1` each transport's messages are written, sanitized, to
/// `test/fixtures/sdk_messages/<transport>_agent_run.json` — re-record when
/// the Agent SDK, the model or a transport changes.
///
/// Gated as `woneqr27_agent_tools_live_test.dart` is: `WEBWORK_AI_LIVE=1` for
/// the standalone half (Node ≥ 20, `npm ci` in `node/`, and
/// `ANTHROPIC_API_KEY` or the ambient Claude Code login),
/// `WEBWORK_AI_LIVE_HOSTED=1` for the hosted half (a VS Code window running
/// the Tom extension's CLI server). Each half probes first: a transport with
/// no model behind it SKIPS naming the credential, an unreachable one FAILS.
@Timeout(Duration(minutes: 4))
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_ai/live_probe.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'support/node_runtime.dart';
import 'support/sessions.dart';

const _liveVar = 'WEBWORK_AI_LIVE';
const _liveHostedVar = 'WEBWORK_AI_LIVE_HOSTED';
const _recordVar = 'WEBWORK_AI_RECORD';
const _keyVar = 'ANTHROPIC_API_KEY';
const _workspaceVar = 'WEBWORK_AI_LIVE_WORKSPACE';

const _idRoot = '00000000-0000-4000-8000-0000000a1600';
const _idText = '00000000-0000-4000-8000-0000000a1601';

/// An instruction that asks for a little reasoning and exactly one tool call,
/// so a run has something to think about and something to do.
const _instruction =
    'The open document has a section with id $_idText. Think it through '
    'before acting: find the smallest prime number greater than 380 whose '
    'digits sum to 13, and check your answer. Then call '
    'webwork_update_section once with that sectionId and that prime as the '
    'headline. Call no other tool. Then reply with the single word DONE.';

bool _enabled(String name) {
  final value = Platform.environment[name];
  return value != null && value.isNotEmpty;
}

bool _skipWithoutModel(WebworkAiProbe probe) {
  switch (probe.outcome) {
    case WebworkAiProbeOutcome.answered:
      return false;
    case WebworkAiProbeOutcome.noModel:
      markTestSkipped(probe.detail);
      return true;
    case WebworkAiProbeOutcome.unreachable:
      fail('the live transport could not be reached: ${probe.detail}');
  }
}

WebworkDocument _document() => WebworkDocument.of(rootId: _idRoot, sections: [
      WebworkSection(
        id: _idRoot,
        headline: 'Handbook',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef(sectionId: _idText))],
      ),
      WebworkSection(
        id: _idText,
        headline: 'Chapter 1',
        type: WebworkSectionType.text,
        content: {'format': webworkDocFormat, 'blocks': <Object?>[]},
      ),
    ]);

/// The `system/init` fields D13 §12.3 reads, and the ones that identify the
/// message; the rest describe the recording machine's own setup (its
/// plugins, skills, memory paths, slash commands) and stay out of a committed
/// fixture.
const _initKeys = {
  'type',
  'subtype',
  'model',
  'tools',
  'mcp_servers',
  'permissionMode',
  'session_id',
  'uuid',
};

/// [value] with everything that names this machine, this account or this
/// session replaced:
/// a fixture is committed, and the tracked-artifact check refuses a path under
/// a user's home — written plainly or in the SDK's dashed project form.
Object? _sanitize(Object? value, String home) => switch (value) {
      Map() => {
          for (final e in value.entries)
            if (value['subtype'] != 'init' || _initKeys.contains('${e.key}'))
              '${e.key}': switch ('${e.key}') {
                'session_id' => 'session-fixture',
                'uuid' => 'uuid-fixture',
                'cwd' => '/work',
                // The account's usage against its plan: not the run's, and
                // not for a committed file.
                'rate_limit_info' => {'status': 'allowed'},
                _ => _sanitize(e.value, home),
              },
        },
      List() => [for (final v in value) _sanitize(v, home)],
      String() when home.isNotEmpty => value
          .replaceAll(home, '/home/user')
          .replaceAll(home.replaceAll('/', '-'), '-home-user'),
      _ => value,
    };

/// Runs one agent request through [transport] and checks that every D13
/// §12.3 kind a tool-calling run produces arrived; records the SDK messages
/// when asked.
Future<void> _expectFullTrail(WebworkAiTransport transport, String name) async {
  final selector = WebworkAiTransportSelector([transport]);
  await selector.initialize();
  addTearDown(selector.dispose);
  expect(selector.isAvailable, isTrue);
  final provider = AnthropicWebworkAiProvider(sessions: testSessions(), selector: selector);

  final recorded = <Map<String, dynamic>>[];
  CliServerAiChannel.debugMessageTap = (_, raw) => recorded.add(raw);
  addTearDown(() => CliServerAiChannel.debugMessageTap = null);

  final document = _document();
  final binding = WebworkAgentToolBinding(
    context: WebworkAgentToolContext(
      invocation: WebworkAgentInvocation.mint(),
      audit: WebworkMemoryAuditLog(),
      documents: [
        WebworkAgentDocument(
          locator: 'handbook.webwork',
          dom: WebworkScopedDom(document, WebworkLocalDomSink(document)),
          document: document,
        ),
      ],
    ),
  );

  final events = await provider
      .run(WebworkAiRequest(
        task: WebworkAiTask.agent,
        prompt: _instruction,
        toolBinding: binding,
      ))
      .toList();

  final kinds = [for (final e in events) e.kind];
  // ignore: avoid_print
  print('WONETESTA16 $name: ${kinds.toSet()} '
      '(${recorded.length} SDK messages, headline '
      '"${document.sections[_idText]!.headline}")');

  if (_enabled(_recordVar)) {
    final home = Platform.environment['HOME'] ?? '';
    final file = File('test/fixtures/sdk_messages/${name}_agent_run.json')
      ..createSync(recursive: true);
    file.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(_sanitize(recorded, home))}\n',
    );
  }

  expect(kinds.first, 'runStarted');
  expect(kinds[1], 'userPrompt');
  expect(kinds.last, 'runEnded');
  expect((events.last as WebworkAiRunEnded).outcome,
      WebworkAiRunOutcome.completed);
  for (final kind in [
    'systemInit',
    'thinkingDelta',
    'textDelta',
    'toolCall',
    'toolResult',
    'usage',
  ]) {
    expect(kinds, contains(kind), reason: 'no $kind in a real tool run');
  }
  final call = events.whereType<WebworkAiToolCall>().first;
  expect(call.name, 'webwork_update_section');
  expect(events.whereType<WebworkAiToolResult>().map((r) => r.callId),
      contains(call.callId));
  expect(events.whereType<WebworkAiRunError>(), isEmpty);
  // The smallest prime above 380 whose digits sum to 13.
  expect(document.sections[_idText]!.headline, contains('409'));
}

void main() {
  group('standalone (own Node process)', () {
    if (!_enabled(_liveVar)) {
      test('WONETESTA16-LIVE-STANDALONE: skipped — set $_liveVar [1012]', () {},
          skip: 'set $_liveVar=1 to enable');
      return;
    }
    final node = findNodeForTests();
    if (node == null) {
      test('WONETESTA16-LIVE-STANDALONE: skipped — needs Node >= 20 [1012]',
          () {},
          skip: 'no Node >= 20 found');
      return;
    }
    final script = resolveDefaultServerScript();
    StandaloneNodeAiTransport build() => StandaloneNodeAiTransport(
          node: webworkNodeAt(node),
          serverScript: script,
          apiKey: Platform.environment[_keyVar],
          startupTimeout: const Duration(seconds: 60),
          onStderr: (line) => printOnFailure('[server] $line'),
        );

    late final WebworkAiProbe probe;
    setUpAll(() async => probe = await probeWebworkAiModel(build()));

    test(
      'WONETESTA16-LIVE-STANDALONE: a real tool run arrives as its whole '
      'trail [1012]',
      () async {
        if (_skipWithoutModel(probe)) return;
        await _expectFullTrail(build(), 'standalone');
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  });

  group('hosted (VS Code CLI server)', () {
    if (!_enabled(_liveHostedVar)) {
      test('WONETESTA16-LIVE-HOSTED: skipped — set $_liveHostedVar [1012]',
          () {},
          skip: 'set $_liveHostedVar=1 with VS Code running to enable');
      return;
    }
    HostedCliServerAiTransport build() => HostedCliServerAiTransport(
          workspaceName: Platform.environment[_workspaceVar],
        );

    late final WebworkAiProbe probe;
    setUpAll(() async => probe = await probeWebworkAiModel(build()));

    test(
      'WONETESTA16-LIVE-HOSTED: a real tool run arrives as its whole trail '
      '[1012]',
      () async {
        if (_skipWithoutModel(probe)) return;
        await _expectFullTrail(build(), 'hosted');
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  });
}
