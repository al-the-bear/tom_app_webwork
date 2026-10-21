/// woneprpd139 — the shell's half of the D35 §6 trail: a script's agent tool
/// calls reach the app's log, retention follows the `agentTools` setting, and
/// the §6.3 viewer shows and filters the record.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'woneprpc108_script_controller_test.dart' show FakeScriptHost;

const idRoot = '00000000-0000-4000-8000-0000000013b0';
const idScript = '00000000-0000-4000-8000-0000000013b1';
const idNote = '00000000-0000-4000-8000-0000000013b2';

AgentAuditEntry entry(
  String op, {
  String scope = 'invocation-one',
  String document = 'a.webwork',
  AgentAuditOutcome outcome = AgentAuditOutcome.applied,
  String? denyReason,
}) => AgentAuditEntry(
  op: op,
  targetId: idNote,
  locator: document,
  entry: AgentAuditEntryPoint.agent,
  scopeId: scope,
  allowed: denyReason == null,
  denyReason: denyReason,
  appliedAt: DateTime.now().toUtc(),
  toolName: 'webwork_update_section',
  outcome: outcome,
);

/// A host whose runs report agent tool calls, as a real run's would.
class _AuditingHost extends FakeScriptHost {
  @override
  Future<WebworkScriptResult> run(WebworkScriptRun run) async {
    final base = result(status: ScriptRunStatus.ok);
    return WebworkScriptResult(
      record: base.record,
      agentAudit: [entry('updateHeadline')],
    );
  }
}

WebworkAppState _state({WebworkScriptHost? host, AgentAuditLog? audit}) {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    scripts: WebworkScriptController(host: host),
    audit: audit,
  );
}

void main() {
  test(
    'WONEPRPD139-U1: a script\'s agent tool calls reach the app\'s log',
    () async {
      final state = _state(host: _AuditingHost());
      addTearDown(state.dispose);
      final document = WebworkDocument.of(
        rootId: idRoot,
        sections: [
          WebworkSection(
            id: idRoot,
            headline: 'Root',
            type: WebworkSectionType.container,
            children: const [WebworkChild(ref: WebworkRef.section(idScript))],
          ),
          WebworkSection(
            id: idScript,
            headline: 'Tidy',
            type: WebworkSectionType.script,
            content: const {'language': 'dart', 'source': 'void main() {}'},
          ),
        ],
      );

      await state.scripts.run(
        document: document,
        locator: 'a.webwork',
        section: document.sections[idScript]!,
      );
      expect([for (final e in state.audit.entries) e.op], ['updateHeadline']);
      expect(
        state.audit.entries.single.opId,
        1,
        reason: 'renumbered into the app\'s log',
      );
    },
  );

  test('WONEPRPD139-U2: retention follows the agentTools setting', () {
    final state = _state();
    addTearDown(state.dispose);
    expect(
      state.audit.retention,
      WebworkAgentToolSettings.defaultAuditRetention,
    );

    state.ai.adoptAgentToolSettings(
      const WebworkAgentToolSettings(auditRetention: Duration(days: 7)),
    );
    expect(state.audit.retention, const Duration(days: 7));
  });

  group('WONEPRPD139 the viewer (§6.3)', () {
    Future<AgentMemoryAuditLog> show(WidgetTester tester) async {
      final audit = AgentMemoryAuditLog()
        ..append([
          entry('updateHeadline'),
          entry(
            'webwork_get_section',
            outcome: AgentAuditOutcome.denied,
            denyReason: webworkAuditPasswordExcluded,
          ),
        ])
        ..append([
          entry(
            'deleteSection',
            scope: 'invocation-two',
            document: 'b.webwork',
          ),
        ]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: WebworkAuditViewer(audit: audit)),
        ),
      );
      await tester.pumpAndSettle();
      return audit;
    }

    Future<void> pick(WidgetTester tester, String filter, String item) async {
      await tester.tap(find.byKey(Key('webwork-audit-filter-$filter')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(item).last);
      await tester.pumpAndSettle();
    }

    testWidgets('WONEPRPD139-U3: lists every entry, newest first, with the '
        'true reason', (tester) async {
      await show(tester);
      for (final id in [1, 2, 3]) {
        expect(find.byKey(Key('webwork-audit-entry-$id')), findsOneWidget);
      }
      expect(
        tester.getTopLeft(find.byKey(const Key('webwork-audit-entry-3'))).dy,
        lessThan(
          tester.getTopLeft(find.byKey(const Key('webwork-audit-entry-1'))).dy,
        ),
      );
      expect(find.textContaining(webworkAuditPasswordExcluded), findsOneWidget);
    });

    testWidgets('WONEPRPD139-U4: filters by invocation, document and outcome', (
      tester,
    ) async {
      await show(tester);

      await pick(tester, 'invocation', 'Invocation: invocation-one');
      expect(
        find.byKey(const Key('webwork-audit-entry-3')),
        findsNothing,
        reason: 'the first invocation listed is invocation-one',
      );

      await pick(tester, 'invocation', 'Invocation: all');
      await pick(tester, 'document', 'Document: b.webwork');
      expect(find.byKey(const Key('webwork-audit-entry-3')), findsOneWidget);
      expect(find.byKey(const Key('webwork-audit-entry-1')), findsNothing);

      await pick(tester, 'document', 'Document: all');
      await pick(tester, 'outcome', 'Outcome: denied');
      expect(find.byKey(const Key('webwork-audit-entry-2')), findsOneWidget);
      expect(find.byKey(const Key('webwork-audit-entry-1')), findsNothing);
      expect(find.byKey(const Key('webwork-audit-entry-3')), findsNothing);
    });

    testWidgets('WONEPRPD139-U5: a call made while it is open appears', (
      tester,
    ) async {
      final audit = await show(tester);
      audit.append([entry('updateContent')]);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-audit-entry-4')), findsOneWidget);
    });
  });

  testWidgets(
    'WONEPRPD139-U6: the Agent tools section opens the viewer and edits '
    'retention',
    (tester) async {
      final state = _state(host: FakeScriptHost());
      addTearDown(state.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: WebworkAppScope(
            state: state,
            child: const Scaffold(
              body: SingleChildScrollView(
                child: WebworkAgentToolsSettingsSection(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('webwork-agent-audit-retention')),
        '30',
      );
      await tester.tap(find.byKey(const Key('webwork-agent-budgets-apply')));
      await tester.pumpAndSettle();
      expect(state.audit.retention, const Duration(days: 30));

      await tester.tap(find.byKey(const Key('webwork-agent-audit-open')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-audit-viewer')), findsOneWidget);
      expect(find.byKey(const Key('webwork-audit-empty')), findsOneWidget);
    },
  );
}
