/// woneqr27 — D35 §7: a tool call comes back over the CLI-server wire.
///
/// A request carrying a `toolBinding` declares the registry on an in-process
/// MCP server (a descriptor the far end rebuilds), and each call the model
/// makes arrives as the server→client request `agentSdk.toolCall` on the
/// socket the query is already using. The fixture plays the far end — the VS
/// Code extension's `AgentSdkBridge` or `webwork_ai_server.js`, which speak
/// the same request — and records what crossed the socket in both directions,
/// so these tests check the wire, not what the provider meant to send.
///
/// Both transports share `CliServerAiChannel`, so the relay is exercised
/// through the hosted one, whose fixture runs in-process and can be scripted;
/// the standalone path's own half (`webwork_ai_server.js`) is exercised by the
/// live suite.
@Timeout(Duration(seconds: 90))
library;

import 'package:test/test.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'support/fake_ai_server.dart';
import 'support/spawn_timings.dart';
import 'support/stand_in.dart';
import 'support/sessions.dart';

const _idRoot = '00000000-0000-4000-8000-0000000027a0';
const _idText = '00000000-0000-4000-8000-0000000027a1';
const _idNever = '00000000-0000-4000-8000-0000000027af';

WebworkDocument _document() => WebworkDocument.of(rootId: _idRoot, sections: [
  WebworkSection(
    id: _idRoot,
    headline: 'Root',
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

WebworkAgentToolBinding _binding(WebworkDocument document) =>
    WebworkAgentToolBinding(
      context: WebworkAgentToolContext(
        invocation: WebworkAgentInvocation.mint(),
        audit: WebworkMemoryAuditLog(),
        documents: [
          WebworkAgentDocument(
            locator: 'doc.webwork',
            dom: WebworkScopedDom(document, WebworkLocalDomSink(document)),
            document: document,
          ),
        ],
      ),
    );

/// A provider over the hosted transport, aimed at [server] alone.
Future<AnthropicWebworkAiProvider> _provider(FakeAiServer server) async {
  final selector = WebworkAiTransportSelector([
    HostedCliServerAiTransport(minPort: server.port, maxPort: server.port),
  ]);
  await selector.initialize();
  addTearDown(selector.dispose);
  return AnthropicWebworkAiProvider(sessions: testSessions(), selector: selector);
}

/// The `options` the query carried on the wire.
Map<String, dynamic> _queryOptions(FakeAiServer server) {
  final query = server.requests.firstWhere(
    (r) => r['method'] == 'agentSdk.queryVce',
  );
  return ((query['params'] as Map)['options'] as Map).cast<String, dynamic>();
}

/// The text of a `CallToolResult` answer.
String _answerText(Map<String, dynamic> answer) =>
    (((answer['result'] as Map)['content'] as List).single as Map)['text']
        as String;

void main() {
  test(
    'WONEQR27-1: a read and a write call round-trip through the binding, and '
    'the query declares exactly the registry',
    () async {
      final server = await FakeAiServer.start(
        behaviour: FakeAiServerBehaviour.callTools,
        replies: const ['Reading the chapter.', 'Renamed it.'],
      );
      addTearDown(server.stop);
      server.toolCalls = [
        ('webwork', 'webwork_get_section', {'sectionId': _idText}),
        (
          'webwork',
          'webwork_update_section',
          {'sectionId': _idText, 'headline': 'Renamed'},
        ),
      ];
      final provider = await _provider(server);
      expect(provider.capabilities.canUseTools, isTrue);
      final document = _document();
      final binding = _binding(document);

      final answer = await provider
          .complete(
            WebworkAiRequest(
              task: WebworkAiTask.agent,
              prompt: 'Rename the chapter.',
              toolBinding: binding,
            ),
          )
          .join();

      // The text after a tool call is its own paragraph.
      expect(answer, 'Reading the chapter.\n\nRenamed it.');

      // Both calls ran in the app, through the binding.
      expect(server.toolAnswers, hasLength(2));
      expect(_answerText(server.toolAnswers[0]), contains('Chapter 1'));
      expect((server.toolAnswers[0]['result'] as Map)['isError'], isFalse);
      expect(_answerText(server.toolAnswers[1]), contains('Renamed'));
      expect((server.toolAnswers[1]['result'] as Map)['isError'], isFalse);
      expect(document.sections[_idText]!.headline, 'Renamed');
      expect([for (final s in binding.steps) s.toolName], [
        'webwork_get_section',
        'webwork_update_section',
      ]);
      expect(binding.failure, isNull);

      // The declaration is the registry, generated; the SDK's own tools are
      // off and only the document tools are allowed.
      final options = _queryOptions(server);
      final names = [for (final tool in binding.registry.tools) tool.name];
      final declared =
          ((options['mcpServers'] as Map)['webwork'] as Map)
              .cast<String, dynamic>();
      expect(declared['type'], 'sdk');
      expect([
        for (final tool in declared['tools'] as List) (tool as Map)['name'],
      ], names);
      expect(
        ((declared['tools'] as List).first as Map)['inputSchema'],
        binding.registry.tools.first.arguments.toJsonSchema(),
      );
      expect(options['tools'], isEmpty);
      expect(options['allowedTools'], [
        for (final name in names) 'mcp__webwork__$name',
      ]);
      expect(options['strictMcpConfig'], isTrue);
      expect(options['maxTurns'], agentRunMaxTurns);
      expect(options['maxTurns'], greaterThan(1));
    },
  );

  test(
    'WONEQR27-2: a tool the request did not declare is answered with an '
    'error and never reaches the binding',
    () async {
      final server = await FakeAiServer.start(
        behaviour: FakeAiServerBehaviour.callTools,
        replies: const ['Trying.', 'Could not.'],
      );
      addTearDown(server.stop);
      server.toolCalls = [
        ('webwork', 'webwork_format_disk', {'sectionId': _idText}),
      ];
      final provider = await _provider(server);
      final binding = _binding(_document());

      await provider
          .complete(
            WebworkAiRequest(
              task: WebworkAiTask.agent,
              prompt: 'x',
              toolBinding: binding,
            ),
          )
          .join();

      expect(server.toolAnswers.single.containsKey('error'), isTrue);
      expect(server.toolAnswers.single.containsKey('result'), isFalse);
      expect(binding.steps, isEmpty);
    },
  );

  test(
    'WONEQR27-3: a refused call is answered with isError and the §3.6 code, '
    'and is recorded as the failed step',
    () async {
      final server = await FakeAiServer.start(
        behaviour: FakeAiServerBehaviour.callTools,
        replies: const ['Updating.', 'That section does not exist.'],
      );
      addTearDown(server.stop);
      server.toolCalls = [
        (
          'webwork',
          'webwork_update_section',
          {'sectionId': _idNever, 'headline': 'Nope'},
        ),
      ];
      final provider = await _provider(server);
      final document = _document();
      final binding = _binding(document);

      final answer = await provider
          .complete(
            WebworkAiRequest(
              task: WebworkAiTask.agent,
              prompt: 'x',
              toolBinding: binding,
            ),
          )
          .join();

      final result = server.toolAnswers.single['result'] as Map;
      expect(result['isError'], isTrue);
      expect(_answerText(server.toolAnswers.single), contains('E_NOT_FOUND'));
      expect(binding.failure?.index, 1);
      expect(binding.failure?.toolName, 'webwork_update_section');
      expect(document.sections[_idText]!.headline, 'Chapter 1');
      // A refusal is an answer: the run carries on to the model's reply.
      expect(answer, contains('does not exist'));
    },
  );

  test(
    'WONEQR27-4: without a binding no tool is offered — no MCP server, '
    'nothing allowed, one turn',
    () async {
      final server = await FakeAiServer.start(replies: const ['Plain.']);
      addTearDown(server.stop);
      final provider = await _provider(server);

      expect(
        await provider
            .complete(
              const WebworkAiRequest(task: WebworkAiTask.summarize, prompt: 'x'),
            )
            .join(),
        'Plain.',
      );

      final options = _queryOptions(server);
      expect(options.containsKey('mcpServers'), isFalse);
      expect(options['tools'], isEmpty);
      expect(options['allowedTools'], isEmpty);
      expect(options.containsKey('strictMcpConfig'), isFalse);
      expect(options['maxTurns'], 1);
    },
  );

  test(
    'WONEQR27-5: both transports report canUseTools',
    () async {
      final server = await FakeAiServer.start();
      addTearDown(server.stop);
      final hosted = HostedCliServerAiTransport(
        minPort: server.port,
        maxPort: server.port,
      );
      final standalone = StandaloneNodeAiTransport(
        node: webworkNodeAt(standInExecutable),
        serverScript: 'test/support/fake_ai_server.dart',
        startupTimeout: spawnStartupTimeout,
      );
      addTearDown(hosted.close);
      addTearDown(standalone.close);
      expect(hosted.capabilities.canUseTools, isTrue);
      expect(standalone.capabilities.canUseTools, isTrue);
    },
  );
}
