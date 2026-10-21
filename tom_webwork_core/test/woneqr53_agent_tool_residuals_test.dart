/// woneqr53 — the D35 residuals in core: AI-off documents are not discovered
/// (§3.2, D13 §4 rule 2), `E_SCRIPT_FAILED` names its step (§3.6), the MCP
/// server stamps its own entries (§6.2), the registry is closed by type
/// (§7.1), the preview's dry run (§7.4, D31 §3.2), the `agentTools` master
/// switch and default scope (§10), and the D35-2 audit against the real tree.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../tool/package_seams.dart';

const idRootA = '00000000-0000-4000-8000-0000000053a0';
const idNoteA = '00000000-0000-4000-8000-0000000053a1';
const idScriptA = '00000000-0000-4000-8000-0000000053a2';
const idMadeByScript = '00000000-0000-4000-8000-0000000053a3';
const idRootB = '00000000-0000-4000-8000-0000000053b0';
const idNoteB = '00000000-0000-4000-8000-0000000053b1';

WebworkDocument docA() => WebworkDocument.of(
  rootId: idRootA,
  sections: [
    WebworkSection(
      id: idRootA,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: idNoteA)),
        WebworkChild(ref: WebworkRef(sectionId: idScriptA)),
      ],
    ),
    WebworkSection(
      id: idNoteA,
      headline: 'Shared plans',
      type: WebworkSectionType.text,
    ),
    WebworkSection(
      id: idScriptA,
      headline: 'Tidy',
      type: WebworkSectionType.script,
      content: const {'language': 'dart', 'source': 'void main() {}'},
    ),
  ],
);

WebworkDocument docB() => WebworkDocument.of(
  rootId: idRootB,
  sections: [
    WebworkSection(
      id: idRootB,
      headline: 'Private diary',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: idNoteB))],
    ),
    WebworkSection(
      id: idNoteB,
      headline: 'Secret plans',
      type: WebworkSectionType.text,
    ),
  ],
);

WebworkAgentDocument offer(String locator, WebworkDocument document) =>
    WebworkAgentDocument(
      locator: locator,
      dom: WebworkScopedDom(document, WebworkLocalDomSink(document)),
      document: document,
    );

/// A host that does what [onRun] says and reports [status] with
/// [mutationCount] — the result shapes the D32 host produces, without an
/// interpreter.
class _FakeHost implements WebworkScriptHost {
  _FakeHost({
    this.status = ScriptRunStatus.ok,
    this.mutationCount = 0,
    this.onRun,
  });

  final ScriptRunStatus status;
  final int mutationCount;
  final void Function(WebworkScriptRun run)? onRun;

  @override
  bool get isAvailable => true;

  @override
  Future<WebworkScriptResult> run(WebworkScriptRun run) async {
    onRun?.call(run);
    return WebworkScriptResult(
      record: ScriptRunRecord.fromResolution(
        webworkResolveScriptPermissions(
          profile: run.profile,
          settings: run.settings,
          document: ScriptingPermissionSet.empty,
        ),
        runId: 'fake',
        startedAt: DateTime.now().toUtc(),
        sourceHash: run.source.sourceHash,
        status: status,
        elapsed: Duration.zero,
        sectionId: run.source.sectionId,
        mutationCount: mutationCount,
      ),
      error: status == ScriptRunStatus.ok
          ? null
          : const WebworkScriptError('Bad state: stopped'),
    );
  }

  @override
  Future<WebworkScriptAnalysis> analyze(WebworkScriptSource source) async =>
      WebworkScriptAnalysis.clean;
}

