/// wonetesta22 — two defects the trail and quest-view UI flows found.
///
/// * N1 — a trail record that arrives while the widget tree is locked: closing
///   the D13 §5 dialog cancels its run from the dialog's `dispose`, and the
///   cancellation is recorded at once. The panel used to be told during that
///   finalization, which Flutter refuses, so the session tab kept its running
///   mark for a run that had ended.
/// * N2, N3 — a notice that carries an action (D4 §6.1's *Open*, D13 §8's
///   *Install…*) stayed on screen until it was pressed, covering the status
///   line: Flutter keeps a snack bar with an action unless told otherwise.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_testkit/fake_ai_run.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_core_llm/tom_core_llm.dart';

const _root = '00000000-0000-4000-8000-0000000022a1';
const _text = '00000000-0000-4000-8000-0000000022a2';
const _locator = 'mem:/data/notices.webwork';

/// Records [event] in [trails] when it is disposed — what the §5 dialog's
/// cancellation does.
class _RecordsOnDispose extends StatefulWidget {
  final LlmTrails trails;

  const _RecordsOnDispose(this.trails);

  @override
  State<_RecordsOnDispose> createState() => _RecordsOnDisposeState();
}

class _RecordsOnDisposeState extends State<_RecordsOnDispose> {
  @override
  void dispose() {
    widget.trails.record(
      'default',
      LlmRunFailed(failure: _failure, outcome: LlmRunOutcome.cancelled),
      runId: 'r1',
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _Unavailable extends LlmProvider {
  @override
  String get id => 'unavailable';

  @override
  bool get isAvailable => false;

  @override
  String? get unavailableReason => 'the AI server is not installed yet';

  @override
  LlmCapabilities get capabilities => LlmCapabilities.none;

  @override
  Stream<LlmEvent> run(LlmRequest request) =>
      fakeAiRun(request, Stream.value('unused'));

  @override
  Future<List<double>> embed(String text) async => const [];
}

WebworkAppState _app({WebworkAiController? ai}) {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
    keys: keys,
    ai: ai,
  );
  final document = WebworkDocument.of(rootId: _root, sections: [
    WebworkSection(
      id: _root,
      headline: 'Notes',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: _text))],
    ),
    WebworkSection(id: _text, headline: 'Beds', type: WebworkSectionType.text),
  ]);
  app.workspace
      .openDocument(WebworkOpenDocument(locator: _locator, document: document));
  addTearDown(app.dispose);
  return app;
}

Widget _shell(WebworkAppState app) => MaterialApp(
      home: WebworkAppScope(
        state: app,
        child: const Scaffold(body: WebworkShell()),
      ),
    );

void main() {
  testWidgets('WONETESTA22-N1: a run ended while the tree is locked clears '
      'its running mark, with no error [1012]', (tester) async {
    final trails = LlmTrails()
      ..record('default',
          const LlmRunStarted(purpose: 'summarize', providerId: 'hosted'),
          runId: 'r1');
    final controller = TomAiTrailController(trails: trails);
    addTearDown(controller.dispose);
    Widget host({required bool dialog}) => MaterialApp(
          home: Scaffold(
            body: Column(children: [
              if (dialog) _RecordsOnDispose(trails),
              Expanded(
                child: TomAiTrailView(controller: controller, onClose: () {}),
              ),
            ]),
          ),
        );
    await tester.pumpWidget(host(dialog: true));
    expect(find.byKey(const Key('tom-ai-trail-running-default')),
        findsOneWidget);

    await tester.pumpWidget(host(dialog: false));
    expect(tester.takeException(), isNull);
    await tester.pump();
    expect(find.byKey(const Key('tom-ai-trail-running-default')),
        findsNothing);
    expect(find.byKey(const Key('tom-ai-trail-summary')), findsOneWidget);
  });

  testWidgets('WONETESTA22-N2: the created-section notice offers Open and '
      'times out on its own [1012]', (tester) async {
    final app = _app();
    await tester.pumpWidget(_shell(app));
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(WebworkShell));
    showWebworkCreatedSectionNotice(context, app,
        section: app.workspace.documents[_locator]!.sections[_text]!,
        message: 'Created "Beds".');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-created-section-open')),
        findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-created-section-notice')),
        findsNothing);
  });

  testWidgets('WONETESTA22-N3: the AI notice offering Install times out on '
      'its own; the indicator keeps offering it [1012]', (tester) async {
    final notices = StreamController<String>.broadcast();
    addTearDown(notices.close);
    final ai = WebworkAiController(
      provider: _Unavailable(),
      notices: notices.stream,
      serverInstall: WebworkAiServerInstall(
        isNeeded: () => true,
        explanationUrl: 'https://example.invalid/readme',
        run: (_) async => null,
      ),
    );
    final app = _app(ai: ai);
    await tester.pumpWidget(_shell(app));
    await tester.pumpAndSettle();

    notices.add('The AI server is not installed yet.');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-ai-notice-install')), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-ai-notice')), findsNothing);
    expect(find.byKey(const Key('webwork-ai-indicator')), findsOneWidget);
  });
}


const _failure = LlmFailure(classCode: 'failed', message: 'The run failed.');
