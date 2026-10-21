/// woneprpd137 — the D35 §4 scope-bound proxy (seam S31).
///
/// A password section under the proxy is **structurally absent**: not
/// enumerated, not addressable, never found, a contentless opaque slot in its
/// parent's children (keeping the index), and not writable — and a write whose
/// effect would reach one is refused naming visibility, never the reason.
/// The user's own handle is untouched (§4.7).
library;

import 'package:test/test.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = '00000000-0000-4000-8000-000000001370';
const idNote = '00000000-0000-4000-8000-000000001371';
const idSecret = '00000000-0000-4000-8000-000000001372';
const idFolder = '00000000-0000-4000-8000-000000001373';
const idInner = '00000000-0000-4000-8000-000000001374';
const idInnerSecret = '00000000-0000-4000-8000-000000001375';
const idNever = '00000000-0000-4000-8000-00000000137f';

WebworkDocument sampleDoc() => WebworkDocument(rootId: idRoot)
  ..attachSection(
    WebworkSection(
      id: idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef.section(idNote)),
        WebworkChild(ref: WebworkRef.section(idSecret)),
        WebworkChild(ref: WebworkRef.section(idFolder)),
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
  )
  ..attachSection(
    WebworkSection(
      id: idFolder,
      headline: 'Accounts',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef.section(idInner)),
        WebworkChild(ref: WebworkRef.section(idInnerSecret)),
      ],
    ),
  )
  ..attachSection(
    WebworkSection(
      id: idInner,
      headline: 'Notes on accounts',
      type: WebworkSectionType.text,
    ),
  )
  ..attachSection(
    WebworkSection(
      id: idInnerSecret,
      headline: 'Mail login',
      type: WebworkSectionType.password,
      content: {'UserName': 'alexis', 'Password': 'hunter3'},
    ),
  );

