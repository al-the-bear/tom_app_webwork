/// woneprpd140 — `webwork_run_script` through an agent presentation, on the
/// real D4rt host: it runs a D33 section, and when the script throws, the run
/// it belongs to rolls back in full — its own writes and every earlier call's.
library;

import 'package:test/test.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = '00000000-0000-4000-8000-0000000014d0';
const idNote = '00000000-0000-4000-8000-0000000014d1';
const idScript = '00000000-0000-4000-8000-0000000014d2';

WebworkDocument documentWith(String source) => WebworkDocument.of(
  rootId: idRoot,
  sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: idNote)),
        WebworkChild(ref: WebworkRef(sectionId: idScript)),
      ],
    ),
    WebworkSection(
      id: idNote,
      headline: 'Note',
      type: WebworkSectionType.text,
      content: const {'blocks': []},
    ),
    WebworkSection(
      id: idScript,
      headline: 'Tidy',
      type: WebworkSectionType.script,
      content: {'language': 'dart', 'source': source},
    ),
  ],
);

AgentToolBinding<WebworkAgentToolContext> bindingFor(
  WebworkDocument doc,
  WebworkD4rtScriptHost host,
) => AgentToolBinding(
  context: WebworkHostedAgentToolContext(
    maxResultTokens: 8000,
    audit: AgentMemoryAuditLog(),
    invocation: webworkAgentInvocationWithScriptExecution(
      residualRiskShown: webworkAgentResidualRiskStatement,
    ),
    host: host,
    documents: [
      WebworkAgentDocument(
        locator: 'doc.webwork',
        dom: WebworkScopedDom(doc, WebworkLocalDomSink(doc)),
        document: doc,
      ),
    ],
  ),
  registry: webworkAgentTools,
);

/// Drives the run the way an MCP client does: through `tools/call`.
Future<String> Function(AgentToolBinding<WebworkAgentToolContext>) overMcp(
  List<(String, Map<String, Object?>)> calls,
) => (binding) async {
  final server = AgentInProcessMcpServer(
    binding,
    serverName: webworkAgentServerName,
  );
  var id = 0;
  for (final (name, arguments) in calls) {
    await server.handle({
      'jsonrpc': '2.0',
      'id': ++id,
      'method': 'tools/call',
      'params': {'name': name, 'arguments': arguments},
    });
  }
  return 'done';
};

void main() {
  late WebworkD4rtScriptHost host;
  setUp(() => host = WebworkD4rtScriptHost());
  tearDown(() => host.dispose());

  test(
    'WONEPRPD140-S1: a D33 section runs, and the run is kept',
    () async {
      final doc = documentWith('''
import 'package:webwork/webwork.dart';

String main() {
  document.require('$idNote').headline = 'Tidied';
  return 'ok';
}
''');
      final undo = WebworkUndoStack(doc);
      final audit = AgentMemoryAuditLog();
      final outcome = await AgentRun.execute(
        binding: bindingFor(doc, host),
        audit: audit,
        drive: overMcp([
          ('webwork_run_script', {'sectionId': idScript}),
        ]),
      );
      expect(outcome.status, AgentRunStatus.accepted);
      expect(doc.sections[idNote]!.headline, 'Tidied');
      expect(undo.undoCount, 1);
      expect(
        audit.entries.every((e) => e.entry == AgentAuditEntryPoint.mcp),
        isTrue,
      );
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test('WONEPRPD140-S2: a script that throws rolls the whole run back, an '
      'earlier call included', () async {
    final doc = documentWith('''
import 'package:webwork/webwork.dart';

void main() {
  document.require('$idNote').headline = 'Half-done';
  throw StateError('after one write');
}
''');
    final undo = WebworkUndoStack(doc);
    final audit = AgentMemoryAuditLog();
    final outcome = await AgentRun.execute(
      binding: bindingFor(doc, host),
      audit: audit,
      drive: overMcp([
        (
          'webwork_create_section',
          {'type': 'text', 'headline': 'Added first', 'parentId': idRoot},
        ),
        ('webwork_run_script', {'sectionId': idScript}),
      ]),
    );
    expect(outcome.status, AgentRunStatus.rolledBack);
    expect(outcome.failedStep, 2);
    expect(outcome.steps[1].error!.code, WebworkAgentErrorCodes.scriptFailed);
    expect(doc.sections, hasLength(3), reason: 'the created section is gone');
    expect(doc.sections[idRoot]!.children, hasLength(2));
    expect(doc.sections[idNote]!.headline, 'Note');
    expect(undo.canUndo, isFalse);
    expect(
      audit.entries
          .where((e) => e.op == 'createSection' || e.op == 'updateHeadline')
          .every((e) => e.outcome == AgentAuditOutcome.rolledBack),
      isTrue,
    );
  }, timeout: const Timeout(Duration(seconds: 60)));
}
