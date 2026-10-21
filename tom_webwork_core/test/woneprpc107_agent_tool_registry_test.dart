/// woneprpc107 — the D35 §3 tool registry, and the recursion guard derived
/// from it.
///
/// The item's premise was that `agentsApi` "gates nothing", and the reason it
/// gated nothing turned out to be one level down: **there was no registry for
/// it to gate**. `registerWebworkScriptBridges` said so in a comment and passed
/// `false` for the flag. So this file pins the thing the flag now switches.
///
/// Two claims are worth stating before the tests, because they are what the
/// design rests on:
///
/// 1. **The recursion guard is derived, not listed.** D35 §2 forbids a script
///    from reaching the execution half of the tool surface. That is expressed
///    once, as `needsExecution` on a tool, and consumed once, as the
///    filter that builds the script presentation. An eleventh tool that runs a
///    program is excluded from scripts by the declaration §5 already requires
///    it to carry — not by somebody remembering.
/// 2. **A tool is not a second write path.** Every write goes through the DOM
///    (seam S8), which in a worker isolate is the only route that reaches the
///    owner at all: a tool that touched the model would change a replica and
///    nothing else.
library;

import 'dart:async';

import 'package:test/test.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = '00000000-0000-4000-8000-0000000c1071';
const idNote = '00000000-0000-4000-8000-0000000c1072';
const idChild = '00000000-0000-4000-8000-0000000c1073';
const idSecret = '00000000-0000-4000-8000-0000000c1074';

WebworkDocument sampleDoc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(
    WebworkSection(
      id: idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: [
        WebworkChild(ref: WebworkRef(sectionId: idNote)),
        WebworkChild(ref: WebworkRef(sectionId: idSecret)),
      ],
    ),
  );
  doc.attachSection(
    WebworkSection(
      id: idNote,
      headline: 'Chapter One',
      type: WebworkSectionType.text,
      categories: ['handbook'],
      content: {
        'blocks': [
          {
            'type': 'paragraph',
            'id': 'p1',
            'data': {
              'delta': [
                {'insert': 'The quick brown fox.'},
              ],
            },
          },
        ],
      },
      children: [WebworkChild(ref: WebworkRef(sectionId: idChild))],
    ),
  );
  doc.attachSection(
    WebworkSection(
      id: idChild,
      headline: 'A Sub-Chapter',
      type: WebworkSectionType.text,
    ),
  );
  doc.attachSection(
    WebworkSection(
      id: idSecret,
      headline: 'Bank login',
      type: WebworkSectionType.password,
      content: {'UserName': 'alexis', 'Password': 'hunter2'},
    ),
  );
  doc.markClean();
  return doc;
}

({
  WebworkAgentToolContext context,
  WebworkDocument document,
  WebworkLocalDomSink sink,
})
harness({bool readOnly = false, bool allowScriptExecution = false}) {
  final document = sampleDoc();
  final sink = WebworkLocalDomSink(document);
  return (
    context: WebworkAgentToolContext(
      audit: AgentMemoryAuditLog(),
      documents: [
        WebworkAgentDocument(
          locator: 'handbook.webwork',
          dom: WebworkScopedDom(document, sink),
          document: document,
        ),
      ],
      invocation: allowScriptExecution
          ? webworkAgentInvocationWithScriptExecution(
              residualRiskShown: webworkAgentResidualRiskStatement,
              scope: webworkScope(allowWrite: !readOnly),
            )
          : webworkAgentInvocation(scope: webworkScope(allowWrite: !readOnly)),
    ),
    document: document,
    sink: sink,
  );
}

Object? call(
  WebworkAgentToolContext context,
  String name, [
  Map<String, Object?> arguments = const {},
]) => webworkAgentTools.require(name).call(context, arguments);

AgentToolException refusal(void Function() body) {
  try {
    body();
  } on AgentToolException catch (e) {
    return e;
  }
  fail('expected a AgentToolException');
}