({WebworkAgentToolContext context, WebworkDocument document}) harness() {
  final document = sampleDoc();
  return (
    context: WebworkAgentToolContext(
      audit: AgentMemoryAuditLog(),
      invocation: webworkAgentInvocation(),
      documents: [
        WebworkAgentDocument(
          locator: 'handbook.webwork',
          dom: WebworkScopedDom(document, WebworkLocalDomSink(document)),
          document: document,
        ),
      ],
    ),
    document: document,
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
  group('WONEPRPD137 — the handle', () {
    test(
      'WONEPRPD137-1: a password section is not enumerated or addressable',
      () {
        final d = sampleDoc();
        final scoped = WebworkScopedDom(
          d,
          WebworkLocalDomSink(d),
        ).currentDocument;
        expect(
          [for (final s in scoped.sections) s.id]..sort(),
          [idRoot, idNote, idFolder, idInner]..sort(),
        );
        expect(scoped.section(idSecret), isNull);
        // The same message an unallocated id gets — no existence oracle.
        String requireMessage(String id) {
          try {
            scoped.require(id);
          } on WebworkDomException catch (e) {
            return e.message.replaceAll(id, '<id>');
          }
          fail('expected a refusal');
        }

        expect(requireMessage(idSecret), requireMessage(idNever));
      },
    );

    test(
      'WONEPRPD137-2: find never returns one — not by headline, not by type',
      () {
        final d = sampleDoc();
        final scoped = WebworkScopedDom(
          d,
          WebworkLocalDomSink(d),
        ).currentDocument;
        expect(scoped.find({'type': 'password'}), isEmpty);
        expect(
          scoped.find(const {}).map((s) => s.id),
          isNot(contains(idSecret)),
        );
      },
    );

    test(
      'WONEPRPD137-3: its slot is opaque and keeps its index; the neighbours '
      'keep theirs',
      () {
        final d = sampleDoc();
        final children = WebworkScopedDom(
          d,
          WebworkLocalDomSink(d),
        ).currentDocument.root.children;
        expect(children.length, 3);
        expect(children[0].isOpaque, isFalse);
        expect(children[1].isOpaque, isTrue);
        expect(children[1].index, 1);
        expect(children[1].target, isNull);
        expect(() => children[1].ref, throwsA(isA<WebworkDomException>()));
        expect(
          children[2].target!.id,
          idFolder,
          reason: 'the slot after the opaque one is where it really is',
        );
      },
    );

    test('WONEPRPD137-4: a write naming it fails as an unknown id; a write '
        'reaching it is refused naming visibility', () {
      final d = sampleDoc();
      final sink = WebworkScopedDomSink(d, WebworkLocalDomSink(d));
      expect(
        () => sink.apply(
          const WebworkDomCommand(WebworkDomCommandKind.updateHeadline, {
            'id': idSecret,
            'headline': 'x',
          }),
        ),
        throwsA(
          isA<WebworkDomException>().having(
            (e) => e,
            'kind',
            isNot(isA<WebworkDomVisibilityException>()),
          ),
        ),
      );
      for (final command in [
        const WebworkDomCommand(WebworkDomCommandKind.deleteSection, {
          'id': idFolder,
        }),
        const WebworkDomCommand(WebworkDomCommandKind.removeChild, {
          'parentId': idRoot,
          'index': 1,
        }),
        const WebworkDomCommand(WebworkDomCommandKind.moveChild, {
          'fromParentId': idRoot,
          'fromIndex': 2,
          'toParentId': idRoot,
          'toIndex': 0,
        }),
        const WebworkDomCommand(WebworkDomCommandKind.createSection, {
          'id': idNever,
          'type': 'password',
          'headline': 'x',
        }),
      ]) {
        expect(
          () => sink.apply(command),
          throwsA(isA<WebworkDomVisibilityException>()),
          reason: '$command',
        );
      }
      expect(d.sections, contains(idSecret));
      expect(d.sections, contains(idFolder));
      expect(d.sections[idSecret]!.headline, 'Bank login');
    });

    test('WONEPRPD137-5: the user\'s own handle is untouched (§4.7)', () {
      final d = sampleDoc();
      final user = WebworkDom(d, WebworkLocalDomSink(d)).currentDocument;
      expect(user.section(idSecret), isNotNull);
      expect(user.root.children[1].isOpaque, isFalse);
    });
  });

  group('WONEPRPD137 — the agent tools', () {
    test(
      'WONEPRPD137-6: get_section on it is E_NOT_FOUND, byte-identical to an '
      'unknown id',
      () {
        final h = harness();
        final absent = refusal(
          () => call(h.context, 'webwork_get_section', {'sectionId': idSecret}),
        );
        final unknown = refusal(
          () => call(h.context, 'webwork_get_section', {'sectionId': idNever}),
        );
        expect(absent.code, AgentToolErrorCode.notFound);
        expect(absent.code, unknown.code);
        expect(absent.message, unknown.message);
      },
    );

    test(
      'WONEPRPD137-7: the parent\'s fragment shows an opaque slot at index',
      () {
        final h = harness();
        final root =
            call(h.context, 'webwork_get_section', {'sectionId': idRoot})!
                as Map<String, Object?>;
        final children = root['children']! as List;
        expect(children, hasLength(3));
        expect(children[1], {'index': 1, 'kind': 'opaque'});
        expect('$children', isNot(contains(idSecret)));
        expect('$children', isNot(contains('password')));
      },
    );

    test(
      'WONEPRPD137-8: find, the table of contents and the count leave it out',
      () {
        final h = harness();
        expect(
          call(h.context, 'webwork_find_sections', {'query': 'login'}),
          isEmpty,
        );
        expect(
          call(h.context, 'webwork_find_sections', {
            'query': 'Bank',
            'type': 'password',
          }),
          isEmpty,
        );
        final toc = call(h.context, 'webwork_get_toc')! as List;
        expect(
          toc.map((e) => (e as Map)['sectionId']),
          isNot(anyOf(contains(idSecret), contains(idInnerSecret))),
        );
        expect(
          (call(h.context, 'webwork_list_documents')! as List).single,
          containsPair('sectionCount', 4),
        );
      },
    );

    test('WONEPRPD137-9: deleting or moving a subtree that reaches one is '
        'E_SUBTREE_NOT_FULLY_VISIBLE, and never says password', () {
      final h = harness();
      final delete = refusal(
        () =>
            call(h.context, 'webwork_delete_section', {'sectionId': idFolder}),
      );
      final move = refusal(
        () => call(h.context, 'webwork_move_section', {
          'sectionId': idFolder,
          'fromParentId': idRoot,
          'toParentId': idRoot,
          'toIndex': 0,
        }),
      );
      for (final e in [delete, move]) {
        expect(e.code, WebworkAgentErrorCodes.subtreeNotFullyVisible);
        expect(e.message.toLowerCase(), isNot(contains('password')));
      }
      expect(h.document.sections, contains(idFolder));
      expect(
        h.document.sections[idRoot]!.children[2].ref.sectionId,
        idFolder,
        reason: 'nothing moved',
      );
      // A subtree that is fully visible is still the agent's to change.
      call(h.context, 'webwork_delete_section', {'sectionId': idNote});
      expect(h.document.sections, isNot(contains(idNote)));
    });
  });
}
