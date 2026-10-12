/// woneqr56 in the shell: the source view shows the §3.1 field-11 anchor and
/// refuses a change to it (S18); the Agent tools settings section edits
/// `agentTools.defaultScope.allowedTypes`, which reaches D31 gate 3 in a run;
/// and the audit viewer names the gate behind a denial.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_testkit/fake_ai_run.dart';

const idRoot = '00000000-0000-4000-8000-0000000056d0';
const idText = '00000000-0000-4000-8000-0000000056d1';
const idTodo = '00000000-0000-4000-8000-0000000056d2';
const locator = '/docs/handbook.webwork';

class _ToolProvider extends WebworkAiProvider {
  List<(String, Map<String, Object?>)> calls = [];
  final List<WebworkAgentToolResult> answers = [];

  @override
  bool get isAvailable => true;

  @override
  String? get unavailableReason => null;

  @override
  WebworkAiCapabilities get capabilities => const WebworkAiCapabilities(
    canComplete: true,
    canEmbed: false,
    canUseTools: true,
    maxContextTokens: 8000,
  );

  @override
  Stream<WebworkAiTrailEvent> run(WebworkAiRequest request) =>
      fakeAiRun(request, _answer(request));

  Stream<String> _answer(WebworkAiRequest request) async* {
    final binding = request.toolBinding!;
    for (final (name, input) in calls) {
      answers.add(await binding.dispatch(name, input));
    }
    yield 'Done.';
  }

  @override
  Future<List<double>> embed(String text) => throw UnsupportedError('no');
}

WebworkDocument _doc() => WebworkDocument.of(
  rootId: idRoot,
  sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: idText)),
        WebworkChild(ref: WebworkRef(sectionId: idTodo)),
      ],
    ),
    WebworkSection(
      id: idText,
      headline: 'Re: plans',
      type: WebworkSectionType.text,
      content: {'format': webworkDocFormat, 'blocks': <Object?>[]},
      source: 'mail:acct/INBOX/42#2',
    ),
    WebworkSection(
      id: idTodo,
      headline: 'Chores',
      type: WebworkSectionType.todo,
    ),
  ],
);

({WebworkAppState app, _ToolProvider provider, WebworkDocument document})
_harness({
  WebworkAgentToolSettings agentTools = WebworkAgentToolSettings.defaults,
}) {
  final provider = _ToolProvider();
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: WebworkInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [WebworkLocalFileSystemStorage()],
    ),
    keys: keys,
    ai: WebworkAiController(
      provider: provider,
      agentToolSettings: agentTools,
      persistAgentToolSettings: (_) async => true,
    ),
    scripts: WebworkScriptController(),
  );
  final document = _doc();
  app.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: document),
  );
  app.workspace.openSection(locator: locator, sectionId: idText);
  return (app: app, provider: provider, document: document);
}

class _ActiveEditor extends StatelessWidget {
  const _ActiveEditor();

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final tab = app.workspace.activeTab;
    if (tab == null) return const SizedBox.shrink();
    return WebworkSectionEditor(tab: tab);
  }
}

