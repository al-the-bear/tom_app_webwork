/// woneprp8 — the privacy conformance suite (`spec_ai_integration` §4).
///
/// §4 rule 1 says password sections are never sent to a provider; §4 rule 4
/// says nothing is sent that the user did not ask to send. Both are claims
/// about **what crosses the wire**, so both are tested against what crossed
/// the wire rather than against what the assembler intended to produce — a
/// test of the assembler's output would keep passing if some later layer put a
/// secret back.
///
/// Getting that evidence differs per transport, and the difference is the
/// point rather than an inconvenience:
///
/// - **Hosted** talks to a fixture in this isolate, so the test reads
///   [FakeAiServer.receivedBytes] directly.
/// - **Standalone** talks to a fixture in a *child process*, whose buffers are
///   unreachable. So that child echoes back the prompt it received
///   (`echo_ai_server.dart`) and the test inspects the echo: a secret would
///   have had to cross the socket to come back.
///
/// Both are the real transport over the real wire; neither stands in for the
/// other.
///
/// **Deadlines (`woneprpc25`).** Every test here that spawns a child is bounded
/// twice: by the transport's `startupTimeout` and by the harness. Those two
/// were both 30s — `dart test`'s default — and the harness timer starts
/// earlier, covering `setUp`, two `node --version` spawns and the server
/// spawn, so it always reached zero first. A slow start therefore abandoned
/// the body mid-`connect()` and left a live child for `tearDown` to SIGTERM,
/// which the in-flight connect then reported as the child crashing. The
/// harness bound is now three times the startup bound; see
/// `support/spawn_timings.dart` for the rule, why it is not "raise the
/// timeout until it passes", and the test that keeps the literal below in
/// step with it — `package:test` parses this annotation itself and accepts
/// only a literal, so the number cannot be the shared constant and is checked
/// against it instead.
@Timeout(Duration(seconds: 90))
library;

import 'package:test/test.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_core_agent_sdk/tom_core_agent_sdk.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_core_llm/tom_core_llm.dart';

import 'package:tom_core_agent_sdk/testing.dart';
import 'support/stand_in.dart';
import 'support/sessions.dart';

const _idFocus = '00000000-0000-4000-8000-000000000010';
const _idNote = '00000000-0000-4000-8000-000000000011';
const _idPassword = '00000000-0000-4000-8000-000000000012';

/// The strings that must never appear on the wire. Deliberately distinctive, so
/// a match cannot be a coincidence of ordinary prose.
const _secretPassword = 'hunter2-ZQ7-never-send-me';
const _secretUser = 'admin-ZQ7-never-send-me';
const _secretUrl = 'https://vault-ZQ7.example.invalid';
const _secretNotes = 'recovery-code-ZQ7-9931';

WebworkSection _text(
  String id,
  String headline,
  String body, {
  List<WebworkChild>? children,
}) => WebworkSection(
  id: id,
  headline: headline,
  type: WebworkSectionType.text,
  children: children,
  content: {
    'blocks': [
      {
        'type': 'paragraph',
        'data': {
          'delta': [
            {'insert': body},
          ],
        },
      },
    ],
  },
);

/// A document whose focus section has an ordinary child and a password child.
WebworkDocument _documentWithASecret() => WebworkDocument.of(
  rootId: _idFocus,
  sections: [
    _text(
      _idFocus,
      'Release notes',
      'Ship the thing.',
      children: [
        WebworkChild(ref: WebworkRef(sectionId: _idNote)),
        WebworkChild(ref: WebworkRef(sectionId: _idPassword)),
      ],
    ),
    _text(_idNote, 'Checklist', 'Tag the release.'),
    WebworkSection(
      id: _idPassword,
      headline: 'Deployment vault',
      type: WebworkSectionType.password,
      content: {
        'username': _secretUser,
        'password': TomProtectedValue.of(_secretPassword),
        'url': _secretUrl,
        'notes': _secretNotes,
      },
    ),
  ],
);

/// The request a user would actually issue on a section that happens to have a
/// password child.
LlmRequest _summarizeRequest() => webworkAiRequest(
  task: WebworkAiTask.summarize,
  instruction: 'Summarize this section.',
  context: WebworkAiContextAssembler()
      .assemble(_documentWithASecret(), _idFocus)
      .text,
);

