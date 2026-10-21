/// woneqr53 — D35 on the real D4rt host: `webwork_create_script_section` with
/// `run: true` is one undo group (§3.3), an agent runs a section it created
/// itself (§3.4), `E_SCRIPT_FAILED` names its step (§3.6), and the owner's
/// re-check refuses a write the worker's replica allowed (§4.4).
library;

import 'package:test/test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = '00000000-0000-4000-8000-0000000053c0';
const idNote = '00000000-0000-4000-8000-0000000053c1';
const idFolder = '00000000-0000-4000-8000-0000000053c2';
const idLate = '00000000-0000-4000-8000-0000000053c3';

WebworkDocument sample() {
  final doc = WebworkDocument.of(
    rootId: idRoot,
    sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: idNote)),
          WebworkChild(ref: WebworkRef(sectionId: idFolder)),
        ],
      ),
      WebworkSection(
        id: idNote,
        headline: 'Note',
        type: WebworkSectionType.text,
        content: const {'blocks': []},
      ),
      WebworkSection(
        id: idFolder,
        headline: 'Folder',
        type: WebworkSectionType.container,
      ),
    ],
  );
  doc.markClean();
  return doc;
}

WebworkHostedAgentToolContext contextFor(
  WebworkDocument doc,
  WebworkD4rtScriptHost host,
  AgentAuditLog audit,
) => WebworkHostedAgentToolContext(
  maxResultTokens: 8000,
  audit: audit,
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
);

const renameNote =
    '''
import 'package:webwork/webwork.dart';

String main() {
  document.require('$idNote').headline = 'Renamed by script';
  return 'ok';
}
''';

const renameThenThrow =
    '''
import 'package:webwork/webwork.dart';

void main() {
  document.require('$idNote').headline = 'Half-done';
  throw StateError('after one write');
}
''';

void main() {
  late WebworkD4rtScriptHost host;
  setUp(() => host = WebworkD4rtScriptHost());
  tearDown(() => host.dispose());

  const timeout = Timeout(Duration(seconds: 90));

  test(
    'WONEQR53-3a: create with run: true is one undo entry — undoing it takes '
    'the section and the run\'s writes together',
    () async {
      final doc = sample();
      final undo = WebworkUndoStack(doc);
      final audit = AgentMemoryAuditLog();
      final result =
          await webworkAgentTools.invoke(
                contextFor(doc, host, audit),
                'webwork_create_script_section',
                {
                  'headline': 'Rename',
                  'source': renameNote,
                  'parentId': idRoot,
                  'run': true,
                },
              )
              as Map;
      final created = result['sectionId']! as String;
      expect((result['runResult']! as Map)['returnValue'], 'ok');
      expect(doc.sections[created]!.type, WebworkSectionType.script);
      expect(doc.sections[idNote]!.headline, 'Renamed by script');
      expect(undo.undoCount, 1, reason: 'one call, one group (§3.3)');

      await undo.undo();
      expect(doc.sections.containsKey(created), isFalse);
      expect(doc.sections[idNote]!.headline, 'Note');
      expect(
        [for (final e in audit.entries) e.op],
        containsAllInOrder([
          'createSection',
          'webwork_create_script_section',
          'updateHeadline',
          'webwork_create_script_section',
        ]),
      );
    },
    timeout: timeout,
  );

  test('WONEQR53-3b: a run that fails takes the create with it, and names its '
      'step — the real host (WONEQR53-2)', () async {
    final doc = sample();
    final undo = WebworkUndoStack(doc);
    final audit = AgentMemoryAuditLog();
    AgentToolException? refusal;
    try {
      await webworkAgentTools.invoke(
        contextFor(doc, host, audit),
        'webwork_create_script_section',
        {
          'headline': 'Broken',
          'source': renameThenThrow,
          'parentId': idRoot,
          'run': true,
        },
      );
    } on AgentToolException catch (e) {
      refusal = e;
    }
    expect(refusal!.code, WebworkAgentErrorCodes.scriptFailed);
    expect(
      refusal.step,
      2,
      reason: 'one write applied, the second step failed',
    );
    expect(doc.sections, hasLength(3), reason: 'the section went too');
    expect(doc.sections[idNote]!.headline, 'Note');
    expect(doc.dirty, isFalse);
    expect(undo.canUndo, isFalse);
    final create = audit.entries.firstWhere((e) => e.op == 'createSection');
    expect(create.outcome, AgentAuditOutcome.rolledBack);
  }, timeout: timeout);

  test('WONEQR53-3c: an agent runs a section it created itself, in one run, '
      'kept as one undo entry', () async {
    final doc = sample();
    final undo = WebworkUndoStack(doc);
    final binding = AgentToolBinding(
      context: contextFor(doc, host, AgentMemoryAuditLog()),
      registry: webworkAgentTools,
    );
    final outcome = await AgentRun.execute(
      binding: binding,
      audit: AgentMemoryAuditLog(),
      drive: (binding) async {
        final made = await binding.dispatch('webwork_create_script_section', {
          'headline': 'Rename',
          'source': renameNote,
          'parentId': idRoot,
        });
        final id = (made.value! as Map)['sectionId']! as String;
        final ran = await binding.dispatch('webwork_run_script', {
          'sectionId': id,
        });
        expect(ran.isError, isFalse, reason: ran.toText());
        return 'done';
      },
    );
    expect(outcome.status, AgentRunStatus.accepted);
    expect(doc.sections[idNote]!.headline, 'Renamed by script');
    expect(doc.sections, hasLength(4));
    expect(undo.undoCount, 1);
  }, timeout: timeout);

  group('WONEQR53-4 the owner re-checks on the real document (§4.4)', () {
    const deleteFolder =
        '''
import 'package:webwork/webwork.dart';

void main() {
  print('deleting');
  document.require('$idFolder').delete();
}
''';

    Future<WebworkScriptResult> run(
      WebworkDocument doc, {
      void Function(TomOutputLine line)? onOutput,
    }) => host.run(
      WebworkScriptRun(
        document: doc,
        documentLocator: 'doc.webwork',
        source: WebworkScriptSource(source: deleteFolder),
        profile: ScriptProfile.agent,
        settings: ScriptingPermissionSet.empty,
        onOutput: onOutput,
      ),
    );

    test('WONEQR53-4a: without the late secret the worker and the owner '
        'agree, and the folder goes', () async {
      final doc = sample();
      final result = await run(doc);
      expect(result.ok, isTrue, reason: result.error?.message);
      expect(doc.sections.containsKey(idFolder), isFalse);
    }, timeout: timeout);

    test('WONEQR53-4b: a password section that reaches the folder after the '
        'snapshot is invisible to the worker, so the worker allows the '
        'delete — and the owner refuses it', () async {
      final doc = sample();
      final result = await run(
        doc,
        // Fires on the owner, between the snapshot the worker holds and the
        // delete it is about to send.
        onOutput: (_) => doc.createSection(
          id: idLate,
          type: WebworkSectionType.password,
          headline: 'Arrived late',
          content: const {'UserName': 'alexis', 'Password': 'hunter2'},
          parentId: idFolder,
        ),
      );
      expect(result.ok, isFalse);
      expect(result.error!.message, contains('not fully visible'));
      expect(result.error!.message, isNot(contains('password')));
      expect(doc.sections.containsKey(idFolder), isTrue);
      expect(doc.sections[idLate]!.content['Password'], 'hunter2');
    }, timeout: timeout);
  });
}