void main() {
  group('WONEQR56-1-U the source view and field 11', () {
    test('WONEQR56-1-Ua: the anchor is in the source text, and a change to '
        'it is refused with the model untouched', () {
      final document = _doc();
      final text = webworkSectionSourceText(document.sections[idText]!);
      expect(text, contains('source: "mail:acct/INBOX/42#2"'));

      for (final edited in [
        text.replaceFirst('INBOX/42#2', 'INBOX/43'),
        text.replaceFirst(RegExp(r'source: .*\n'), ''),
      ]) {
        expect(
          () => webworkApplySectionSource(document, idText, edited),
          throwsA(
            isA<WebworkSourceEditRefused>().having(
              (e) => e.reason,
              'reason',
              contains('source anchor'),
            ),
          ),
        );
        expect(document.sections[idText]!.source, 'mail:acct/INBOX/42#2');
      }
    });

    test('WONEQR56-1-Ub: an edit to another field keeps the anchor', () {
      final document = _doc();
      final text = webworkSectionSourceText(document.sections[idText]!);
      webworkApplySectionSource(
        document,
        idText,
        text.replaceFirst('headline: "Re: plans"', 'headline: Plans'),
      );
      expect(document.sections[idText]!.headline, 'Plans');
      expect(document.sections[idText]!.source, 'mail:acct/INBOX/42#2');
    });
  });

  group('WONEQR56-6-U agentTools.defaultScope.allowedTypes in the shell', () {
    Future<void> mountSettings(WidgetTester tester, WebworkAppState app) async {
      await tester.pumpWidget(
        MaterialApp(
          home: WebworkAppScope(
            state: app,
            child: const Scaffold(
              body: SingleChildScrollView(
                child: WebworkAgentToolsSettingsSection(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    FilterChip chip(WidgetTester tester, WebworkSectionType type) =>
        tester.widget<FilterChip>(
          find.byKey(Key('webwork-agent-scope-type-${type.name}')),
        );

    testWidgets('WONEQR56-6-Ua: one chip per nameable type; unticking narrows '
        'the default scope, ticking every kind lifts the restriction', (
      tester,
    ) async {
      final h = _harness();
      addTearDown(h.app.dispose);
      await mountSettings(tester, h.app);

      for (final type in WebworkAgentDefaultScope.nameableTypes) {
        expect(chip(tester, type).selected, isTrue, reason: type.name);
      }
      expect(
        find.byKey(const Key('webwork-agent-scope-type-password')),
        findsNothing,
      );

      await tester.tap(find.byKey(const Key('webwork-agent-scope-type-todo')));
      await tester.pumpAndSettle();
      final narrowed = h.app.ai.agentToolSettings.defaultScope.allowedTypes!;
      expect(narrowed, isNot(contains(WebworkSectionType.todo)));
      expect(narrowed, contains(WebworkSectionType.text));
      expect(
        h.app.ai.mintInvocation().scope.allowedTypes,
        isNot(contains(WebworkSectionType.todo)),
      );
      expect(chip(tester, WebworkSectionType.todo).selected, isFalse);

      await tester.tap(find.byKey(const Key('webwork-agent-scope-type-todo')));
      await tester.pumpAndSettle();
      expect(h.app.ai.agentToolSettings.defaultScope.allowedTypes, isNull);
      expect(h.app.ai.mintInvocation().scope.coversWholeHandle, isTrue);
    });

    testWidgets('WONEQR56-6-Ub: the last kind left cannot be unticked', (
      tester,
    ) async {
      final h = _harness(
        agentTools: const WebworkAgentToolSettings(
          defaultScope: WebworkAgentDefaultScope(
            allowedTypes: {WebworkSectionType.text},
          ),
        ),
      );
      addTearDown(h.app.dispose);
      await mountSettings(tester, h.app);
      expect(chip(tester, WebworkSectionType.text).selected, isTrue);
      expect(chip(tester, WebworkSectionType.text).onSelected, isNull);
      expect(chip(tester, WebworkSectionType.todo).onSelected, isNotNull);
    });

    testWidgets('WONEQR56-6-Uc: a narrowed default scope reaches the run — a '
        'type outside it is E_OUT_OF_SCOPE, and the viewer names gate 3', (
      tester,
    ) async {
      final h = _harness(
        agentTools: const WebworkAgentToolSettings(
          defaultScope: WebworkAgentDefaultScope(
            allowedTypes: {
              WebworkSectionType.container,
              WebworkSectionType.text,
            },
          ),
        ),
      );
      addTearDown(h.app.dispose);
      h.provider.calls = [
        ('webwork_get_section', {'sectionId': idText}),
        ('webwork_update_section', {'sectionId': idTodo, 'headline': 'No'}),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: WebworkAppScope(
            state: h.app,
            child: const Scaffold(body: SafeArea(child: _ActiveEditor())),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-action-ai')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-ai-agent')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('webwork-agent-run-instruction')),
        'Rename the chores',
      );
      await tester.tap(find.byKey(const Key('webwork-agent-run-start')));
      await tester.pumpAndSettle();

      expect(h.provider.answers[0].isError, isFalse);
      expect(
        (h.provider.answers[0].value! as Map)['source'],
        'mail:acct/INBOX/42#2',
        reason: 'the fragment a tool reads carries field 11',
      );
      expect(h.provider.answers[1].toText(), contains('E_OUT_OF_SCOPE'));
      expect(h.provider.answers[1].toText(), contains('gate 3'));
      expect(h.document.sections[idTodo]!.headline, 'Chores');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: WebworkAuditViewer(audit: h.app.audit)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('type-out-of-scope · gate 3'), findsOneWidget);
    });
  });
}
