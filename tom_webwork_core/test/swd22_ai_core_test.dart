/// swd22 — Core AI layer (S6): the [LlmProvider] port and the pure
/// [WebworkAiContextAssembler].
///
/// Normative reference: `spec_ai_integration.webwork.md` §2 (port), §3 (context
/// assembly), §4 (privacy — password sections never sent), §8 (offline gate).
library;

import 'package:test/test.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_testkit/fake_ai_run.dart';
import 'package:tom_core_llm/tom_core_llm.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idFocus = '00000000-0000-4000-8000-000000000002';
const idChild = '00000000-0000-4000-8000-000000000003';
const idPassword = '00000000-0000-4000-8000-000000000004';

WebworkSection textSection(
  String id,
  String headline,
  String body, {
  List<WebworkChild>? children,
}) => WebworkSection(
  id: id,
  headline: headline,
  type: WebworkSectionType.text,
  children: children,
  content: {
    'blocks': [
      {
        'type': 'paragraph',
        'data': {
          'delta': [
            {'insert': body},
          ],
        },
      },
    ],
  },
);

WebworkChild childOf(String id, {bool embedded = false}) => WebworkChild(
  ref: WebworkRef(sectionId: id),
  embedded: embedded,
);

/// A minimal fake provider for exercising the port contract.
class FakeWebworkAiProvider extends LlmProvider {
  @override
  String get id => 'fake-webwork-ai-provider';

  @override
  final bool isAvailable;

  /// Null by default: this double exercises the port contract, and a fake that
  /// always had something to say would hide the case where a provider has not
  /// recorded a reason.
  @override
  final String? unavailableReason;
  @override
  final LlmCapabilities capabilities;

  final List<LlmRequest> received = [];

  FakeWebworkAiProvider({
    this.isAvailable = true,
    this.unavailableReason,
    this.capabilities = const LlmCapabilities(
      canComplete: true,
      canEmbed: true,
      canUseTools: false,
      maxContextTokens: 4000,
    ),
  });

  @override
  Stream<LlmEvent> run(LlmRequest request) =>
      fakeAiRun(request, _answer(request));

  Stream<String> _answer(LlmRequest request) async* {
    received.add(request);
    yield 'ok';
  }

  @override
  Future<List<double>> embed(String text) async => [text.length.toDouble()];
}

