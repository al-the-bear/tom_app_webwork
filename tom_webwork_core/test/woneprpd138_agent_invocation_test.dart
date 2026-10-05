/// woneprpd138 — the D35 §5.1 invocation record, §5.2's consent, the §10
/// `agentTools` budgets, and the §5.4 statement.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = '00000000-0000-4000-8000-000000001380';
const idScript = '00000000-0000-4000-8000-000000001381';

WebworkAgentToolContext contextWith(WebworkAgentInvocation invocation) {
  final document = WebworkDocument(rootId: idRoot)
    ..attachSection(WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef.section(idScript))],
    ))
    ..attachSection(WebworkSection(
      id: idScript,
      headline: 'Tidy',
      type: WebworkSectionType.script,
      content: {'language': 'dart', 'source': 'int main() => 1;'},
    ));
  return WebworkAgentToolContext(
    audit: WebworkMemoryAuditLog(),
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
      final invocation = WebworkAgentInvocation.mint();
      expect(invocation.allowScriptExecution, isFalse);
      expect(invocation.origin, WebworkAgentOrigin.localAgent);
      expect(invocation.origin.wire, 'local-agent');
      expect(invocation.invocationId, hasLength(32));
      expect(WebworkAgentInvocation.mint().invocationId,
          isNot(invocation.invocationId));
    });

    test(
        'WONEPRPD138-2: script execution is granted only against the §5.4 '
        'statement, exactly', () {
      expect(
        () => WebworkAgentInvocation.withScriptExecution(
            residualRiskShown: 'Scripts are safe.'),
        throwsArgumentError,
      );
      expect(
        () => WebworkAgentInvocation.withScriptExecution(
            residualRiskShown: '$webworkAgentResidualRiskStatement '),
        throwsArgumentError,
        reason: 'not approximately — the text that was shown',
      );
      final granted = WebworkAgentInvocation.withScriptExecution(
          residualRiskShown: webworkAgentResidualRiskStatement);
      expect(granted.allowScriptExecution, isTrue);
      expect(granted.origin, WebworkAgentOrigin.localAgent);
    });

    test('WONEPRPD138-3: origin admits local-agent and nothing else', () {
      expect(WebworkAgentOrigin.parse('local-agent'),
          WebworkAgentOrigin.localAgent);
      for (final other in ['remote', 'mcp', 'Local-Agent', 'local_agent', '']) {
        expect(() => WebworkAgentOrigin.parse(other), throwsArgumentError,
            reason: other);
      }
      expect(WebworkAgentOrigin.values, hasLength(1));
    });

    test('WONEPRPD138-4: the context reads consent from the invocation',
        () async {
      final plain = contextWith(WebworkAgentInvocation.mint());
      expect(plain.allowScriptExecution, isFalse);
      final e = await () async {
        try {
          await webworkAgentTools
              .require('webwork_run_script')
              .call(plain, {'sectionId': idScript});
        } on WebworkAgentToolException catch (e) {
          return e;
        }
        fail('expected a refusal');
      }();
      expect(e.code, WebworkAgentErrorCode.scriptExecutionDisabled);
      for (final hint in ['allowScriptExecution', 'setting', 'agentTools']) {
        expect(e.message, isNot(contains(hint)),
            reason: '§3.6: the refusal names no way to enable it ($hint)');
      }

      final read = contextWith(
          WebworkAgentInvocation.mint(scope: WebworkScope(allowWrite: false)));
      expect(read.scope.allowWrite, isFalse);
    });

    test('WONEPRPD138-5: the budgets come from the agentTools settings', () {
      const settings = WebworkAgentToolSettings(
        scriptStepBudget: 7,
        scriptTimeBudget: Duration(seconds: 3),
      );
      final invocation = WebworkAgentInvocation.mint(settings: settings);
      expect(invocation.stepBudget, 7);
      expect(invocation.timeBudget, const Duration(seconds: 3));
      expect(WebworkAgentInvocation.mint().stepBudget,
          WebworkAgentToolSettings.defaultStepBudget);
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
      expect(WebworkAgentToolSettings.decode(null),
          WebworkAgentToolSettings.defaults);
    });

    test('WONEPRPD138-7: consent is not a setting, and says so', () {
      expect(
        () => WebworkAgentToolSettings.decode('allowScriptExecution: true\n'),
        throwsA(isA<WebworkFormatException>().having(
            (e) => e.message, 'message', contains('per invocation'))),
      );
      expect(() => WebworkAgentToolSettings.decode('nonsense: 1\n'),
          throwsA(isA<WebworkFormatException>()));
      expect(() => WebworkAgentToolSettings.decode('scriptStepBudget: 0\n'),
          throwsA(isA<WebworkFormatException>()));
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
