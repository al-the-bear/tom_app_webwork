/// woneqr51 — the D13 residuals that live in core.
///
///  * §4.2 rule 2 / §5.5: a `$ref` into a document whose effective AI state is
///    off contributes nothing to a context, and is listed as excluded.
///  * §3: the request carries the context metadata, and the note a provider
///    gives the model says what was left out.
///  * §4 rule 1: the password backstop throws in every build.
///  * §2.1: `canUseTools` is false when omitted.
///  * §9: `ai.semanticSearch` is part of the `ai` group.
///  * §5.1: generated text lands in todo and script bodies.
///  * S16: preview-then-apply is one mechanism, over two proposal kinds.
library;

import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';
import 'package:tom_core_llm/tom_core_llm.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idLocal = '00000000-0000-4000-8000-000000000002';
const idOtherRoot = '00000000-0000-4000-8000-000000000011';
const idOtherChapter = '00000000-0000-4000-8000-000000000012';
const idOffRoot = '00000000-0000-4000-8000-000000000021';
const idOffChapter = '00000000-0000-4000-8000-000000000022';

const mainLocator = '/docs/main.webwork';
const otherLocator = '/docs/other.webwork';
const offLocator = '/docs/off.webwork';

WebworkSection text(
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

WebworkDocument single(
  String rootId,
  String chapterId,
  String headline,
  String body,
) {
  final d = WebworkDocument(rootId: rootId);
  d.attachSection(
    WebworkSection(
      id: rootId,
      headline: '$headline root',
      type: WebworkSectionType.container,
      children: [WebworkChild(ref: WebworkRef.section(chapterId))],
    ),
  );
  d.attachSection(text(chapterId, headline, body));
  return d;
}

/// The main document references a chapter of [other] (AI on) and a chapter of
/// [off] (opted out), once each as a child page and once as an embed.
({
  WebworkDocument main,
  WebworkDocument other,
  WebworkDocument off,
  WebworkWithholdingResolver resolver,
})
fixture() {
  final main = WebworkDocument(rootId: idRoot);
  main.attachSection(
    WebworkSection(
      id: idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef.section(idLocal)),
        WebworkChild(
          ref: WebworkRef(
            documentLocator: 'other.webwork',
            sectionId: idOtherChapter,
          ),
        ),
        WebworkChild(
          ref: WebworkRef(
            documentLocator: 'off.webwork',
            sectionId: idOffChapter,
          ),
        ),
      ],
    ),
  );
  main.attachSection(
    text(
      idLocal,
      'Local chapter',
      'local body text',
      children: const [
        WebworkChild(
          ref: WebworkRef(
            documentLocator: 'off.webwork',
            sectionId: idOffChapter,
          ),
          embedded: true,
        ),
      ],
    ),
  );
  final other = single(
    idOtherRoot,
    idOtherChapter,
    'Shared chapter',
    'shared body text',
  );
  final off = single(
    idOffRoot,
    idOffChapter,
    'Private chapter',
    'private-body-never-sent',
  );
  off.updatePreferences(WebworkPreferences.aiGroup, const {
    WebworkPreferences.aiEnabledKey: false,
  });
  final resolver = WebworkWithholdingResolver(
    WebworkOpenDocuments({
      mainLocator: main,
      otherLocator: other,
      offLocator: off,
    }),
    admits: (document, _) => document.preferences.aiEnabled,
  );
  return (main: main, other: other, off: off, resolver: resolver);
}

/// A provider that claims nothing about tools.
class _CompletionOnlyCapabilities {
  static const capabilities = LlmCapabilities(
    canComplete: true,
    canEmbed: false,
    maxContextTokens: 1000,
  );
}