void main() {
  // ───────────────────────────────────────────────────────────────────────
  group('R1 the registry is closed, and the script set is derived from it', () {
    test('WONEPRPC107-1: the ten tools of D35 §3.2 and §3.3 [0922]', () {
      // Written out rather than counted: a totality check against the list
      // under test would be vacuous, and the point of a *closed* registry is
      // that the names are the contract.
      expect(webworkAgentTools.names, [
        'webwork_list_documents',
        'webwork_get_section',
        'webwork_find_sections',
        'webwork_get_toc',
        'webwork_create_section',
        'webwork_update_section',
        'webwork_move_section',
        'webwork_delete_section',
        'webwork_create_script_section',
        'webwork_run_script',
      ]);
      expect(
        webworkAgentTools.tools.where((t) => t.isWrite).length,
        6,
        reason: 'four read, six write',
      );
      for (final tool in webworkAgentTools.tools) {
        expect(
          tool.name,
          startsWith('webwork_'),
          reason: '§3.1 — stable, snake_case, webwork_-prefixed',
        );
        expect(tool.summary, isNotEmpty);
        expect(tool.result, isNotEmpty);
      }
    });

    test('WONEPRPC107-2: the script presentation is the registry minus what '
        'runs a program [0922]', () {
      // The recursion guard, read back. This is the whole of D35 §2 reason 2:
      // an agent calls a tool; a tool may run a script; a script calls no
      // tool that runs a script.
      expect(
        webworkScriptAgentTools.names,
        webworkAgentTools.names.toList()..remove('webwork_run_script'),
      );
      expect(webworkScriptAgentTools['webwork_run_script'], isNull);

      // Derived rather than listed — so the exclusion follows the declaration
      // and not a second list somebody has to maintain.
      expect(webworkScriptAgentTools.names, [
        for (final tool in webworkAgentTools.tools)
          if (!tool.needsExecution) tool.name,
      ]);
      expect(
        webworkAgentTools.tools
            .where((t) => t.needsExecution)
            .map((t) => t.name),
        ['webwork_run_script'],
        reason:
            'exactly one tool declares it today; the filter is what '
            'makes an eleventh one free',
      );
    });

    test('WONEPRPC107-3: every tool a script may call answers synchronously '
        '[0922]', () {
      // `D4rt.execute` is synchronous and there is no synchronous
      // cross-isolate call, so a bridge cannot await. That is a real constraint
      // on the script presentation rather than a style choice, and it is
      // checked here — in the package that owns the declarations — rather than
      // asserted in a comment where the bridge is written.
      final h = harness();
      for (final tool in webworkScriptAgentTools.tools) {
        final out = switch (tool.name) {
          'webwork_list_documents' => tool.call(h.context, const {}),
          'webwork_get_section' => tool.call(h.context, const {
            'sectionId': idNote,
          }),
          'webwork_find_sections' => tool.call(h.context, const {
            'query': 'fox',
          }),
          'webwork_get_toc' => tool.call(h.context, const {}),
          'webwork_create_section' => tool.call(h.context, const {
            'type': 'text',
            'headline': 'New',
          }),
          'webwork_update_section' => tool.call(h.context, const {
            'sectionId': idNote,
            'headline': 'Renamed',
          }),
          'webwork_move_section' => tool.call(h.context, const {
            'sectionId': idChild,
            'fromParentId': idNote,
            'toParentId': idRoot,
            'toIndex': 0,
          }),
          'webwork_delete_section' => tool.call(h.context, const {
            'sectionId': idChild,
          }),
          'webwork_create_script_section' => tool.call(h.context, const {
            'headline': 'S',
            'source': 'void main() {}',
          }),
          _ => fail('unhandled tool ${tool.name}'),
        };
        expect(
          out,
          isNot(isA<Future>()),
          reason: '${tool.name} returned a Future',
        );
      }
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R2 arguments are validated before anything is touched', () {
    test(
      'WONEPRPC107-4: an unknown argument is refused, not ignored [0922]',
      () {
        final h = harness();
        final e = refusal(
          () => call(h.context, 'webwork_get_section', {'sectionID': idNote}),
        );
        expect(e.code, AgentToolErrorCode.invalidArgument);
        expect(
          e.argument,
          'sectionID',
          reason:
              'a dropped argument is the failure this prevents: the caller '
              'would otherwise get a tool that ran against something else',
        );
        expect(h.sink.mutationCount, 0);
      },
    );

    test('WONEPRPC107-5: missing, mistyped and non-permitted values [0922]', () {
      final h = harness();

      expect(
        refusal(() => call(h.context, 'webwork_get_section')).argument,
        'sectionId',
      );
      expect(
        refusal(
          () => call(h.context, 'webwork_get_section', {'sectionId': 7}),
        ).message,
        contains('must be a string'),
      );

      // §3.3 — "unknown or non-permitted type". A password section is
      // structurally absent from the surface (§4), so a tool that could create
      // one would mint an object the same surface then refuses to show.
      final e = refusal(
        () => call(h.context, 'webwork_create_section', {
          'type': 'password',
          'headline': 'x',
        }),
      );
      expect(e.code, AgentToolErrorCode.invalidArgument);
      expect(e.argument, 'type');
      expect(webworkAgentCreatableTypes, isNot(contains('password')));
      expect(webworkAgentCreatableTypes, hasLength(8));
      expect(
        h.sink.mutationCount,
        0,
        reason: '§3.1 step 1 — validated before any document access',
      );
    });

    test(
      'WONEPRPC107-6: absence has one message, whatever caused it [0922]',
      () {
        // §4.3 — the surface must not be an existence oracle. The proxy that
        // makes sections *absent* is a later item; what is fixed now is that
        // every absence already answers alike, so the proxy has nothing to add.
        final h = harness();
        final unknown = refusal(
          () => call(h.context, 'webwork_get_section', {
            'sectionId': '00000000-0000-4000-8000-00000000dead',
          }),
        );
        final wrongParent = refusal(
          () => call(h.context, 'webwork_move_section', {
            'sectionId': idChild,
            'fromParentId': '00000000-0000-4000-8000-00000000dead',
            'toParentId': idRoot,
            'toIndex': 0,
          }),
        );
        final notASlot = refusal(
          () => call(h.context, 'webwork_move_section', {
            'sectionId': idSecret,
            'fromParentId': idNote,
            'toParentId': idRoot,
            'toIndex': 0,
          }),
        );
        for (final e in [unknown, wrongParent, notASlot]) {
          expect(e.code, AgentToolErrorCode.notFound);
          expect(e.message, 'No such section.');
        }
      },
    );
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R3 the read tools reuse the walks that already exist', () {
    test('WONEPRPC107-7: list_documents, and a password section is absent '
        '[0930]', () {
      final h = harness();
      // Four sections, one of them a password section, which the D35 §4
      // proxy does not carry — so it is not counted either.
      expect(call(h.context, 'webwork_list_documents'), [
        {
          'documentLocator': 'handbook.webwork',
          'title': 'Handbook',
          'sectionCount': 3,
          'writable': true,
        },
      ]);

      // Not a fragment with an empty body: absent, and answered exactly as an
      // id that was never allocated (§4.3).
      final secret = refusal(
        () => call(h.context, 'webwork_get_section', {'sectionId': idSecret}),
      );
      expect(secret.code, AgentToolErrorCode.notFound);
      expect(secret.message, 'No such section.');

      final note =
          call(h.context, 'webwork_get_section', {
                'sectionId': idNote,
                'includeChildren': false,
              })!
              as Map;
      expect(note.containsKey('children'), isFalse);
      expect(
        (call(h.context, 'webwork_get_section', {'sectionId': idNote})!
            as Map)['children'],
        hasLength(1),
      );
    });

    test('WONEPRPC107-8: find_sections is the D2 §5 index, not a new one '
        '[0922]', () {
      final h = harness();
      final hits =
          call(h.context, 'webwork_find_sections', {'query': 'quick fox'})!
              as List;
      expect(hits, hasLength(1));
      expect((hits.single as Map)['sectionId'], idNote);
      expect((hits.single as Map)['documentLocator'], 'handbook.webwork');

      expect(
        call(h.context, 'webwork_find_sections', {
          'query': 'chapter',
          'type': 'text',
        }),
        hasLength(2),
      );
      expect(
        call(h.context, 'webwork_find_sections', {
          'query': 'chapter',
          'type': 'text',
          'limit': 1,
        }),
        hasLength(1),
      );
      // Two, not one: `category` matches the **effective** set, and the
      // sub-chapter inherits `handbook` from its parent (D2 §3.2). A tool that
      // had filtered on the verbatim list would have answered one, and the
      // difference is exactly the inheritance the index exists to resolve.
      expect(
        call(h.context, 'webwork_find_sections', {
          'query': 'chapter',
          'category': 'handbook',
        }),
        hasLength(2),
      );
      expect(
        [
          for (final hit
              in call(h.context, 'webwork_find_sections', {
                    'query': 'sub-chapter',
                  })!
                  as List)
            (hit as Map)['categories'],
        ],
        [<String>[]],
        reason:
            'and the verbatim list is reported verbatim — the child '
            'declares none',
      );

      expect(
        refusal(
          () => call(h.context, 'webwork_find_sections', {
            'query': 'x',
            'type': 'nosuchtype',
          }),
        ).argument,
        'type',
      );
      expect(
        refusal(
          () => call(h.context, 'webwork_find_sections', {
            'query': 'x',
            'limit': 0,
          }),
        ).argument,
        'limit',
      );
      // A scope naming a document this invocation cannot reach is a refusal,
      // because an empty result would be indistinguishable from a real one.
      expect(
        refusal(
          () => call(h.context, 'webwork_find_sections', {
            'query': 'x',
            'scope': ['elsewhere.webwork'],
          }),
        ).code,
        AgentToolErrorCode.notFound,
      );
    });

    test('WONEPRPC107-9: the index answers about writes the same call made '
        '[0922]', () {
      // The reason the index is built per query rather than held: a tool call
      // may follow a write from the same run, and an index built once would
      // answer about the document as it was when the context was made.
      final h = harness();
      expect(
        call(h.context, 'webwork_find_sections', {'query': 'Marmalade'}),
        isEmpty,
      );
      call(h.context, 'webwork_create_section', {
        'type': 'text',
        'headline': 'Marmalade',
      });
      expect(
        call(h.context, 'webwork_find_sections', {'query': 'Marmalade'}),
        hasLength(1),
      );
    });

    test('WONEPRPC107-10: get_toc filters one walk rather than walking twice '
        '[0922]', () {
      final h = harness();
      final all = call(h.context, 'webwork_get_toc')! as List;
      expect(
        [for (final e in all) (e as Map)['headline']],
        // The password section is not in the proxy's table of contents
        // (D35 §4.2).
        ['Handbook', 'Chapter One', 'A Sub-Chapter'],
      );
      expect([for (final e in all) (e as Map)['depth']], [0, 1, 2]);

      final sub =
          call(h.context, 'webwork_get_toc', {'rootId': idNote})! as List;
      expect(
        [for (final e in sub) (e as Map)['headline']],
        ['Chapter One', 'A Sub-Chapter'],
      );
      expect(
        [for (final e in sub) (e as Map)['depth']],
        [0, 1],
        reason:
            'depth is rebased on the start, which is what makes rootId '
            'a subtree rather than a filter',
      );

      expect(call(h.context, 'webwork_get_toc', {'depth': 1}), hasLength(2));
      expect(
        call(h.context, 'webwork_get_toc', {'rootId': idNote, 'depth': 0}),
        hasLength(1),
      );

      // A start point that is not in the tree is not an empty table of
      // contents.
      expect(
        refusal(
          () => call(h.context, 'webwork_get_toc', {
            'rootId': '00000000-0000-4000-8000-00000000dead',
          }),
        ).code,
        AgentToolErrorCode.notFound,
      );
      expect(
        refusal(
          () => call(h.context, 'webwork_get_toc', {'depth': -1}),
        ).argument,
        'depth',
      );
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R4 the write tools compose D2 §2.3 through the DOM', () {
    test('WONEPRPC107-11: create, update, move, delete [0922]', () {
      final h = harness();

      final created =
          call(h.context, 'webwork_create_section', {
                'type': 'todo',
                'headline': 'Chores',
                'parentId': idRoot,
                'index': 0,
                'content': {'items': <Object?>[]},
              })!
              as Map;
      final id = created['sectionId']! as String;
      expect(h.document.sections[id]!.type, WebworkSectionType.todo);
      expect(h.document.sections[idRoot]!.children.first.ref.sectionId, id);
      expect(h.sink.mutationCount, 1, reason: 'one command, one mutation');

      final updated =
          call(h.context, 'webwork_update_section', {
                'sectionId': id,
                'headline': 'Household chores',
                'categories': ['home'],
              })!
              as Map;
      expect(
        updated['headline'],
        'Household chores',
        reason:
            'the fragment reports the section after the writes — which '
            'holds because the §2.3 API mutates in place, so the handle the '
            'tool started from is still the live section',
      );
      expect(updated['categories'], ['home']);
      expect(h.document.sections[id]!.headline, 'Household chores');

      call(h.context, 'webwork_move_section', {
        'sectionId': idChild,
        'fromParentId': idNote,
        'toParentId': idRoot,
        'toIndex': 0,
      });
      expect(h.document.sections[idNote]!.children, isEmpty);
      expect(
        h.document.sections[idRoot]!.children.first.ref.sectionId,
        idChild,
      );

      call(h.context, 'webwork_delete_section', {'sectionId': id});
      expect(h.document.sections.containsKey(id), isFalse);
    });

    test('WONEPRPC107-12: a write needs at least one field, and a bad parent '
        'is found before anything is created [0922]', () {
      final h = harness();
      expect(
        refusal(
          () =>
              call(h.context, 'webwork_update_section', {'sectionId': idNote}),
        ).code,
        AgentToolErrorCode.invalidArgument,
      );

      expect(
        refusal(
          () => call(h.context, 'webwork_create_section', {
            'type': 'text',
            'headline': 'Orphan',
            'parentId': '00000000-0000-4000-8000-00000000dead',
          }),
        ).code,
        AgentToolErrorCode.notFound,
      );
      expect(
        h.sink.mutationCount,
        0,
        reason: 'nothing was created for a parent that does not exist',
      );
      expect(h.document.dirty, isFalse);
    });

    test(
      'WONEPRPC107-13: a read-only invocation refuses every write [0922]',
      () {
        final h = harness(readOnly: true);
        for (final tool in webworkAgentTools.tools.where((t) => t.isWrite)) {
          // Arguments deliberately incomplete: the gate is checked after the
          // schema, so each call below is a valid one that is then refused.
          final args = switch (tool.name) {
            'webwork_create_section' => {'type': 'text', 'headline': 'x'},
            'webwork_update_section' => {'sectionId': idNote, 'headline': 'x'},
            'webwork_move_section' => {
              'sectionId': idChild,
              'fromParentId': idNote,
              'toParentId': idRoot,
              'toIndex': 0,
            },
            'webwork_delete_section' => {'sectionId': idNote},
            'webwork_create_script_section' => {
              'headline': 'x',
              'source': 'void main() {}',
            },
            'webwork_run_script' => {'sectionId': idNote},
            _ => fail('unhandled write tool ${tool.name}'),
          };
          expect(
            refusal(() => tool.call(h.context, args)).code,
            AgentToolErrorCode.readOnly,
            reason: tool.name,
          );
        }
        expect(h.sink.mutationCount, 0);
        // And a read still works, which is what makes this a gate rather than a
        // closed door.
        expect(call(h.context, 'webwork_list_documents'), hasLength(1));
      },
    );
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R5 authoring a script is not running one', () {
    test('WONEPRPC107-14: create_script_section writes a D33 body [0922]', () {
      final h = harness();
      final out =
          call(h.context, 'webwork_create_script_section', {
                'headline': 'Tidy up',
                'source': "void main() { print('hi'); }",
                'parentId': idRoot,
              })!
              as Map;
      final section = h.document.sections[out['sectionId']! as String]!;
      expect(section.type, WebworkSectionType.script);
      expect(
        const WebworkScriptCodec().scriptFromSection(section).source,
        "void main() { print('hi'); }",
      );
      expect(section.content['language'], 'dart');
      expect(out.containsKey('runResult'), isFalse);
    });

    test('WONEPRPC107-15: run is refused without consent, and nothing is '
        'created [0922]', () {
      // Checked before the section exists. A create that succeeded and a run
      // that was then refused would leave the caller holding a section it did
      // not ask to exist on its own.
      final h = harness();
      final before = h.document.sections.length;
      final e = refusal(
        () => call(h.context, 'webwork_create_script_section', {
          'headline': 'Tidy up',
          'source': 'void main() {}',
          'run': true,
        }),
      );
      expect(e.code, WebworkAgentErrorCodes.scriptExecutionDisabled);
      expect(e.message, 'Script execution is not enabled for this invocation.');
      // §3.6 — it states the fact and must not suggest a *way* to enable it.
      // What that forbids is nameable: the flag, the settings group, and any
      // instruction to the caller.
      for (final leak in const [
        'allowScriptExecution',
        'setting',
        'profile',
        'permission',
        'ask',
        'grant',
      ]) {
        expect(e.message.toLowerCase(), isNot(contains(leak)), reason: leak);
      }
      expect(h.document.sections.length, before);
      expect(h.sink.mutationCount, 0);
    });

    test('WONEPRPC107-16: run_script names a section, never source, and needs '
        'consent [0922]', () {
      final h = harness();
      final id =
          (call(h.context, 'webwork_create_script_section', {
                    'headline': 'S',
                    'source': 'void main() {}',
                  })!
                  as Map)['sectionId']!
              as String;

      // §3.4 — the target is a section of the right type. A text section is a
      // malformed call, not something to coerce.
      expect(
        refusal(
          () => call(h.context, 'webwork_run_script', {'sectionId': idNote}),
        ).code,
        AgentToolErrorCode.invalidArgument,
      );
      expect(
        refusal(
          () => call(h.context, 'webwork_run_script', {'sectionId': id}),
        ).code,
        WebworkAgentErrorCodes.scriptExecutionDisabled,
      );
      expect(
        webworkAgentTools['webwork_run_script']!.arguments.arguments.map(
          (a) => a.name,
        ),
        isNot(contains('source')),
        reason:
            'an agent that wants to run new logic creates the section '
            'first, so the code is a reviewable artefact before it is a '
            'running program',
      );

      // With consent and a runner, it reaches the runner.
      final ran = <String>[];
      final consenting = _RunningContext(h.context.documents, ran);
      expect(
        webworkAgentTools.require('webwork_run_script').call(consenting, {
          'sectionId': id,
        }),
        'ran $id',
      );
      expect(ran, [id]);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R6 the schema is renderable, because §7 renders it', () {
    test('WONEPRPC107-17: every tool produces an MCP-shaped declaration '
        '[0922]', () {
      for (final tool in webworkAgentTools.tools) {
        final schema = tool.toJsonSchema();
        expect(schema['name'], tool.name);
        expect(schema['description'], isNotEmpty);
        final input = schema['inputSchema']! as Map<String, Object?>;
        expect(input['type'], 'object');
        expect(
          input['additionalProperties'],
          isFalse,
          reason: 'the rendered schema says what validate() does',
        );
        final properties = input['properties']! as Map<String, Object?>;
        expect(
          properties.keys.toSet(),
          tool.arguments.arguments.map((a) => a.name).toSet(),
        );
        for (final argument in tool.arguments.arguments) {
          expect(
            (properties[argument.name]! as Map)['type'],
            argument.type.jsonName,
          );
        }
      }
      // The one enum-constrained argument renders its permitted set.
      final create = webworkAgentTools['webwork_create_section']!
          .toJsonSchema();
      expect(
        ((create['inputSchema']! as Map)['properties']! as Map)['type'],
        containsPair('enum', webworkAgentCreatableTypes),
      );
    });

    test('WONEPRPC107-18: the error codes are the §3.6 set [0922]', () {
      expect(WebworkAgentErrorCodes.all.map((c) => c.wire).toSet(), {
        'E_INVALID_ARGUMENT',
        'E_NOT_FOUND',
        'E_OUT_OF_SCOPE',
        'E_READ_ONLY',
        'E_SUBTREE_NOT_FULLY_VISIBLE',
        'E_SCRIPT_EXECUTION_DISABLED',
        'E_SCRIPT_FAILED',
        'E_TRANSACTION_FAILED',
        'E_AI_DISABLED',
      });
      expect(
        const AgentToolException(
          AgentToolErrorCode.notFound,
          'No such section.',
        ).toMap(),
        {'code': 'E_NOT_FOUND', 'message': 'No such section.'},
      );
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R7 resolving a document', () {
    test(
      'WONEPRPC107-19: one open document needs no locator; two do [0922]',
      () {
        final h = harness();
        expect(h.context.resolve(null).locator, 'handbook.webwork');
        // Four sections, one of them withheld by the D35 §4 proxy.
        expect(h.context.resolve('handbook.webwork').sectionCount, 3);
        expect(
          refusal(() => h.context.resolve('nope')).code,
          AgentToolErrorCode.notFound,
        );

        final second = sampleDoc();
        final two = WebworkAgentToolContext(
          audit: AgentMemoryAuditLog(),
          invocation: webworkAgentInvocation(),
          documents: [
            ...h.context.documents,
            WebworkAgentDocument(
              locator: 'other.webwork',
              dom: WebworkScopedDom(second, WebworkLocalDomSink(second)),
              document: second,
            ),
          ],
        );
        final e = refusal(() => two.resolve(null));
        expect(e.code, AgentToolErrorCode.invalidArgument);
        expect(e.argument, 'documentLocator');
        expect(call(two, 'webwork_list_documents'), hasLength(2));

        expect(
          refusal(
            () => WebworkAgentToolContext(
              documents: const [],
              audit: AgentMemoryAuditLog(),
              invocation: webworkAgentInvocation(),
            ).resolve(null),
          ).code,
          AgentToolErrorCode.notFound,
        );
      },
    );
  });
}

/// A context that has a runner and consent — the shape the agent presentation
/// will have, and the only way to reach `webwork_run_script`'s far side today.
class _RunningContext extends WebworkAgentToolContext {
  _RunningContext(List<WebworkAgentDocument> documents, this.ran)
    : super(
        documents: documents,
        audit: AgentMemoryAuditLog(),
        invocation: webworkAgentInvocationWithScriptExecution(
          residualRiskShown: webworkAgentResidualRiskStatement,
        ),
      );

  final List<String> ran;

  @override
  FutureOr<Object?> runScriptSection(
    WebworkAgentDocument document,
    String sectionId,
    List<Object?> arguments,
  ) {
    ran.add(sectionId);
    return 'ran $sectionId';
  }
}
