/// woneprpd138 — the D35 §5.1 invocation record, §5.2's consent, the §10
/// `agentTools` budgets, and the §5.4 statement.
library;

import 'package:test/test.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = '00000000-0000-4000-8000-000000001380';
const idScript = '00000000-0000-4000-8000-000000001381';

WebworkAgentToolContext contextWith(AgentInvocation invocation) {
  final document = WebworkDocument(rootId: idRoot)
    ..attachSection(
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef.section(idScript))],
      ),
    )
    ..attachSection(
      WebworkSection(
        id: idScript,
        headline: 'Tidy',
        type: WebworkSectionType.script,
        content: {'language': 'dart', 'source': 'int main() => 1;'},
      ),
    );
  return WebworkAgentToolContext(
    audit: AgentMemoryAuditLog(),
    invocation: invocation,
    documents: [
      WebworkAgentDocument(
        locator: 'doc.webwork',
        dom: WebworkScopedDom(document, WebworkLocalDomSink(document)),
        document: document,
      ),
    ],
  );
}

void main() {
  group('WONEPRPD138 — the invocation record', () {
    test('WONEPRPD138-1: an ordinary invocation cannot run scripts', () {
      final invocation = webworkAgentInvocation();
      expect(invocation.allowExecution, isFalse);
      expect(invocation.origin, AgentOrigin.localAgent);
      expect(invocation.origin.wire, 'local-agent');
      expect(invocation.invocationId, hasLength(32));
      expect(
        webworkAgentInvocation().invocationId,
        isNot(invocation.invocationId),
      );
    });

    test('WONEPRPD138-2: script execution is granted only against the §5.4 '
        'statement, exactly', () {
      expect(
        () => webworkAgentInvocationWithScriptExecution(
          residualRiskShown: 'Scripts are safe.',
        ),
        throwsArgumentError,
      );
      expect(
        () => webworkAgentInvocationWithScriptExecution(
          residualRiskShown: '$webworkAgentResidualRiskStatement ',
        ),
        throwsArgumentError,
        reason: 'not approximately — the text that was shown',
      );
      final granted = webworkAgentInvocationWithScriptExecution(
        residualRiskShown: webworkAgentResidualRiskStatement,
      );
      expect(granted.allowExecution, isTrue);
      expect(granted.origin, AgentOrigin.localAgent);
    });

    test('WONEPRPD138-3: origin admits local-agent and nothing else', () {
      expect(AgentOrigin.parse('local-agent'), AgentOrigin.localAgent);
      for (final other in ['remote', 'mcp', 'Local-Agent', 'local_agent', '']) {
        expect(
          () => AgentOrigin.parse(other),
          throwsArgumentError,
          reason: other,
        );
      }
      expect(AgentOrigin.values, hasLength(1));
    });

    test(
      'WONEPRPD138-4: the context reads consent from the invocation',
      () async {
        final plain = contextWith(webworkAgentInvocation());
        expect(plain.allowExecution, isFalse);
        final e = await () async {
          try {
            await webworkAgentTools.require('webwork_run_script').call(plain, {
              'sectionId': idScript,
            });
          } on AgentToolException catch (e) {
            return e;
          }
          fail('expected a refusal');
        }();
        expect(e.code, WebworkAgentErrorCodes.scriptExecutionDisabled);
        for (final hint in ['allowScriptExecution', 'setting', 'agentTools']) {
          expect(
            e.message,
            isNot(contains(hint)),
            reason: '§3.6: the refusal names no way to enable it ($hint)',
          );
        }

        final read = contextWith(
          webworkAgentInvocation(scope: webworkScope(allowWrite: false)),
        );
        expect(read.scope.allowWrite, isFalse);
      },
    );

    test('WONEPRPD138-5: the budgets come from the agentTools settings', () {
      const settings = WebworkAgentToolSettings(
        scriptStepBudget: 7,
        scriptTimeBudget: Duration(seconds: 3),
      );
      final invocation = webworkAgentInvocation(settings: settings);
      expect(invocation.stepBudget, 7);
      expect(invocation.timeBudget, const Duration(seconds: 3));
      expect(
        webworkAgentInvocation().stepBudget,
        WebworkAgentToolSettings.defaultStepBudget,
      );
    });
  });

  group('WONEPRPD138 — the agentTools settings group (§10)', () {
    test('WONEPRPD138-6: round-trips, and an untouched group is empty', () {
      const settings = WebworkAgentToolSettings(
        scriptStepBudget: 50,
        scriptTimeBudget: Duration(seconds: 9),
      );
      expect(WebworkAgentToolSettings.decode(settings.encode()), settings);
      expect(WebworkAgentToolSettings.defaults.toMap(), isEmpty);
      expect(
        WebworkAgentToolSettings.decode(null),
        WebworkAgentToolSettings.defaults,
      );
    });

    test('WONEPRPD138-7: consent is not a setting, and says so', () {
      expect(
        () => WebworkAgentToolSettings.decode('allowScriptExecution: true\n'),
        throwsA(
          isA<WebworkFormatException>().having(
            (e) => e.message,
            'message',
            contains('per invocation'),
          ),
        ),
      );
      expect(
        () => WebworkAgentToolSettings.decode('nonsense: 1\n'),
        throwsA(isA<WebworkFormatException>()),
      );
      expect(
        () => WebworkAgentToolSettings.decode('scriptStepBudget: 0\n'),
        throwsA(isA<WebworkFormatException>()),
      );
    });
  });

  group('WONEPRPD138 — the §5.4 statement', () {
    test('WONEPRPD138-8: says what §5.4 requires, in these words', () {
      // A second copy on purpose: weakening the statement means editing this
      // test too, which is a reviewed act rather than a drive-by rewording.
      expect(
        webworkAgentResidualRiskStatement,
        'Residual risk. With script execution enabled for this action, an '
        'agent-authored script is unsandboxed code running with your full '
        'privileges. It can read and write any file your account can, '
        "including this document's container. The exclusion of password "
        "sections from the agent's view is an authorization boundary that is "
        "not backed by containment: it governs what the agent's documented "
        'tools can reach, and it is deliberately not a guarantee about what '
        'executed code can reach. Enable this only for scripts you are '
        'willing to run yourself, and review the script before enabling it.',
      );
    });
  });
}
