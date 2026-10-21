/// woneqr51 (11) — D35 §7.4 / D13 §2.1: an agent run can be cancelled while
/// the model works.
///
/// The model has already written through a tool call when the user stops it.
/// Cancelling must stop the provider request and roll the run's open groups
/// back — the rollback a refused step gets — and is logged as a cancellation,
/// never as a failure. Dismissing the dialog is the same act.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_testkit/fake_ai_run.dart';
import 'package:tom_core_llm/tom_core_llm.dart';

import 'support/ai_run_host.dart';

const idRoot = '00000000-0000-4000-8000-0000000051c0';
const idText = '00000000-0000-4000-8000-0000000051c1';
const locator = '/docs/handbook.webwork';

/// A tool-using provider that renames the chapter through the binding and
/// then goes quiet, as a model thinking about its next call does.
class _StallingToolProvider extends LlmProvider {
  @override
  String get id => 'stalling-tool-provider';

  int cancels = 0;
  int requests = 0;

  @override
  bool get isAvailable => true;

  @override
  String? get unavailableReason => null;

  @override
  LlmCapabilities get capabilities => const LlmCapabilities(
    canComplete: true,
    canEmbed: false,
    canUseTools: true,
    maxContextTokens: 8000,
  );

  @override
  Stream<LlmEvent> run(LlmRequest request) =>
      fakeAiRun(request, _answer(request));

  Stream<String> _answer(LlmRequest request) {
    requests++;
    final binding = request.toolBinding! as AgentToolBinding;
    late final StreamController<String> controller;
    controller = StreamController<String>(
      onListen: () => unawaited(
        binding.dispatch('webwork_update_section', {
          'sectionId': idText,
          'headline': 'Renamed',
        }),
      ),
      onCancel: () {
        if (!controller.isClosed) cancels++;
      },
    );
    return controller.stream;
  }

  @override
  Future<List<double>> embed(String text) => throw UnsupportedError('no');
}

({
  WebworkAppState app,
  _StallingToolProvider provider,
  WebworkDocument document,
  TomInMemoryDiagnostics log,
})
_harness() {
  final provider = _StallingToolProvider();
  final log = TomInMemoryDiagnostics();
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    ai: WebworkAiController(provider: provider, diagnostics: log),
  );
  final document = WebworkDocument.of(
    rootId: idRoot,
    sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef(sectionId: idText))],
      ),
      WebworkSection(
        id: idText,
        headline: 'Chapter 1',
        type: WebworkSectionType.text,
        content: {'format': webworkDocFormat, 'blocks': <Object?>[]},
      ),
    ],
  )..markClean();
  app.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: document),
  );
  app.workspace.openSection(locator: locator, sectionId: idText);
  return (app: app, provider: provider, document: document, log: log);
}

/// Mounts, asks the agent, and leaves the run with the model still working
/// and its write already in the document.
Future<void> _startRun(WidgetTester tester, WebworkAppState app) async {
  await tester.pumpWidget(
    MaterialApp(
      home: WebworkAppScope(
        state: app,
        child: const Scaffold(body: SafeArea(child: AiRunHost())),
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
    'Rename the chapter',
  );
  await tester.tap(find.byKey(const Key('webwork-agent-run-start')));
  // Not pumpAndSettle: the run shows a spinner until the model finishes.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('WONEQR51-11a: Cancel stops the request and rolls back what the '
      'run wrote, logged as a cancellation', (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    await _startRun(tester, h.app);
    expect(
      h.document.sections[idText]!.headline,
      'Renamed',
      reason: 'anti-vacuity: the run had written before it was cancelled',
    );

    await tester.tap(find.byKey(const Key('webwork-agent-run-stop')));
    await tester.pumpAndSettle();

    expect(h.provider.cancels, 1);
    expect(h.document.sections[idText]!.headline, 'Chapter 1');
    expect(
      h.app.undoFor(locator)!.canUndo,
      isFalse,
      reason: 'the same rollback a refused step gets: nothing recorded',
    );
    expect(
      find.text('Cancelled. Nothing the agent did was kept.'),
      findsOneWidget,
    );
    expect(h.app.audit.entries.single.outcome, AgentAuditOutcome.rolledBack);
    final operations = [for (final e in h.log.events) e.operation];
    expect(operations, contains('ai.request.cancelled'));
    expect(operations, isNot(contains('ai.request.failed')));
  });

  testWidgets('WONEQR51-11b: closing the run\'s session tab mid-run cancels '
      'it too [1019]', (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    await _startRun(tester, h.app);
    expect(h.document.sections[idText]!.headline, 'Renamed');

    // wonetestb22: the run is docked in its session's trail tab; closing the
    // tab is the rejection dismissing the dialog used to be.
    await tester.tap(find.byKey(const Key('webwork-ai-trail-tab-close-chat')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('webwork-agent-run')), findsNothing);
    expect(h.provider.cancels, 1);
    expect(h.document.sections[idText]!.headline, 'Chapter 1');
    expect(h.app.undoFor(locator)!.canUndo, isFalse);
    final operations = [for (final e in h.log.events) e.operation];
    expect(operations, contains('ai.request.cancelled'));
    expect(operations, isNot(contains('ai.request.failed')));
  });
}
