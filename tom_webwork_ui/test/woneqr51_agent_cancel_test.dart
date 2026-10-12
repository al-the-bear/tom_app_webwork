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
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_testkit/fake_ai_run.dart';

const idRoot = '00000000-0000-4000-8000-0000000051c0';
const idText = '00000000-0000-4000-8000-0000000051c1';
const locator = '/docs/handbook.webwork';

/// A tool-using provider that renames the chapter through the binding and
/// then goes quiet, as a model thinking about its next call does.
class _StallingToolProvider extends WebworkAiProvider {
  int cancels = 0;
  int requests = 0;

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

  Stream<String> _answer(WebworkAiRequest request) {
    requests++;
    final binding = request.toolBinding!;
    late final StreamController<String> controller;
    controller = StreamController<String>(
      onListen: () => unawaited(binding.dispatch(
        'webwork_update_section',
        {'sectionId': idText, 'headline': 'Renamed'},
      )),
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
  WebworkInMemoryDiagnostics log,
}) _harness() {
  final provider = _StallingToolProvider();
  final log = WebworkInMemoryDiagnostics();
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
    ai: WebworkAiController(provider: provider, diagnostics: log),
  );
  final document = WebworkDocument.of(rootId: idRoot, sections: [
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
  ])
    ..markClean();
  app.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: document),
  );
  app.workspace.openSection(locator: locator, sectionId: idText);
  return (app: app, provider: provider, document: document, log: log);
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

/// Mounts, asks the agent, and leaves the run with the model still working
/// and its write already in the document.
Future<void> _startRun(
  WidgetTester tester,
  WebworkAppState app,
) async {
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: app,
      child: const Scaffold(body: SafeArea(child: _ActiveEditor())),
    ),
  ));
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
    expect(h.document.sections[idText]!.headline, 'Renamed',
        reason: 'anti-vacuity: the run had written before it was cancelled');

    await tester.tap(find.byKey(const Key('webwork-agent-run-stop')));
    await tester.pumpAndSettle();

    expect(h.provider.cancels, 1);
    expect(h.document.sections[idText]!.headline, 'Chapter 1');
    expect(h.app.undoFor(locator)!.canUndo, isFalse,
        reason: 'the same rollback a refused step gets: nothing recorded');
    expect(find.text('Cancelled. Nothing the agent did was kept.'),
        findsOneWidget);
    expect(h.app.audit.entries.single.outcome, WebworkAuditOutcome.rolledBack);
    final operations = [for (final e in h.log.events) e.operation];
    expect(operations, contains('ai.request.cancelled'));
    expect(operations, isNot(contains('ai.request.failed')));
  });

  testWidgets('WONEQR51-11b: dismissing the dialog mid-run cancels it too',
      (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    await _startRun(tester, h.app);
    expect(h.document.sections[idText]!.headline, 'Renamed');

    await tester.tapAt(const Offset(4, 4));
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