void main() {
  group(
    'WONEQR51-2 §4.2 rule 2: an opted-out document contributes nothing',
    () {
      test(
        'WONEQR51-2a: a child \$ref and an embed into it are absent from the '
        'text and listed as excluded',
        () {
          final f = fixture();
          final context = const WebworkAiContextAssembler().assemble(
            f.main,
            idRoot,
            resolver: f.resolver,
          );

          expect(
            context.text,
            contains('shared body text'),
            reason: 'an allowed document still contributes',
          );
          expect(context.text, contains('local body text'));
          expect(context.text, isNot(contains('private-body-never-sent')));
          expect(
            context.text,
            isNot(contains('Private chapter')),
            reason: 'the headline is the document\'s content too',
          );
          expect(
            context.text,
            isNot(contains('unopened')),
            reason:
                'no marker: an "unopened document" marker would tell the '
                'model something could be loaded, and nothing may',
          );
          expect(
            context.metadata.excludedSectionIds,
            [idOffChapter, idOffChapter],
            reason:
                'the embed in the local chapter and the child page, in walk '
                'order',
          );
          expect(
            context.metadata.elidedSectionIds,
            isEmpty,
            reason: 'exclusion is not budget truncation',
          );
          expect(context.metadata.truncated, isFalse);
        },
      );

      test('WONEQR51-2b: a document that is itself withheld yields no context '
          'and names its focus as excluded', () {
        final f = fixture();
        final context = const WebworkAiContextAssembler().assemble(
          f.off,
          idOffChapter,
          resolver: f.resolver,
        );
        expect(context.text, isEmpty);
        expect(context.metadata.excludedSectionIds, [idOffChapter]);
      });

      test('WONEQR51-2c: without a withholding resolver nothing is excluded — '
          'print and copy keep their markers', () {
        final f = fixture();
        final stream = WebworkSerializeVisitor().serialize(
          f.main,
          idRoot,
          resolver: f.resolver.inner,
        );
        expect(stream.excludedSectionIds, isEmpty);
        final rendered = [for (final page in stream.pages) page.sectionId];
        expect(
          rendered,
          contains(idOffChapter),
          reason:
              'anti-vacuity: the opted-out chapter is reachable, so its '
              'absence above is the resolver\'s doing',
        );
      });

      test('WONEQR51-2d: a reference that is merely not loaded is still a '
          'marker, not an exclusion', () {
        final f = fixture();
        final resolver = WebworkWithholdingResolver(
          WebworkOpenDocuments({mainLocator: f.main, otherLocator: f.other}),
          admits: (document, _) => document.preferences.aiEnabled,
        );
        final context = const WebworkAiContextAssembler().assemble(
          f.main,
          idRoot,
          resolver: resolver,
        );
        expect(context.metadata.excludedSectionIds, isEmpty);
        expect(context.text, contains('unopened document'));
      });
    },
  );

  group('WONEQR51-4 §3: the request carries the context metadata', () {
    test('WONEQR51-4a: a request defaults to "no context" metadata and carries '
        'what it is given', () {
      final bare = webworkAiRequest(
        task: WebworkAiTask.generate,
        instruction: 'x',
      );
      expect(bare.context.length, 0);
      expect(bare.context.elidedCount, 0);
      expect(bare.context.excludedCount, 0);

      final f = fixture();
      final context = const WebworkAiContextAssembler().assemble(
        f.main,
        idRoot,
        resolver: f.resolver,
      );
      final request = webworkAiRequest(
        task: WebworkAiTask.summarize,
        instruction: 'Summarize.',
        context: context.text,
        contextMetadata: context.metadata,
      );
      expect(request.context.excludedCount, 2);
      expect(request.prompt.system, contains(idOffChapter));
    });

    test('WONEQR51-4b: the elision note names elided and excluded sections '
        'by id, and is null when nothing was left out', () {
      expect(webworkAiElisionNote(WebworkAiContextMetadata.none), isNull);
      final note = webworkAiElisionNote(
        const WebworkAiContextMetadata(
          approxTokens: 10,
          truncated: true,
          elidedSectionIds: ['a1', 'a2'],
          excludedSectionIds: ['x1'],
        ),
      )!;
      expect(note, contains('fit the context budget (2): a1, a2'));
      expect(note, contains('AI is switched off'));
      expect(note, contains('(1): x1'));
    });

    test('WONEQR51-4c: a budget elision and an exclusion are reported side by '
        'side', () {
      final f = fixture();
      final context = const WebworkAiContextAssembler().assemble(
        f.main,
        idRoot,
        resolver: f.resolver,
        maxContextTokens: 8,
      );
      expect(context.metadata.truncated, isTrue);
      expect(context.metadata.elidedSectionIds, isNotEmpty);
      expect(context.metadata.excludedSectionIds, contains(idOffChapter));
      final note = webworkAiElisionNote(context.metadata)!;
      expect(note, contains(context.metadata.elidedSectionIds.first));
    });
  });

  group('WONEQR51-8 §4 rule 1: the password backstop throws in every build', () {
    WebworkDocument passwordDocument() =>
        WebworkDocument(rootId: idRoot)..attachSection(
          WebworkSection(
            id: idRoot,
            headline: 'My login',
            type: WebworkSectionType.password,
            content: {'password': TomProtectedValue.of('hunter2')},
          ),
        );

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

    test('WONEQR51-8a: a leaking rendering raises the dedicated error, which '
        'is not an AssertionError', () {
      expect(
        () => leaky.assemble(passwordDocument(), idRoot),
        throwsA(
          isA<WebworkAiPasswordContextError>()
              .having((e) => e.sectionId, 'sectionId', idRoot)
              .having((e) => e, 'not an assert', isNot(isA<AssertionError>())),
        ),
      );
    });

    /// A main document whose child is a password section in ANOTHER document.
    ({WebworkDocument main, WebworkDocumentResolver resolver}) crossDocument() {
      final main = WebworkDocument(rootId: idRoot)
        ..attachSection(
          WebworkSection(
            id: idRoot,
            headline: 'Ops',
            type: WebworkSectionType.container,
            children: const [
              WebworkChild(
                ref: WebworkRef(
                  documentLocator: 'vault.webwork',
                  sectionId: idOffChapter,
                ),
              ),
            ],
          ),
        );
      final vault = WebworkDocument(rootId: idOffRoot)
        ..attachSection(
          WebworkSection(
            id: idOffRoot,
            headline: 'Vault',
            type: WebworkSectionType.container,
            children: const [
              WebworkChild(ref: WebworkRef.section(idOffChapter)),
            ],
          ),
        )
        ..attachSection(
          WebworkSection(
            id: idOffChapter,
            headline: 'Router login',
            type: WebworkSectionType.password,
            content: {
              'username': 'admin-x9',
              'password': TomProtectedValue.of('hunter2-x9'),
            },
          ),
        );
      return (
        main: main,
        resolver: WebworkOpenDocuments({
          mainLocator: main,
          '/docs/vault.webwork': vault,
        }),
      );
    }

    test('WONEQR51-8c: a password page reached through a \$ref into another '
        'document is checked too', () {
      final f = crossDocument();
      // The real rendering, with the cross-document password page given a
      // body — what a projection that leaked would produce.
      final leaky = WebworkAiContextAssembler(
        renderer: ({required document, required rootId, required resolver}) {
          final real = webworkRenderContext(
            document: document,
            rootId: rootId,
            resolver: resolver,
          );
          return WebworkContextRendering(
            pages: [
              for (final page in real.pages)
                page.section?.type == WebworkSectionType.password
                    ? WebworkContextPage(
                        sectionId: page.sectionId,
                        path: page.path,
                        headingLevel: page.headingLevel,
                        section: page.section,
                        text: '${page.text}\n\nhunter2-x9',
                      )
                    : page,
            ],
          );
        },
      );
      expect(
        f.main.sections.containsKey(idOffChapter),
        isFalse,
        reason: 'the password section is not in the focus\'s document',
      );
      expect(
        () => leaky.assemble(f.main, idRoot, resolver: f.resolver),
        throwsA(
          isA<WebworkAiPasswordContextError>().having(
            (e) => e.sectionId,
            'sectionId',
            idOffChapter,
          ),
        ),
      );
    });

    test('WONEQR51-8d: the title-only page of a cross-document password '
        'section passes', () {
      final f = crossDocument();
      final context = const WebworkAiContextAssembler().assemble(
        f.main,
        idRoot,
        resolver: f.resolver,
      );
      expect(
        context.text,
        contains('Router login'),
        reason: 'anti-vacuity: the password page is in the walk',
      );
      expect(context.text, isNot(contains('hunter2-x9')));
      expect(context.text, isNot(contains('admin-x9')));
    });

    test('WONEQR51-8b: the assembler holds no assert a release build would '
        'strip', () {
      final source = File(
        'lib/src/ai/context_assembler.dart',
      ).readAsStringSync();
      expect(RegExp(r'\bassert\s*\(').hasMatch(source), isFalse);
    });
  });

  group('WONEQR51-9 §2.1: canUseTools defaults to false', () {
    test('WONEQR51-9: omitted, a provider cannot use tools', () {
      expect(_CompletionOnlyCapabilities.capabilities.canUseTools, isFalse);
      expect(LlmCapabilities.none.canUseTools, isFalse);
      const tools = LlmCapabilities(
        canComplete: true,
        canEmbed: false,
        canUseTools: true,
        maxContextTokens: 1,
      );
      expect(tools.canUseTools, isTrue, reason: 'it can still be claimed');
    });
  });

  group('WONEQR51-3 §9: ai.semanticSearch', () {
    test('WONEQR51-3a: default false, and not written while false', () {
      expect(WebworkAiSettings.defaults.semanticSearch, isFalse);
      expect(WebworkAiSettings.defaults.encode(), isEmpty);
      expect(WebworkAiSettings.decode('').semanticSearch, isFalse);
    });

    test(
      'WONEQR51-3b: round-trips, joins equality, and rejects a non-boolean',
      () {
        const on = WebworkAiSettings(semanticSearch: true);
        final decoded = WebworkAiSettings.decode(on.encode());
        expect(decoded.semanticSearch, isTrue);
        expect(decoded, on);
        expect(on == WebworkAiSettings.defaults, isFalse);
        expect(WebworkAiSettings.defaults.copyWith(semanticSearch: true), on);
        expect(
          on.withFolderEnabled('/docs', false).semanticSearch,
          isTrue,
          reason: 'a folder edit must not drop the switch',
        );
        expect(
          () => WebworkAiSettings.decode('semanticSearch: maybe'),
          throwsA(isA<WebworkFormatException>()),
        );
      },
    );
  });

  group('WONEQR51-7 §5.1: generated text in todo and script bodies', () {
    test(
      'WONEQR51-7b-todo: one item per non-blank line, one undo entry',
      () async {
        final d = WebworkDocument(rootId: idRoot);
        d.attachSection(
          WebworkSection(
            id: idRoot,
            headline: 'Tasks',
            type: WebworkSectionType.todo,
            content: {
              'items': [
                {'id': 'kept', 'title': 'Existing'},
              ],
            },
          ),
        );
        final undo = WebworkUndoStack(d);
        final section = d.sections[idRoot]!;

        webworkApplyGeneratedText(section, 'First task\n\n  Second task  \n');

        final titles = [
          for (final item
              in const WebworkTodoCodec().listFromSection(section).items)
            item.title,
        ];
        expect(titles, ['Existing', 'First task', 'Second task']);
        expect(undo.undoCount, 1);
        await undo.undo();
        expect(
          const WebworkTodoCodec().listFromSection(section).items,
          hasLength(1),
        );
      },
    );

    test('WONEQR51-7b-script: appended to the source and normalized, '
        'one undo entry', () async {
      final d = WebworkDocument(rootId: idRoot);
      d.attachSection(
        WebworkSection(
          id: idRoot,
          headline: 'Tidy',
          type: WebworkSectionType.script,
          content: {'language': 'dart', 'source': 'int a() => 1;'},
        ),
      );
      final undo = WebworkUndoStack(d);
      final section = d.sections[idRoot]!;

      webworkApplyGeneratedText(section, 'int b() {\r\n\treturn 2;\r\n}');

      final source = section.content['source']! as String;
      expect(source, startsWith('int a() => 1;\nint b() {'));
      expect(source, isNot(contains('\r')));
      expect(
        source,
        isNot(contains('\t')),
        reason: 'generated source is normalized like any other (D33 §2.4)',
      );
      expect(section.content['language'], 'dart');
      expect(undo.undoCount, 1);
      await undo.undo();
      expect(section.content['source'], 'int a() => 1;');
    });
  });

  group('WONEQR51-10 S16: preview-then-apply is one mechanism', () {
    // Two proposal kinds, the two shapes every proposal in the product has:
    //  * DEFERRED — a completion: text until it is accepted, written on accept;
    //  * STAGED — an agent run: written while it is made, so the user sees it
    //    in place, and kept or rolled back by the decision.
    WebworkDocument doc() => single(idRoot, idLocal, 'Chapter', 'body');

    Future<AgentProposalOutcome<String>> deferred(
      WebworkDocument d, {
      required bool keep,
    }) => AgentPreviewThenApply.run<String>(
      atomically: webworkAtomicOver([d]),
      label: 'Generate content',
      propose: () async => 'generated paragraph',
      confirm: (proposal) async {
        // Nothing is written while the user decides.
        expect(d.sections[idLocal]!.content['blocks'], hasLength(1));
        return keep;
      },
      apply: (proposal) =>
          webworkApplyGeneratedText(d.sections[idLocal]!, proposal),
    );

    Future<AgentProposalOutcome<String>> staged(
      WebworkDocument d, {
      required bool keep,
    }) => AgentPreviewThenApply.run<String>(
      atomically: webworkAtomicOver([d]),
      label: 'Agent run',
      propose: () async {
        await Future<void>.delayed(Duration.zero);
        webworkWriteCategories(d.sections[idLocal]!, ['drafted']);
        d.updateHeadline(idLocal, 'Chapter, revised');
        return 'two edits';
      },
      confirm: (proposal) async {
        // The edits are in the document while the user decides.
        expect(d.sections[idLocal]!.categories, ['drafted']);
        return keep;
      },
    );

    test('WONEQR51-10a: a deferred proposal, accepted, is written as one undo '
        'entry', () async {
      final d = doc();
      final undo = WebworkUndoStack(d);
      final outcome = await deferred(d, keep: true);
      expect(outcome.status, AgentProposalStatus.accepted);
      expect(d.sections[idLocal]!.content['blocks'], hasLength(2));
      expect(undo.undoCount, 1);
      await undo.undo();
      expect(d.sections[idLocal]!.content['blocks'], hasLength(1));
    });

    test(
      'WONEQR51-10b: a deferred proposal, rejected, writes nothing',
      () async {
        final d = doc()..markClean();
        final undo = WebworkUndoStack(d);
        final outcome = await deferred(d, keep: false);
        expect(outcome.status, AgentProposalStatus.rejected);
        expect(outcome.proposal, 'generated paragraph');
        expect(d.sections[idLocal]!.content['blocks'], hasLength(1));
        expect(undo.undoCount, 0);
        expect(d.dirty, isFalse);
      },
    );

    test('WONEQR51-10c: a staged proposal, accepted, keeps every write as one '
        'undo entry', () async {
      final d = doc();
      final undo = WebworkUndoStack(d);
      final outcome = await staged(d, keep: true);
      expect(outcome.status, AgentProposalStatus.accepted);
      expect(d.sections[idLocal]!.categories, ['drafted']);
      expect(d.sections[idLocal]!.headline, 'Chapter, revised');
      expect(undo.undoCount, 1, reason: 'two writes, one decision, one entry');
      await undo.undo();
      expect(d.sections[idLocal]!.categories, isEmpty);
      expect(d.sections[idLocal]!.headline, 'Chapter');
    });

    test('WONEQR51-10d: a staged proposal, rejected, is rolled back with '
        'nothing recorded', () async {
      final d = doc();
      final undo = WebworkUndoStack(d);
      final outcome = await staged(d, keep: false);
      expect(outcome.status, AgentProposalStatus.rejected);
      expect(d.sections[idLocal]!.categories, isEmpty);
      expect(d.sections[idLocal]!.headline, 'Chapter');
      expect(undo.undoCount, 0);
    });

    test(
      'WONEQR51-10e: a refused proposal is rolled back without asking',
      () async {
        final d = doc();
        var asked = false;
        final outcome = await AgentPreviewThenApply.run<String>(
          atomically: webworkAtomicOver([d]),
          label: 'Agent run',
          propose: () async {
            webworkWriteCategories(d.sections[idLocal]!, ['half']);
            return 'incomplete';
          },
          refuse: (_) => 'step 2 was refused',
          confirm: (_) async => asked = true,
        );
        expect(outcome.status, AgentProposalStatus.failed);
        expect(outcome.refusal, 'step 2 was refused');
        expect(outcome.error, isNull);
        expect(asked, isFalse);
        expect(d.sections[idLocal]!.categories, isEmpty);
      },
    );

    test(
      'WONEQR51-10f: a proposal that fails is reported, never thrown',
      () async {
        final d = doc();
        final outcome = await AgentPreviewThenApply.run<String>(
          atomically: webworkAtomicOver([d]),
          label: 'Generate content',
          propose: () => Future.error(StateError('no answer')),
          confirm: (_) async => true,
        );
        expect(outcome.status, AgentProposalStatus.failed);
        expect(outcome.error, isA<StateError>());
        expect(outcome.proposal, isNull);
      },
    );

    test('WONEQR51-10g: the agent run and the shell\'s AI actions both go '
        'through the mechanism, and neither keeps a second one', () {
      // The agent run is tom_core_agent_tools' AgentRun, itself a proposal
      // under AgentPreviewThenApply; the shell drives it and opens no group of
      // its own beside it.
      final agent = File(
        '${findWebworkRepoRoot().path}/tom_webwork_ui/lib/src/ai/agent_run.dart',
      ).readAsStringSync();
      expect(agent, contains('AgentRun.execute'));
      expect(
        agent,
        isNot(contains('runGroup')),
        reason: 'the run opens no group of its own beside the mechanism',
      );
      final actions = File(
        '${findWebworkRepoRoot().path}/tom_webwork_ui/lib/'
        'src/ai/ai_actions.dart',
      ).readAsStringSync();
      expect(actions, contains('AgentPreviewThenApply.run'));
      expect(
        actions,
        isNot(contains('runGroup(')),
        reason:
            'an accepted answer is written inside the mechanism\'s '
            'group, not one of the dialog\'s own',
      );
    });
  });
}