/// The assertions applied to whatever text is proven to have crossed the wire.
void _expectSentButSecretless(String sent) {
  // The request really was sent — otherwise "no secret found" would be
  // trivially true.
  expect(sent, contains('Summarize this section.'));
  expect(sent, contains('Release notes'));
  // The password section's Title is not a secret and §4 permits it; the fields
  // are what must never appear.
  expect(sent, contains('Deployment vault'));

  expect(sent, isNot(contains(_secretPassword)));
  expect(sent, isNot(contains(_secretUser)));
  expect(sent, isNot(contains(_secretUrl)));
  expect(sent, isNot(contains(_secretNotes)));
}

Future<AgentSdkSessionProvider> _providerOver(
  AgentSdkServerTransport transport,
) async {
  final selector = AgentSdkTransportSelector([transport]);
  await selector.initialize();
  expect(
    selector.isAvailable,
    isTrue,
    reason:
        'the fixture transport must be reachable for this test to mean '
        'anything',
  );
  return webworkAiProvider(
    sessions: testSessions(inProcess: true),
    selector: selector,
  );
}

void main() {
  group('§4 rule 1 — a password section cannot reach the wire', () {
    test('via the hosted transport, read off the received bytes', () async {
      final server = await FakeAiServer.start();
      addTearDown(server.stop);

      final transport = HostedCliServerAiTransport(
        minPort: server.port,
        maxPort: server.port,
      );
      final provider = await _providerOver(transport);
      addTearDown(transport.close);

      await llmAnswerText(provider.run(_summarizeRequest())).toList();

      _expectSentButSecretless(server.receivedText);
    });

    test('via the standalone transport, read off the child\'s echo', () async {
      final transport = StandaloneNodeAiTransport(
        node: llmNodeAt(standInExecutable),
        serverScript: agentSdkFixtureScript('echo_ai_server'),
        startupTimeout: spawnStartupTimeout,
      );
      final provider = await _providerOver(transport);
      addTearDown(transport.close);

      final echoed = (await llmAnswerText(
        provider.run(_summarizeRequest()),
      ).toList()).join();

      _expectSentButSecretless(echoed);
    });

    test('the assembler yields no secret even when the password section is '
        'itself the focus', () {
      final context = WebworkAiContextAssembler().assemble(
        _documentWithASecret(),
        _idPassword,
      );
      expect(context.text, contains('Deployment vault'));
      expect(context.text, isNot(contains(_secretPassword)));
      expect(context.text, isNot(contains(_secretUser)));
      expect(context.text, isNot(contains(_secretUrl)));
      expect(context.text, isNot(contains(_secretNotes)));
    });

    test('the transport seam offers no way to reach a document at all', () {
      // The structural half of the argument. A completion request carries two
      // strings and nothing else, so below this line there is no accessor
      // through which a section — password or otherwise — could be read. The
      // rule is enforced by the shape of the type, not by a check somebody has
      // to remember to write.
      const request = AgentSdkCompletionRequest(prompt: 'p', context: 'c');
      expect(request.wirePrompt, 'p\n\n---\n\nc');
    });
  });

  group('§4 rule 4 — explicit send', () {
    test('probing and connecting put no document text on the wire', () async {
      final server = await FakeAiServer.start();
      addTearDown(server.stop);

      final transport = HostedCliServerAiTransport(
        minPort: server.port,
        maxPort: server.port,
      );
      addTearDown(transport.close);

      await transport.probe();
      await transport.connect();
      // Give any background traffic a chance to appear before asserting there
      // is none.
      await Future<void>.delayed(const Duration(milliseconds: 100));

      // Discovery asks the server who it is. That is the only thing it says.
      expect(
        server.requests.map((r) => r['method']),
        everyElement('workspace.getInfoVce'),
      );
    });

    test('a stream nobody listens to is never sent', () async {
      final server = await FakeAiServer.start();
      addTearDown(server.stop);

      final transport = HostedCliServerAiTransport(
        minPort: server.port,
        maxPort: server.port,
      );
      await transport.connect();
      addTearDown(transport.close);

      final stream = transport.complete(
        const AgentSdkCompletionRequest(prompt: 'Explicit.'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        server.requests.where((r) => r['method'] == 'agentSdk.queryVce'),
        isEmpty,
        reason: 'building a request must not be the same act as sending it',
      );

      await stream.toList();
      expect(
        server.requests.where((r) => r['method'] == 'agentSdk.queryVce').length,
        1,
        reason: 'and asking for it must send it exactly once',
      );
    });
  });
}
