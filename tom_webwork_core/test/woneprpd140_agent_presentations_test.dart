/// woneprpd140 — D35 §7: one registry, two agent presentations (native tool
/// declarations and an in-process MCP server), no transport, and the §7.4
/// atomic multi-call run with preview, accept, reject and dry run.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_core_llm/tom_core_llm.dart';

const idRoot = '00000000-0000-4000-8000-0000000014a0';
const idNote = '00000000-0000-4000-8000-0000000014a1';
const idSecret = '00000000-0000-4000-8000-0000000014a2';
const idRootB = '00000000-0000-4000-8000-0000000014b0';
const idNoteB = '00000000-0000-4000-8000-0000000014b1';
const idNever = '00000000-0000-4000-8000-0000000014af';

WebworkDocument docA() => WebworkDocument(rootId: idRoot)
  ..attachSection(
    WebworkSection(
      id: idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef.section(idNote)),
        WebworkChild(ref: WebworkRef.section(idSecret)),
      ],
    ),
  )
  ..attachSection(
    WebworkSection(
      id: idNote,
      headline: 'Release notes',
      type: WebworkSectionType.text,
    ),
  )
  ..attachSection(
    WebworkSection(
      id: idSecret,
      headline: 'Bank login',
      type: WebworkSectionType.password,
      content: {'UserName': 'alexis', 'Password': 'hunter2'},
    ),
  );

WebworkDocument docB() => WebworkDocument(rootId: idRootB)
  ..attachSection(
    WebworkSection(
      id: idRootB,
      headline: 'Journal',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef.section(idNoteB))],
    ),
  )
  ..attachSection(
    WebworkSection(
      id: idNoteB,
      headline: 'Monday',
      type: WebworkSectionType.text,
    ),
  );

WebworkAgentDocument offer(String locator, WebworkDocument document) =>
    WebworkAgentDocument(
      locator: locator,
      dom: WebworkScopedDom(document, WebworkLocalDomSink(document)),
      document: document,
    );

/// The D13 §4.2 withholding resolver over [open], refusing the locators in
/// [off] — what the shell builds from its AI switches.
WebworkWithholdingResolver aiOff(
  Map<String, WebworkDocument> open,
  Set<String> off,
) => WebworkWithholdingResolver(
  WebworkOpenDocuments(open),
  admits: (_, locator) => !off.contains(locator),
);

AgentToolBinding<WebworkAgentToolContext> bind(
  List<WebworkAgentDocument> documents, {
  AgentToolRegistry<WebworkAgentToolContext>? registry,
  AgentAuditLog? audit,
  WebworkWithholdingResolver? withholding,
}) => AgentToolBinding(
  registry: registry ?? webworkAgentTools,
  context: WebworkAgentToolContext(
    documents: documents,
    invocation: webworkAgentInvocation(),
    audit: audit ?? AgentMemoryAuditLog(),
    withholding: withholding,
  ),
);

/// A model that makes these calls, in order, then answers [answer].
Future<String> Function(AgentToolBinding<WebworkAgentToolContext>) script(
  List<(String, Map<String, Object?>)> calls, {
  String answer = 'done',
}) => (binding) async {
  for (final (name, input) in calls) {
    await binding.dispatch(name, input);
  }
  return answer;
};