void main() {
  group('WONEQR53-1 AI-off documents are not discovered (§3.2, D13 §4 r2)', () {
    late WebworkDocument a;
    late WebworkDocument b;
    late Set<String> off;
    late WebworkAgentToolContext context;

    setUp(() {
      a = docA();
      b = docB();
      off = {'b.webwork'};
      context = WebworkAgentToolContext(
        documents: [offer('a.webwork', a), offer('b.webwork', b)],
        invocation: webworkAgentInvocation(),
        audit: AgentMemoryAuditLog(),
        // The woneqr51 rule, reused: the shell's D13 §4.2 resolver.
        withholding: WebworkWithholdingResolver(
          WebworkOpenDocuments({'a.webwork': a, 'b.webwork': b}),
          admits: (_, locator) => !off.contains(locator),
        ),
      );
    });

    test('WONEQR53-1a: webwork_list_documents leaves the AI-off document '
        'out — not its title, not its size', () async {
      final listed =
          (await webworkAgentTools.invoke(
                    context,
                    'webwork_list_documents',
                    const {},
                  )
                  as List)
              .cast<Map>();
      expect([for (final d in listed) d['documentLocator']], ['a.webwork']);
      expect(listed.toString(), isNot(contains('Private diary')));
    });

    test('WONEQR53-1b: webwork_find_sections without scope never searches '
        'it', () async {
      final found =
          (await webworkAgentTools.invoke(context, 'webwork_find_sections', {
                    'query': 'plans',
                  })
                  as List)
              .cast<Map>();
      expect([for (final e in found) e['sectionId']], [idNoteA]);
    });

    test('WONEQR53-1c: a scope naming it is E_AI_DISABLED, recorded as '
        'ai-disabled', () async {
      await expectLater(
        () async => webworkAgentTools.invoke(context, 'webwork_find_sections', {
          'query': 'plans',
          'scope': ['a.webwork', 'b.webwork'],
        }),
        throwsA(
          isA<AgentToolException>().having(
            (e) => e.code,
            'code',
            WebworkAgentErrorCodes.aiDisabled,
          ),
        ),
      );
      expect(context.audit.entries.last.denyReason, 'ai-disabled');
    });

    test('WONEQR53-1d: the verdict is asked per call, so an opt-out made '
        'mid-run holds from the next call on — dry-run copies included', () {
      expect(context.reachable, hasLength(1));
      off.clear();
      expect(context.reachable, hasLength(2));
      off.add('a.webwork');
      final copy = context.dryRunCopy();
      expect([for (final d in copy.reachable) d.locator], ['b.webwork']);
    });

    test('WONEQR53-1e: without a withholding resolver nothing is withheld — '
        'a script\'s own corpus', () async {
      final plain = WebworkAgentToolContext(
        documents: [offer('a.webwork', a)],
        invocation: webworkAgentInvocation(),
        audit: AgentMemoryAuditLog(),
      );
      final listed =
          await webworkAgentTools.invoke(
                plain,
                'webwork_list_documents',
                const {},
              )
              as List;
      expect(listed, hasLength(1));
    });
  });

  group('WONEQR53-2 E_SCRIPT_FAILED names the failed step (§3.6)', () {
    WebworkHostedAgentToolContext hosted(WebworkScriptHost host) =>
        WebworkHostedAgentToolContext(
          maxResultTokens: 8000,
          documents: [offer('a.webwork', docA())],
          invocation: webworkAgentInvocationWithScriptExecution(
            residualRiskShown: webworkAgentResidualRiskStatement,
          ),
          audit: AgentMemoryAuditLog(),
          host: host,
        );

    test('WONEQR53-2a: a run that applied two writes failed at step 3, and '
        'the code, the message and the map all say so', () async {
      final context = hosted(
        _FakeHost(status: ScriptRunStatus.failed, mutationCount: 2),
      );
      AgentToolException? refusal;
      try {
        await webworkAgentTools.invoke(context, 'webwork_run_script', {
          'sectionId': idScriptA,
        });
      } on AgentToolException catch (e) {
        refusal = e;
      }
      expect(refusal!.code, WebworkAgentErrorCodes.scriptFailed);
      expect(refusal.step, 3);
      expect(refusal.message, contains('step 3'));
      expect(refusal.toMap()['step'], 3);
      expect(refusal.toString(), contains('(step: 3)'));
    });

    test('WONEQR53-2b: a run that failed before writing failed at step 1, '
        'and the agent sees it on the wire', () async {
      final binding = AgentToolBinding(
        context: hosted(const WebworkUnavailableScriptHost()),
        registry: webworkAgentTools,
      );
      final answer = await binding.dispatch('webwork_run_script', {
        'sectionId': idScriptA,
      });
      expect(answer.isError, isTrue);
      expect((answer.value! as Map)['step'], 1);
      expect((answer.value! as Map)['code'], 'E_SCRIPT_FAILED');
    });

    test('WONEQR53-2c: no other refusal carries a step', () {
      const refusal = AgentToolException(
        AgentToolErrorCode.notFound,
        'No such section.',
      );
      expect(refusal.toMap().containsKey('step'), isFalse);
    });
  });

  group('WONEQR53-5 the MCP server stamps entry: mcp itself (§6.2, §7.2)', () {
    test('WONEQR53-5: one binding, two presentations — each call records '
        'the surface it arrived on, whatever the context says', () async {
      final document = docA();
      final audit = AgentMemoryAuditLog();
      final binding = AgentToolBinding(
        context: WebworkAgentToolContext(
          documents: [offer('a.webwork', document)],
          invocation: webworkAgentInvocation(),
          audit: audit,
        ),
        registry: webworkAgentTools,
      );
      await binding.dispatch('webwork_update_section', {
        'sectionId': idNoteA,
        'headline': 'Native',
      });
      await AgentInProcessMcpServer(
        binding,
        serverName: webworkAgentServerName,
      ).handle({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'tools/call',
        'params': {
          'name': 'webwork_update_section',
          'arguments': {'sectionId': idNoteA, 'headline': 'Over MCP'},
        },
      });
      // A refusal and an unknown tool are calls too (§6.3).
      await AgentInProcessMcpServer(
        binding,
        serverName: webworkAgentServerName,
      ).handle({
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/call',
        'params': {'name': 'webwork_no_such_tool', 'arguments': {}},
      });
      expect(
        [for (final e in audit.entries) e.entry],
        [
          AgentAuditEntryPoint.agent,
          AgentAuditEntryPoint.mcp,
          AgentAuditEntryPoint.mcp,
        ],
      );
      expect(document.sections[idNoteA]!.headline, 'Over MCP');
    });
  });

  group('WONEQR53-6 the binding takes the closed registry (§7.1)', () {
    test('WONEQR53-6a: a registry can only be the closed set or a subset of '
        'it, and its list cannot be extended afterwards', () {
      final subset = webworkAgentTools.where((t) => !t.isWrite);
      expect(subset, isA<AgentToolRegistry<WebworkAgentToolContext>>());
      expect(subset.names, everyElement(isIn(webworkAgentTools.names)));
      expect(
        () => webworkAgentTools.tools.add(webworkAgentTools.tools.first),
        throwsUnsupportedError,
      );
      expect(
        AgentToolBinding(
          context: WebworkAgentToolContext(
            documents: const [],
            invocation: webworkAgentInvocation(),
            audit: AgentMemoryAuditLog(),
          ),
          registry: webworkAgentTools,
        ).registry,
        same(webworkAgentTools),
      );
    });

    test('WONEQR53-6b: the registry is constructed once, in '
        'agent_tool_set.dart, and every other set is derived from it — the '
        'D35-2R seam over the real tree', () {
      expect(
        auditToolRegistryClosure(resolveWebworkRoot(Directory.current.path)),
        isEmpty,
      );
      final source = File(
        'lib/src/agents/agent_tool_set.dart',
      ).readAsStringSync();
      expect(
        RegExp(r'\bAgentToolRegistry\s*(<[^>]*>)?\s*\(').allMatches(source),
        hasLength(1),
        reason: 'one construction: the closed set',
      );
    });
  });

  group(
    'WONEQR53-7 the preview carries the run\'s dry run (§7.4, D31 §3.2)',
    () {
      test('WONEQR53-7a: replayed from where the run started, a section the '
          'run created is followed by its new id', () async {
        final a = docA();
        AgentRunOutcome? preview;
        await AgentRun.execute(
          binding: AgentToolBinding(
            context: WebworkAgentToolContext(
              documents: [offer('a.webwork', a)],
              invocation: webworkAgentInvocation(),
              audit: AgentMemoryAuditLog(),
            ),
            registry: webworkAgentTools,
          ),
          audit: AgentMemoryAuditLog(),
          drive: (binding) async {
            final made = await binding.dispatch('webwork_create_section', {
              'type': 'text',
              'headline': 'New',
              'parentId': idRootA,
            });
            await binding.dispatch('webwork_update_section', {
              'sectionId': (made.value! as Map)['sectionId'],
              'headline': 'Renamed',
            });
            return 'done';
          },
          confirm: (outcome) async {
            preview = outcome;
            return true;
          },
        );
        expect(preview!.dryRun, hasLength(2));
        expect([for (final s in preview!.dryRun) s.ok], [true, true]);
        expect(preview!.dryRunOf(2)!.toolName, 'webwork_update_section');
        expect(
          a.sections.values.where((s) => s.headline == 'Renamed'),
          hasLength(1),
        );
      });

      test(
        'WONEQR53-7b: a call that worked only because a script wrote first '
        'is one the dry run refuses — the script step is not simulated',
        () async {
          final a = docA();
          AgentRunOutcome? preview;
          final outcome = await AgentRun.execute(
            binding: AgentToolBinding(
              context: WebworkHostedAgentToolContext(
                maxResultTokens: 8000,
                documents: [offer('a.webwork', a)],
                invocation: webworkAgentInvocationWithScriptExecution(
                  residualRiskShown: webworkAgentResidualRiskStatement,
                ),
                audit: AgentMemoryAuditLog(),
                host: _FakeHost(
                  onRun: (run) => run.document.createSection(
                    id: idMadeByScript,
                    type: WebworkSectionType.text,
                    headline: 'Made by the script',
                    parentId: idRootA,
                  ),
                ),
              ),
              registry: webworkAgentTools,
            ),
            audit: AgentMemoryAuditLog(),
            drive: (binding) async {
              await binding.dispatch('webwork_get_toc', const {});
              await binding.dispatch('webwork_run_script', {
                'sectionId': idScriptA,
              });
              await binding.dispatch('webwork_update_section', {
                'sectionId': idMadeByScript,
                'headline': 'Edited',
              });
              return 'done';
            },
            confirm: (outcome) async {
              preview = outcome;
              return false;
            },
          );
          expect([for (final s in preview!.steps) s.ok], [true, true, true]);
          final dry = preview!.dryRun;
          expect(dry[0].ok, isTrue);
          expect(dry[1].notSimulated, isTrue);
          expect(dry[2].error!.code, AgentToolErrorCode.notFound);
          expect(outcome.status, AgentRunStatus.rejected);
          expect(
            outcome.dryRun,
            isEmpty,
            reason: 'only the preview carries it',
          );
          expect(a.sections.containsKey(idMadeByScript), isFalse);
        },
      );
    },
  );

  group('WONEQR53-8 agentTools.enabled and agentTools.defaultScope (§10)', () {
    test('WONEQR53-8a: both default on, round-trip, and an untouched group '
        'stays empty', () {
      const defaults = WebworkAgentToolSettings.defaults;
      expect(defaults.enabled, isTrue);
      expect(defaults.defaultScope.allowWrite, isTrue);
      expect(defaults.toMap(), isEmpty);
      const edited = WebworkAgentToolSettings(
        enabled: false,
        defaultScope: WebworkAgentDefaultScope(allowWrite: false),
      );
      expect(edited.toMap(), {
        'enabled': false,
        'defaultScope': {'allowWrite': false},
      });
      expect(WebworkAgentToolSettings.decode(edited.encode()), edited);
    });

    test('WONEQR53-8b: the decoder refuses what is not a setting — consent '
        'in the scope above all', () {
      for (final bad in [
        'enabled: yes please',
        'defaultScope: [1]',
        'defaultScope: {allowWrite: 1}',
        'defaultScope: {allowedTypes: [password]}',
        'defaultScope: {allowScriptExecution: true}',
      ]) {
        expect(
          () => WebworkAgentToolSettings.decode(bad),
          throwsA(isA<WebworkFormatException>()),
          reason: bad,
        );
      }
      expect(
        () => WebworkAgentToolSettings.decode(
          'defaultScope: {allowScriptExecution: true}',
        ),
        throwsA(
          isA<WebworkFormatException>().having(
            (e) => e.message,
            'message',
            contains('per invocation'),
          ),
        ),
      );
    });

    test('WONEQR53-8c: an invocation is minted with the default scope', () {
      const readOnly = WebworkAgentToolSettings(
        defaultScope: WebworkAgentDefaultScope(allowWrite: false),
      );
      expect(
        webworkAgentInvocation(settings: readOnly).scope.allowWrite,
        isFalse,
      );
      expect(
        webworkAgentInvocation(
          settings: readOnly,
          scope: webworkScope(),
        ).scope.allowWrite,
        isTrue,
        reason: 'the action that mints it may still say otherwise',
      );
      expect(
        webworkAgentInvocationWithScriptExecution(
          residualRiskShown: webworkAgentResidualRiskStatement,
          settings: readOnly,
        ).scope.allowWrite,
        isFalse,
      );
      expect(webworkAgentInvocation().scope.allowWrite, isTrue);
    });

    test('WONEQR53-8d: the effective state conjoins the switch, after the '
        'global one and before folder and document', () {
      const ai = WebworkAiSettings();
      const off = WebworkAgentToolSettings(enabled: false);
      expect(
        webworkAiSwitchFor(settings: ai, agentTools: off),
        WebworkAiSwitch.offByAgentTools,
      );
      expect(
        webworkAiSwitchFor(
          settings: const WebworkAiSettings(enabled: false),
          agentTools: off,
        ),
        WebworkAiSwitch.offBySettings,
      );
      expect(
        webworkAiSwitchFor(
          settings: ai,
          agentTools: WebworkAgentToolSettings.defaults,
        ),
        WebworkAiSwitch.on,
      );
      expect(
        webworkAiSwitchFor(settings: ai),
        WebworkAiSwitch.on,
        reason: 'the switch governs the agent surface only',
      );
      expect(
        WebworkAiSwitch.offByAgentTools.reason,
        'Agent tools are switched off in settings.',
      );
    });
  });

  group('WONEQR53-10 the D35-2 audit, against the real tree', () {
    final webworkRoot = resolveWebworkRoot(Directory.current.path);

    test('WONEQR53-10a: the real tree holds — the scripts package renders the '
        'derived set and never names the full registry', () {
      expect(auditScriptToolSet(webworkRoot), isEmpty);
      final bridges = File(
        p.join(webworkRoot, 'tom_webwork_scripts/lib/src/script_bridges.dart'),
      ).readAsStringSync();
      expect(bridges, contains(scriptToolSetSymbol));
    });

    test('WONEQR53-10b: and it would notice — a fixture naming the full '
        'registry is a D35-2 violation', () {
      final workspaceRoot = resolveWorkspaceRoot(webworkRoot);
      final root = Directory(p.join(workspaceRoot, 'ztmp', 'woneqr53', 'tree'));
      if (root.existsSync()) root.deleteSync(recursive: true);
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      final pkg = p.join(root.path, interpreterHostPackage);
      File(p.join(pkg, 'pubspec.yaml'))
        ..createSync(recursive: true)
        ..writeAsStringSync('name: $interpreterHostPackage\n');
      File(p.join(pkg, 'lib', 'bridges.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync(
          'final a = $scriptToolSetSymbol;\nfinal b = $fullToolSetSymbol;\n',
        );
      final violations = auditScriptToolSet(root.path);
      expect(violations, hasLength(1));
      expect(violations.single.seam, 'D35-2');
      expect(violations.single.message, contains('bridges.dart'));
    });
  });
}