void main() {
  group('LlmProvider port (§2, §8)', () {
    test('an unavailable provider gates every feature off', () {
      const provider = LlmUnavailableProvider();
      expect(provider.isAvailable, isFalse);
      expect(provider.capabilities.canComplete, isFalse);
      expect(provider.capabilities.canEmbed, isFalse);
      expect(provider.capabilities.canUseTools, isFalse);
      expect(
        () => provider.complete(
          webworkAiRequest(task: WebworkAiTask.generate, instruction: 'x'),
        ),
        throwsUnsupportedError,
      );
      expect(() => provider.embed('x'), throwsUnsupportedError);
    });

    test(
      'a request carries the assembled context verbatim to the provider',
      () async {
        final provider = FakeWebworkAiProvider();
        final request = webworkAiRequest(
          task: WebworkAiTask.summarize,
          instruction: 'Summarize',
          context: '# Focus\n\nbody',
        );
        await provider.run(request).toList();
        expect(provider.received.single.prompt.system, '# Focus\n\nbody');
      },
    );
  });

  group('WebworkAiContextAssembler (§3)', () {
    WebworkDocument buildDoc() {
      final d = WebworkDocument(rootId: idRoot);
      d
        ..attachSection(
          textSection(
            idRoot,
            'Root',
            'root body',
            children: [childOf(idFocus)],
          ),
        )
        ..attachSection(
          textSection(
            idFocus,
            'Focus',
            'focus body',
            children: [childOf(idChild)],
          ),
        )
        ..attachSection(textSection(idChild, 'Child', 'child body'));
      return d;
    }

    test('is pure and deterministic for the same input', () {
      final assembler = WebworkAiContextAssembler();
      final doc = buildDoc();
      final a = assembler.assemble(doc, idFocus);
      final b = assembler.assemble(doc, idFocus);
      expect(a.text, b.text);
    });

    test('rebases headline levels to the focus (focus = level 1)', () {
      final result = WebworkAiContextAssembler().assemble(buildDoc(), idFocus);
      expect(result.text, '# Focus\n\nfocus body\n\n## Child\n\nchild body');
      // The document root (an outer scope) is not included.
      expect(result.text, isNot(contains('Root')));
    });

    test('an unknown focus id yields empty context', () {
      final result = WebworkAiContextAssembler().assemble(
        buildDoc(),
        'missing',
      );
      expect(result.text, isEmpty);
      expect(result.metadata.approxTokens, 0);
    });

    test('truncation drops outer-scope sections first and records elision', () {
      // A long child body forces truncation under a tiny budget; the focus is
      // always kept, the child (outermost/deepest) is dropped.
      final d = WebworkDocument(rootId: idFocus)
        ..attachSection(
          textSection(idFocus, 'Focus', 'short', children: [childOf(idChild)]),
        )
        ..attachSection(textSection(idChild, 'Child', 'x' * 400));
      final result = WebworkAiContextAssembler().assemble(
        d,
        idFocus,
        maxContextTokens: 5,
      );
      expect(result.metadata.truncated, isTrue);
      expect(result.metadata.elidedSectionIds, [idChild]);
      expect(result.text, contains('Focus'));
      expect(result.text, isNot(contains('Child')));
    });

    test('password sections never contribute body text (§4)', () {
      final d = WebworkDocument(rootId: idFocus)
        ..attachSection(
          textSection(
            idFocus,
            'Focus',
            'visible',
            children: [childOf(idPassword)],
          ),
        )
        ..attachSection(
          WebworkSection(
            id: idPassword,
            headline: 'My login',
            type: WebworkSectionType.password,
            content: {
              'username': 'admin',
              'password': TomProtectedValue.of('hunter2'),
              'url': 'https://example.com',
            },
          ),
        );
      final result = WebworkAiContextAssembler().assemble(d, idFocus);
      // Only the headline (Title) surfaces; secret fields never do.
      expect(result.text, contains('My login'));
      expect(result.text, isNot(contains('hunter2')));
      expect(result.text, isNot(contains('admin')));
      expect(result.text, isNot(contains('example.com')));
    });

    test('a rendering that gives a password section a body fails loudly '
        '(the backstop)', () {
      // The guarantee is structural: no §7 projection holds a password's
      // fields. The assertion checks the structure is still that, so what is
      // shown here is a rendering nothing in the product produces.
      final leaky = WebworkAiContextAssembler(
        renderer: ({required document, required rootId, required resolver}) =>
            WebworkContextRendering(
              pages: [
                WebworkContextPage(
                  sectionId: rootId,
                  path: [rootId],
                  headingLevel: 1,
                  text:
                      '# My login\n\n'
                      '${WebworkPasswordFields.of(document.sections[rootId]!).revealPassword()}',
                ),
              ],
            ),
      );
      final d = WebworkDocument(rootId: idPassword)
        ..attachSection(
          WebworkSection(
            id: idPassword,
            headline: 'My login',
            type: WebworkSectionType.password,
            content: {'password': TomProtectedValue.of('hunter2')},
          ),
        );
      // The backstop rejects the leak in every build (WONEQR51-8).
      expect(
        () => leaky.assemble(d, idPassword),
        throwsA(isA<WebworkAiPasswordContextError>()),
      );
    });

    test(
      'a password section that IS the focus is its title and nothing else',
      () {
        final d = WebworkDocument(rootId: idPassword)
          ..attachSection(
            WebworkSection(
              id: idPassword,
              headline: 'My login',
              type: WebworkSectionType.password,
              content: {
                'username': 'admin',
                'password': TomProtectedValue.of('hunter2'),
              },
            ),
          );
        expect(
          WebworkAiContextAssembler().assemble(d, idPassword).text,
          '# My login',
        );
      },
    );

    test('cuts cycles at the closing edge', () {
      final d = WebworkDocument(rootId: idFocus)
        ..attachSection(
          textSection(idFocus, 'Focus', 'f', children: [childOf(idChild)]),
        )
        ..attachSection(
          textSection(idChild, 'Child', 'c', children: [childOf(idFocus)]),
        ); // back-edge to focus
      final result = WebworkAiContextAssembler().assemble(d, idFocus);
      // Focus appears once (as level-1 focus); the back-edge does not recurse.
      expect('# Focus'.allMatches(result.text).length, 1);
    });
  });
}
