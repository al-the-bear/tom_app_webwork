/// woneprpd138 — a tool-driven script run is held to the D35 §10 budgets of
/// its invocation, and a run that exceeds either aborts and rolls back.
///
/// Through the real host: `WebworkHostedAgentToolContext` over a
/// `WebworkD4rtScriptHost`, reached by calling `webwork_run_script` as an agent
/// does — not by calling the host directly, which would test the host's own
/// budgets rather than that the invocation's reach it.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = '00000000-0000-4000-8000-000000001390';
const idNote = '00000000-0000-4000-8000-000000001391';
const idScript = '00000000-0000-4000-8000-000000001392';

WebworkDocument documentWith(String source) {
  final doc = WebworkDocument(rootId: idRoot)
    ..adoptSection(
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: idNote)),
          WebworkChild(ref: WebworkRef(sectionId: idScript)),
        ],
      ),
    )
    ..adoptSection(
      WebworkSection(
        id: idNote,
        headline: 'Note',
        type: WebworkSectionType.text,
        content: const {'blocks': []},
      ),
    )
    ..adoptSection(
      WebworkSection(
        id: idScript,
        headline: 'Tidy',
        type: WebworkSectionType.script,
        content: {'language': 'dart', 'source': source},
      ),
    );
  doc.markClean();
  return doc;
}

Future<Object?> runAsAgent(
  WebworkDocument doc,
  WebworkAgentInvocation invocation,
  WebworkD4rtScriptHost host,
) async {
  final context = WebworkHostedAgentToolContext(
    maxResultTokens: 180000,
    audit: WebworkMemoryAuditLog(),
    invocation: invocation,
    host: host,
    documents: [
      WebworkAgentDocument(
        locator: 'doc.webwork',
        dom: WebworkScopedDom(doc, WebworkLocalDomSink(doc)),
        document: doc,
      ),
    ],
  );
  return webworkAgentTools.require('webwork_run_script').call(context, {
    'sectionId': idScript,
  });
}

WebworkAgentInvocation granted(WebworkAgentToolSettings settings) =>
    WebworkAgentInvocation.withScriptExecution(
      residualRiskShown: webworkAgentResidualRiskStatement,
      settings: settings,
    );

const threeWrites =
    '''
import 'package:webwork/webwork.dart';

void main() {
  final note = document.require('$idNote');
  note.headline = 'One';
  note.headline = 'Two';
  note.headline = 'Three';
}
''';

void main() {
  late WebworkD4rtScriptHost host;
  setUp(() => host = WebworkD4rtScriptHost());
  tearDown(() => host.dispose());

  test(
    'WONEPRPD138-S1: a run within both budgets completes',
    () async {
      final doc = documentWith(threeWrites);
      final result = await runAsAgent(
        doc,
        granted(const WebworkAgentToolSettings(scriptStepBudget: 10)),
        host,
      );
      expect(result, isA<Map>());
      expect((result! as Map)['outcome'], 'ok');
      expect((result as Map)['mutationCount'], 3);
      expect(doc.sections[idNote]!.headline, 'Three');
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test('WONEPRPD138-S2: exceeding the step budget aborts and rolls back '
      'what was applied', () async {
    final doc = documentWith(threeWrites);
    await expectLater(
      runAsAgent(
        doc,
        granted(const WebworkAgentToolSettings(scriptStepBudget: 2)),
        host,
      ),
      throwsA(
        isA<WebworkAgentToolException>().having(
          (e) => e.code,
          'code',
          WebworkAgentErrorCode.scriptFailed,
        ),
      ),
    );
    expect(doc.sections[idNote]!.headline, 'Note');
    expect(doc.sections[idRoot]!.children, hasLength(2));
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('WONEPRPD138-S3: exceeding the time budget aborts and rolls back '
      'what was applied', () async {
    final doc = documentWith('''
import 'package:webwork/webwork.dart';

void main() {
  document.require('$idNote').headline = 'Started';
  var n = 0;
  while (true) {
    n = n + 1;
  }
}
''');
    final started = DateTime.now();
    await expectLater(
      runAsAgent(
        doc,
        granted(
          const WebworkAgentToolSettings(
            scriptTimeBudget: Duration(milliseconds: 700),
          ),
        ),
        host,
      ),
      throwsA(
        isA<WebworkAgentToolException>().having(
          (e) => e.code,
          'code',
          WebworkAgentErrorCode.scriptFailed,
        ),
      ),
    );
    // The invocation's budget, not the 30 s default nor the scripting
    // group's ceiling, is what stopped it.
    expect(
      DateTime.now().difference(started),
      lessThan(const Duration(seconds: 5)),
    );
    expect(doc.sections[idNote]!.headline, 'Note');
  }, timeout: const Timeout(Duration(seconds: 60)));

  test(
    'WONEPRPD138-S4: without a grant nothing runs at all',
    () async {
      final doc = documentWith(threeWrites);
      await expectLater(
        runAsAgent(doc, WebworkAgentInvocation.mint(), host),
        throwsA(
          isA<WebworkAgentToolException>().having(
            (e) => e.code,
            'code',
            WebworkAgentErrorCode.scriptExecutionDisabled,
          ),
        ),
      );
      expect(doc.sections[idNote]!.headline, 'Note');
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