void main() {
  group('WONEPRPD140 one registry, two presentations (§7.1)', () {
    List<String> mcpNames(Map<String, Object?>? answer) => [
      for (final tool
          in ((answer!['result']! as Map)['tools']! as List).cast<Map>())
        tool['name']! as String,
    ];

    Future<Map<String, Object?>?> list(
      AgentToolBinding<WebworkAgentToolContext> binding,
    ) => AgentInProcessMcpServer(
      binding,
      serverName: webworkAgentServerName,
    ).handle({'jsonrpc': '2.0', 'id': 1, 'method': 'tools/list'});

    test(
      'WONEPRPD140-1: both render the ten registry tools, and nothing else',
      () async {
        final binding = bind([offer('a.webwork', docA())]);
        final native = [
          for (final d in binding.nativeDeclarations()) d['name']! as String,
        ];
        expect(native, webworkAgentTools.names);
        expect(native, hasLength(10));
        expect(mcpNames(await list(binding)), webworkAgentTools.names);
      },
    );

    test('WONEPRPD140-2: a tool taken out of the registry leaves both, '
        'because neither holds a list of its own', () async {
      // The registry is closed (woneqr53): no fixture can add a tool, so the
      // generation is shown by the one derivation there is — removal.
      final registry = webworkAgentTools.where(
        (tool) => tool.name != 'webwork_get_toc',
      );
      final binding = bind([offer('a.webwork', docA())], registry: registry);

      expect([
        for (final d in binding.nativeDeclarations()) d['name'],
      ], isNot(contains('webwork_get_toc')));
      expect(mcpNames(await list(binding)), registry.names);
      final called =
          await AgentInProcessMcpServer(
            binding,
            serverName: webworkAgentServerName,
          ).handle({
            'jsonrpc': '2.0',
            'id': 2,
            'method': 'tools/call',
            'params': {'name': 'webwork_get_toc', 'arguments': {}},
          });
      final result = called!['result']! as Map;
      expect(result['isError'], isTrue);
      expect(
        ((result['content'] as List).single as Map)['text'],
        contains('E_INVALID_ARGUMENT'),
      );
    });

    test('WONEPRPD140-3: the transformation is total and mechanical — every '
        'entry\'s schema round-trips unchanged into both', () async {
      final binding = bind([offer('a.webwork', docA())]);
      final mcp = ((await list(binding))!['result']! as Map)['tools'] as List;
      final native = binding.nativeDeclarations();
      for (var i = 0; i < webworkAgentTools.tools.length; i++) {
        final tool = webworkAgentTools.tools[i];
        final schema = tool.arguments.toJsonSchema();
        expect(native[i]['input_schema'], schema, reason: tool.name);
        expect((mcp[i] as Map)['inputSchema'], schema, reason: tool.name);
        expect(native[i]['description'], tool.summary);
        expect((mcp[i] as Map)['description'], tool.summary);
      }
    });
  });

  group('WONEPRPD140 the in-process MCP server (§7.2)', () {
    test('WONEPRPD140-4: initialize, ping, notifications, errors', () async {
      final server = AgentInProcessMcpServer(
        bind([offer('a', docA())]),
        serverName: webworkAgentServerName,
      );
      final init = await server.handle({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': {'protocolVersion': '2025-06-18'},
      });
      expect(
        (init!['result']! as Map)['protocolVersion'],
        AgentInProcessMcpServer.protocolVersion,
      );
      expect(
        await server.handle({
          'jsonrpc': '2.0',
          'method': 'notifications/initialized',
        }),
        isNull,
      );
      expect(
        (await server.handle({
          'jsonrpc': '2.0',
          'id': 2,
          'method': 'ping',
        }))!['result'],
        isEmpty,
      );
      final unknown = await server.handle({
        'jsonrpc': '2.0',
        'id': 3,
        'method': 'resources/list',
      });
      expect((unknown!['error']! as Map)['code'], -32601);
      final bad = await server.handle({
        'jsonrpc': '2.0',
        'id': 4,
        'method': 'tools/call',
        'params': {'arguments': {}},
      });
      expect((bad!['error']! as Map)['code'], -32602);
    });

    test('WONEPRPD140-5: tools/call runs the registry tool, a refusal is an '
        'isError result, and the call is audited as mcp', () async {
      final document = docA();
      final audit = AgentMemoryAuditLog();
      final server = AgentInProcessMcpServer(
        bind([offer('a.webwork', document)], audit: audit),
        serverName: webworkAgentServerName,
      );
      final ok = await server.handle({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'tools/call',
        'params': {
          'name': 'webwork_update_section',
          'arguments': {'sectionId': idNote, 'headline': 'Via MCP'},
        },
      });
      expect((ok!['result']! as Map)['isError'], isFalse);
      expect(document.sections[idNote]!.headline, 'Via MCP');

      final hidden = await server.handle({
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/call',
        'params': {
          'name': 'webwork_get_section',
          'arguments': {'sectionId': idSecret},
        },
      });
      final result = hidden!['result']! as Map;
      expect(result['isError'], isTrue);
      final text =
          ((result['content'] as List).single as Map)['text'] as String;
      expect(text, contains('E_NOT_FOUND'));
      expect(text, isNot(contains('password')));

      expect(
        audit.entries.every((e) => e.entry == AgentAuditEntryPoint.mcp),
        isTrue,
      );
      expect(audit.entries.last.denyReason, webworkAuditPasswordExcluded);
    });

    test('WONEPRPD140-6: STATIC — nothing on the agent surface can open a '
        'socket', () {
      final files = [
        ...Directory(
          'lib/src/agents',
        ).listSync().whereType<File>().where((f) => f.path.endsWith('.dart')),
        File('lib/src/ai/ai_provider.dart'),
      ];
      expect(files.length, greaterThan(4), reason: 'the scan found files');
      for (final file in files) {
        final source = file.readAsStringSync();
        for (final banned in [
          "'dart:io'",
          'ServerSocket',
          'RawSocket',
          'HttpServer',
          'RawDatagramSocket',
          'Socket.connect',
        ]) {
          expect(
            source,
            isNot(contains(banned)),
            reason: '${file.path} names $banned',
          );
        }
      }
    });
  });

  group('WONEPRPD140 the multi-call run (§7.4)', () {
    test('WONEPRPD140-7: an accepted run keeps its writes as one undo entry '
        'per document written', () async {
      final a = docA();
      final b = docB();
      final undoA = WebworkUndoStack(a);
      final undoB = WebworkUndoStack(b);
      final audit = AgentMemoryAuditLog();
      final binding = bind([offer('a.webwork', a), offer('b.webwork', b)]);

      final outcome = await AgentRun.execute(
        binding: binding,
        audit: audit,
        drive: script([
          (
            'webwork_update_section',
            {
              'documentLocator': 'a.webwork',
              'sectionId': idNote,
              'headline': 'A1',
              'content': {'blocks': []},
            },
          ),
          (
            'webwork_update_section',
            {
              'documentLocator': 'b.webwork',
              'sectionId': idNoteB,
              'headline': 'B1',
            },
          ),
        ]),
        confirm: (preview) async {
          // The preview is the real state, visible while the user decides.
          expect(a.sections[idNote]!.headline, 'A1');
          expect(preview.steps, hasLength(2));
          return true;
        },
      );

      expect(outcome.status, AgentRunStatus.accepted);
      expect(outcome.answer, 'done');
      expect(a.sections[idNote]!.headline, 'A1');
      expect(b.sections[idNoteB]!.headline, 'B1');
      expect(undoA.undoCount, 1);
      expect(undoB.undoCount, 1);
      await undoA.undo();
      expect(
        a.sections[idNote]!.headline,
        'Release notes',
        reason: 'one undo reverses the whole run in that document',
      );
      expect(undoA.canUndo, isFalse);
      expect(audit.entries, hasLength(3));
      expect(
        audit.entries.every((e) => e.outcome == AgentAuditOutcome.applied),
        isTrue,
      );
    });

    test('WONEPRPD140-8: a refused call rolls the whole run back, across '
        'documents, and names its 1-based step', () async {
      final a = docA();
      final b = docB();
      final undoA = WebworkUndoStack(a);
      final audit = AgentMemoryAuditLog();
      final binding = bind([offer('a.webwork', a), offer('b.webwork', b)]);
      var asked = false;

      final outcome = await AgentRun.execute(
        binding: binding,
        audit: audit,
        drive: script([
          (
            'webwork_update_section',
            {
              'documentLocator': 'b.webwork',
              'sectionId': idNoteB,
              'headline': 'B1',
            },
          ),
          (
            'webwork_delete_section',
            {'documentLocator': 'a.webwork', 'sectionId': idNever},
          ),
          (
            'webwork_update_section',
            {
              'documentLocator': 'a.webwork',
              'sectionId': idNote,
              'headline': 'after the failure',
            },
          ),
        ]),
        confirm: (_) async => asked = true,
      );

      expect(outcome.status, AgentRunStatus.rolledBack);
      expect(outcome.failedStep, 2);
      expect(asked, isFalse, reason: 'a failed run is never offered');
      expect(b.sections[idNoteB]!.headline, 'Monday');
      expect(
        a.sections[idNote]!.headline,
        'Release notes',
        reason: 'the call after the failure was refused, not performed',
      );
      expect(
        outcome.steps[2].error!.code,
        AgentToolErrorCode.transactionFailed,
      );
      expect(undoA.canUndo, isFalse);
      // The record of the attempt is kept, as rolled back.
      expect(audit.entries.first.op, 'updateHeadline');
      expect(audit.entries.first.outcome, AgentAuditOutcome.rolledBack);
      expect(audit.entries, hasLength(3));
    });

    test(
      'WONEPRPD140-9: rejecting the preview is the compound rollback',
      () async {
        final a = docA();
        final undoA = WebworkUndoStack(a);
        final audit = AgentMemoryAuditLog();
        final outcome = await AgentRun.execute(
          binding: bind([offer('a.webwork', a)]),
          audit: audit,
          drive: script([
            (
              'webwork_create_section',
              {'type': 'text', 'headline': 'Draft', 'parentId': idRoot},
            ),
          ]),
          confirm: (_) async => false,
        );
        expect(outcome.status, AgentRunStatus.rejected);
        expect(a.sections, hasLength(3));
        expect(a.sections[idRoot]!.children, hasLength(2));
        expect(undoA.canUndo, isFalse);
        expect(
          audit.entries.where((e) => e.op == 'createSection').single.outcome,
          AgentAuditOutcome.rolledBack,
        );
      },
    );

    test(
      'WONEPRPD140-10: a model that cannot be reached rolls back too',
      () async {
        final a = docA();
        final outcome = await AgentRun.execute(
          binding: bind([offer('a.webwork', a)]),
          audit: AgentMemoryAuditLog(),
          drive: (binding) async {
            await binding.dispatch('webwork_update_section', {
              'sectionId': idNote,
              'headline': 'Half',
            });
            throw const LlmTransportException(
              LlmErrorKind.timeout,
              'The model stopped answering.',
              transportId: 'fixture',
            );
          },
        );
        expect(outcome.status, AgentRunStatus.rolledBack);
        expect(outcome.failedStep, isNull);
        expect(outcome.error, isA<LlmTransportException>());
        expect(a.sections[idNote]!.headline, 'Release notes');
      },
    );

    test('WONEPRPD140-11: the run commits its audit from a staging log', () {
      final audit = AgentMemoryAuditLog();
      expect(
        () => AgentRun.execute(
          binding: bind([offer('a.webwork', docA())], audit: audit),
          audit: audit,
          drive: script(const []),
        ),
        throwsArgumentError,
      );
    });

    test('WONEPRPD140-12: the dry run says what each step would do, on '
        'copies, without writing or running code', () async {
      final a = docA();
      final binding = bind([offer('a.webwork', a)]);
      final report = await AgentRun.dryRun(binding, [
        (
          name: 'webwork_update_section',
          arguments: {'sectionId': idNote, 'headline': 'Planned'},
        ),
        (name: 'webwork_get_section', arguments: {'sectionId': idSecret}),
        (name: 'webwork_run_script', arguments: {'sectionId': idNote}),
      ]);
      expect([for (final s in report) s.ok], [true, false, false]);
      expect(report[1].error!.code, AgentToolErrorCode.notFound);
      expect(report[2].notSimulated, isTrue);
      expect(a.sections[idNote]!.headline, 'Release notes');
      expect(
        binding.context.audit.entries,
        isEmpty,
        reason: 'a simulation on copies is not an access to the document',
      );
    });
  });

  group('WONEPRPD140 gates and bounds', () {
    test(
      'WONEPRPD140-13: a document with AI off is refused, and says so',
      () async {
        final a = docA();
        final binding = bind([
          offer('a.webwork', a),
        ], withholding: aiOff({'a.webwork': a}, {'a.webwork'}));
        final answer = await binding.dispatch('webwork_get_section', {
          'sectionId': idNote,
        });
        expect(answer.isError, isTrue);
        expect(answer.toText(), contains('E_AI_DISABLED'));
        expect(binding.context.audit.entries.single.denyReason, 'ai-disabled');
      },
    );

    test('WONEPRPD140-14: a run\'s result is bounded to the provider budget, '
        'with the elision stated', () {
      final bounded = webworkBoundScriptResult('short', [
        for (var i = 0; i < 100; i++) 'line $i ${'x' * 20}',
      ], maxTokens: 50);
      expect(bounded['returnValue'], 'short');
      final log = bounded['log']! as List;
      expect(log.length, lessThan(100));
      expect(bounded['logElided'], 100 - log.length);

      final huge = webworkBoundScriptResult(
        'y' * 1000,
        const [],
        maxTokens: 10,
      );
      expect(huge.containsKey('returnValue'), isFalse);
      expect(huge['returnValueElided'], isTrue);
      expect(
        webworkBoundScriptResult(1, const [
          'a',
        ], maxTokens: 100).containsKey('logElided'),
        isFalse,
      );
    });
  });
}
