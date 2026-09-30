/// woneprpd139 — the D35 §6.3 audit of a script run, through the real D4rt
/// host.
///
/// An agent's `webwork_run_script` is recorded as the run (section by UUID,
/// digest of the source, never the source), one entry per mutation, and a
/// terminal outcome; a rolled-back run keeps its entries as `rolled-back`. A
/// user's script calling the agents corpus hands its calls' entries back on
/// the result, for the owner's log.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = '00000000-0000-4000-8000-0000000013a0';
const idNote = '00000000-0000-4000-8000-0000000013a1';
const idScript = '00000000-0000-4000-8000-0000000013a2';
const idSecret = '00000000-0000-4000-8000-0000000013a3';

/// A marker inside the script's source, which must never reach the trail.
const sourceMarker = 'SOURCE-MARKER-d139';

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
          WebworkChild(ref: WebworkRef(sectionId: idSecret)),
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
    )
    ..adoptSection(
      WebworkSection(
        id: idSecret,
        headline: 'Bank login',
        type: WebworkSectionType.password,
        content: const {'UserName': 'alexis', 'Password': 'hunter2'},
      ),
    );
  doc.markClean();
  return doc;
}

WebworkHostedAgentToolContext contextFor(
  WebworkDocument doc,
  WebworkD4rtScriptHost host,
  WebworkAuditLog audit,
) => WebworkHostedAgentToolContext(
  maxResultTokens: 180000,
  audit: audit,
  invocation: WebworkAgentInvocation.withScriptExecution(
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

const twoWrites =
    '''
import 'package:webwork/webwork.dart';

void main() {
  // $sourceMarker
  final note = document.require('$idNote');
  note.headline = 'One';
  note.headline = 'Two';
  print('renamed twice');
}
''';

void main() {
  late WebworkD4rtScriptHost host;
  setUp(() => host = WebworkD4rtScriptHost());
  tearDown(() => host.dispose());

  test('WONEPRPD139-S1: a run is the run, one entry per mutation, and the '
      'terminal outcome — by UUID and digest, never source', () async {
    final doc = documentWith(twoWrites);
    final audit = WebworkMemoryAuditLog();
    await webworkAgentTools.invoke(
      contextFor(doc, host, audit),
      'webwork_run_script',
      {'sectionId': idScript},
    );

    final entries = audit.entries;
    expect(
      [for (final e in entries) e.op],
      [
        'webwork_run_script',
        'updateHeadline',
        'updateHeadline',
        'webwork_run_script',
      ],
    );
    final opening = entries.first;
    final terminal = entries.last;
    expect(opening.scriptSectionId, idScript);
    expect(
      opening.scriptSourceSha256,
      sha256.convert(utf8.encode(twoWrites)).toString(),
    );
    expect(opening.outcome, WebworkAuditOutcome.applied);
    expect(entries[1].undoRef, 0);
    expect(entries[2].undoRef, 1);
    expect(entries[1].targetId, idNote);
    expect(terminal.mutationCount, 2);
    expect(terminal.logBytes, utf8.encode('renamed twice').length);
    expect(entries.every((e) => e.documentLocator == 'doc.webwork'), isTrue);

    final trail = jsonEncode([for (final e in entries) e.toMap()]);
    expect(trail, isNot(contains(sourceMarker)));
    expect(
      trail,
      isNot(contains('renamed twice')),
      reason: 'the output is measured, never kept',
    );
    expect(trail, isNot(contains('"Two"')));
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('WONEPRPD139-S2: a run that rolls back keeps its entries, as '
      'rolled-back, and adds no denial', () async {
    final doc = documentWith('''
import 'package:webwork/webwork.dart';

void main() {
  document.require('$idNote').headline = 'Half-done';
  throw StateError('after one write');
}
''');
    final audit = WebworkMemoryAuditLog();
    await expectLater(
      webworkAgentTools.invoke(
        contextFor(doc, host, audit),
        'webwork_run_script',
        {'sectionId': idScript},
      ),
      throwsA(
        isA<WebworkAgentToolException>().having(
          (e) => e.code,
          'code',
          WebworkAgentErrorCode.scriptFailed,
        ),
      ),
    );

    final entries = audit.entries;
    expect(
      [for (final e in entries) e.outcome],
      [
        WebworkAuditOutcome.rolledBack,
        WebworkAuditOutcome.rolledBack,
        WebworkAuditOutcome.rolledBack,
      ],
    );
    expect(entries[1].op, 'updateHeadline');
    expect(entries[1].undoRef, -1, reason: 'nothing is left to undo');
    expect(entries.every((e) => e.allowed), isTrue);
    expect(entries.last.mutationCount, 1);
    expect(doc.sections[idNote]!.headline, 'Note');
  }, timeout: const Timeout(Duration(seconds: 60)));

  test(
    'WONEPRPD139-S3: running a password section is password-excluded',
    () async {
      final doc = documentWith(twoWrites);
      final audit = WebworkMemoryAuditLog();
      await expectLater(
        Future.sync(
          () => webworkAgentTools.invoke(
            contextFor(doc, host, audit),
            'webwork_run_script',
            {'sectionId': idSecret},
          ),
        ),
        throwsA(
          isA<WebworkAgentToolException>().having(
            (e) => e.code,
            'code',
            WebworkAgentErrorCode.notFound,
          ),
        ),
      );
      expect(audit.entries.single.denyReason, webworkAuditPasswordExcluded);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test('WONEPRPD139-S4: a user script\'s agents calls come back on the result, '
      'and are rolled back with a failed run', () async {
    Future<WebworkScriptResult> run(String body) {
      final source =
          '''
import 'package:webwork/webwork.dart';
import 'package:webwork/agents.dart';

void main() {
  $body
}
''';
      return host.run(
        WebworkScriptRun(
          document: documentWith(''),
          source: WebworkScriptSource(source: source),
        ),
      );
    }

    final ok = await run('''
  agents.invoke('webwork_update_section',
      {'sectionId': '$idNote', 'headline': 'Via agents'});
  try {
    agents.invoke('webwork_no_such_tool', {});
  } catch (e) {
    print('refused');
  }
''');
    expect(ok.ok, isTrue, reason: '${ok.error?.message}');
    expect(
      [for (final e in ok.agentAudit) e.op],
      ['updateHeadline', 'webwork_no_such_tool'],
    );
    expect(ok.agentAudit.last.denyReason, 'invalid-argument');

    final failed = await run('''
  agents.invoke('webwork_update_section',
      {'sectionId': '$idNote', 'headline': 'Via agents'});
  throw StateError('then failed');
''');
    expect(failed.ok, isFalse);
    expect(failed.agentAudit.single.outcome, WebworkAuditOutcome.rolledBack);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
