/// woneprpc108 — a D33 script section runs the way a user runs it, in the
/// build a user installs.
///
/// Every link in this chain is tested somewhere already and the chain is not.
/// `tom_webwork_scripts` proves the host runs a program and composes one undo
/// group; `tom_webwork_ui` proves the controller gates, refuses and holds run
/// state against a fake. Neither can see the three joins between them, and none
/// of the three can be tested from either package:
///
///  1. the composition root **injects the real host** — `tom_webwork_ui` may
///     name neither `tom_webwork_scripts` nor an interpreter (S26, arc
///     section 5 rule 4), so the package that owns the shell cannot host a
///     test that needs one;
///  2. the `script` content view the root registers is the one the shell draws,
///     so pressing Run in the frame bar reaches the body the user is editing;
///  3. the group the host opens on the document is the one the **shell's**
///     per-document `WebworkUndoStack` is recording — which is what makes "one
///     undo entry the user can reverse" a claim rather than a hope.
///
/// It runs a real D4rt program in a real worker isolate. That is the point:
/// the host's own suite already proves the interpreter works, and what is under
/// test here is that this build reaches it at all.
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart'
    show TomTextResourceProvider;
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_scripts/d4rt.dart';

const _locator = '/docs/handbook.webwork.kdbx';
const _idRoot = '00000000-0000-4000-8000-0000000c1091';
const _idScript = '00000000-0000-4000-8000-0000000c1092';
const _idNote = '00000000-0000-4000-8000-0000000c1093';

/// The script that renames a sibling twice.
const _tidyUp =
    '''
  import 'package:webwork/webwork.dart';

  int main() {
    var note = document.require('$_idNote');
    note.headline = 'Renamed once';
    note.headline = 'Renamed twice';
    return document.sections.length;
  }
  ''';

/// A document whose script renames a sibling **twice**, so "one undo entry" is
/// a claim worth checking rather than a tautology.
WebworkDocument _document([String source = _tidyUp]) => WebworkDocument.of(
  rootId: _idRoot,
  sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Handbook',
      type: WebworkBodyKind.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: _idScript)),
        WebworkChild(ref: WebworkRef(sectionId: _idNote)),
      ],
    ),
    WebworkSection(
      id: _idScript,
      headline: 'Tidy up',
      type: WebworkBodyKind.script,
      content: {'language': 'dart', 'source': source},
    ),
    WebworkSection(
      id: _idNote,
      headline: 'Notes',
      type: WebworkBodyKind.richtext,
    ),
  ],
)..markClean();

/// A script that asks for a section the document does not hold, so the DOM
/// refuses it (scriptmarkers1).
const _refusingScript =
    '''
  import 'package:webwork/webwork.dart';

  String main() => document.require('$_idMissing').headline;
  ''';

const _idMissing = '00000000-0000-4000-8000-0000000c1094';

/// A host that accepts a run and never answers.
///
/// Used by the press test, and the reason is the harness rather than the
/// product: a `testWidgets` tap runs in a fake-async zone, and a future created
/// there cannot complete while real isolate work is in flight. A real host
/// therefore leaves a run that neither finishes nor can be torn down. What the
/// press test is about is the *wiring* — the frame bar's menu reaching the
/// controller over the body this root registered — and that answer arrives
/// before any interpreter is involved.
///
/// That a press yields a *finished real run* is therefore not inferred from
/// this test and E1 together: `integration_test/woneprpd146_press_run_test.dart`
/// presses Run on the integration binding, where the clock is real, waits for
/// the real host's verdict and asserts the one undo entry. This test and E1
/// stay because they are fast and fail for different reasons.
class _StalledScriptHost implements WebworkScriptHost {
  final List<WebworkScriptRun> runs = [];

  @override
  bool get isAvailable => true;

  @override
  Future<WebworkScriptResult> run(WebworkScriptRun run) {
    runs.add(run);
    return Completer<WebworkScriptResult>().future;
  }

  @override
  Future<WebworkScriptAnalysis> analyze(WebworkScriptSource source) async =>
      WebworkScriptAnalysis.clean;
}

({WebworkAppState app, WebworkD4rtScriptHost host}) _buildState() {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  // Built by name, which is the whole point: this is the layer that may.
  final host = WebworkD4rtScriptHost();
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    scripts: WebworkScriptController(host: host),
  );
  registerWebworkContentViews(app);
  return (app: app, host: host);
}

Widget _host(WebworkAppState state) => MaterialApp(
  home: WebworkAppScope(
    state: state,
    child: const Scaffold(body: SafeArea(child: WebworkShell())),
  ),
);

Future<({WebworkAppState app, WebworkD4rtScriptHost host, WebworkDocument doc})>
_open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final built = _buildState();
  addTearDown(built.app.dispose);
  addTearDown(built.host.dispose);
  final doc = _document();
  await tester.pumpWidget(_host(built.app));
  built.app.workspace.openDocument(
    WebworkOpenDocument(locator: _locator, document: doc),
  );
  built.app.tabs.openSection(locator: _locator, sectionId: _idScript);
  await tester.pumpAndSettle();
  return (app: built.app, host: built.host, doc: doc);
}

/// Presses Run in the section frame's overflow menu.
Future<void> _press(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('webwork-action-script')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('webwork-script-run')));
  await tester.pump();
}

void main() {
  testWidgets('WONEPRPC108-E1: a script section runs, and its writes are one '
      'undo entry [0923]', (tester) async {
    final open = await _open(tester);

    expect(
      open.app.scripts.isAvailable,
      isTrue,
      reason: 'the root linked a host, so the D32 §1.2 gate is open',
    );
    expect(
      find.byKey(const Key('webwork-script-source')),
      findsOneWidget,
      reason: 'and the root registered a body for the type',
    );

    // Started **inside** `runAsync`. A future created in `testWidgets`'
    // fake-async zone cannot complete while real isolate work is in flight, so
    // a run kicked off by a tap can only be awaited by the fake clock — which
    // is what made the first version of this test hang rather than fail. That
    // is a property of the harness and not of the product, so the tap gets its
    // own test below and this one takes the route that can finish. The two
    // joined — a press that finishes a real run — are the integration test's.
    final result = await tester.runAsync(
      () => open.app.scripts.run(
        document: open.doc,
        locator: _locator,
        section: open.doc.sections[_idScript]!,
      ),
    );
    await tester.pumpAndSettle();

    expect(result, isNotNull, reason: 'the run finished');
    expect(result!.error?.message, isNull);
    expect(result.status, ScriptRunStatus.ok);
    expect(result.value, 3, reason: 'the program saw the whole document');
    expect(open.doc.sections[_idNote]!.headline, 'Renamed twice');
    expect(result.record.mutationCount, 2);

    // Join 3 — the shell's own history, not one the test built.
    final undo = open.app.undoFor(_locator)!;
    expect(
      undo.undoCount,
      1,
      reason:
          'two writes, one entry: the host opens exactly one group and '
          'nothing in the shell wraps it in a second',
    );
    await undo.undo();
    expect(
      open.doc.sections[_idNote]!.headline,
      'Notes',
      reason: 'and a single Undo reverses everything the script did (D33 §5.6)',
    );
  }, timeout: const Timeout(Duration(seconds: 120)));

  testWidgets('WONEPRPC108-E1-B: pressing Run in the frame bar reaches the '
      'controller [0923]', (tester) async {
    // Join 2. The frame bar's menu is `tom_webwork_ui`'s and the body under it
    // is this root's registration, so only a composition root can see that the
    // press lands on the section the user is editing.
    //
    // It asserts that a run *started* and what it carried, not that one
    // finished — see [_StalledScriptHost] for why a real host cannot be
    // pressed from inside `testWidgets` at all, and
    // `integration_test/woneprpd146_press_run_test.dart` for the press that
    // does wait for a real run.
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final keys = WebworkKeyController(
      provider: TomKdbxKeyProvider(),
      store: TomInMemoryKeyStore(),
    );
    final host = _StalledScriptHost();
    final app = WebworkAppState(
      workspace: WebworkWorkspaceController(),
      lifecycle: WebworkLifecycleController(
        keys: keys,
        backends: const [TomLocalFileSystemStorage()],
      ),
      keys: keys,
      scripts: WebworkScriptController(host: host),
    );
    addTearDown(app.dispose);
    // The root's own registration, which is the half `tom_webwork_ui` cannot
    // test: its suite registers a body itself.
    registerWebworkContentViews(app);

    final doc = _document();
    await tester.pumpWidget(_host(app));
    app.workspace.openDocument(
      WebworkOpenDocument(locator: _locator, document: doc),
    );
    app.tabs.openSection(locator: _locator, sectionId: _idScript);
    await tester.pumpAndSettle();

    expect(app.scripts.isRunning(_locator, _idScript), isFalse);
    await _press(tester);

    expect(app.scripts.isRunning(_locator, _idScript), isTrue);
    expect(host.runs, hasLength(1));
    expect(
      host.runs.single.source.sectionId,
      _idScript,
      reason: 'the press acted on the section the frame bar is over',
    );
    expect(host.runs.single.documentLocator, _locator);
  });

  testWidgets('WONEPRPC108-E5: a refused DOM call shows in the result panel '
      'in the root\'s words, not as the DOM\'s developer message '
      '(scriptmarkers1)', (tester) async {
    // The root's texts with the refusal worded unlike the code's English —
    // standing in for another language: the panel can only show these words
    // if the worker resolved the refusal with the texts the host handed it.
    final texts = Map<String, dynamic>.from(
      TomTextResourceProvider.getAppResources().resources,
    );
    final scripts = Map<String, dynamic>.from(
      texts['tom_webwork_scripts'] as Map,
    );
    final dom = Map<String, dynamic>.from(scripts['dom'] as Map);
    dom['noSectionMessage'] = {
      'text': r'Keine Sektion "${id}" in diesem Dokument.',
    };
    scripts['dom'] = dom;
    texts['tom_webwork_scripts'] = scripts;
    TomTextResourceProvider.setAppResourceProvider(
      TomTextResourceProvider.from(texts),
    );

    final built = _buildState();
    addTearDown(built.app.dispose);
    addTearDown(built.host.dispose);
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final doc = _document(_refusingScript);
    await tester.pumpWidget(_host(built.app));
    built.app.workspace.openDocument(
      WebworkOpenDocument(locator: _locator, document: doc),
    );
    built.app.tabs.openSection(locator: _locator, sectionId: _idScript);
    await tester.pumpAndSettle();

    final result = await tester.runAsync(
      () => built.app.scripts.run(
        document: doc,
        locator: _locator,
        section: doc.sections[_idScript]!,
      ),
    );
    // The result is in the bottom panel's Scripts tab (D4 §2.11): opened as
    // the section's Show result opens it.
    built.app.showScriptResult(const WebworkSectionTarget(_locator, _idScript));
    await tester.pumpAndSettle();

    const sentence = 'Keine Sektion "$_idMissing" in diesem Dokument.';
    expect(result!.status, ScriptRunStatus.failed);
    expect(result.error!.message, sentence);
    expect(find.textContaining(sentence), findsOneWidget);
    expect(find.textContaining('No section with id'), findsNothing);
  }, timeout: const Timeout(Duration(seconds: 120)));

  _teardownTests();

  test(
    'WONEPRPC108-E2: the run is labelled with the section headline [0923]',
    () async {
      // D33 §5.6 — "one undo entry, **labelled with the script section's
      // headline**". The label is what a person reads in a history, so it names
      // the thing they ran; the run id stays on the record, where a log can use
      // it.
      //
      // Read through a recorder of its own, because `DefaultUndoManager` exposes
      // counts and no entry list — which is `woneprpd130`, and is why this is the
      // only way to see the label at all today.
      final doc = _document();
      final labels = <String>[];
      doc.recorder = _LabelRecorder(labels);
      final host = WebworkD4rtScriptHost();
      addTearDown(host.dispose);

      final result = await host.run(
        WebworkScriptRun(
          document: doc,
          documentLocator: _locator,
          source: WebworkScriptSource(
            source: const WebworkScriptCodec()
                .scriptFromSection(doc.sections[_idScript]!)
                .source,
            sectionId: _idScript,
          ),
        ),
      );

      expect(result.error?.message, isNull);
      expect(labels, ['Run "Tidy up"']);
      expect(
        result.record.runId,
        isNot('Run "Tidy up"'),
        reason: 'the id is a separate fact, not the label',
      );
      // The shell cannot compute a hash (S26), so the host filled it in — and
      // the D32 §7.6 record identifies the program either way.
      expect(result.record.sourceHash, hasLength(64));
    },
    timeout: const Timeout(Duration(seconds: 120)),
  );

  testWidgets('WONEPRPC108-E3: a build with no host offers nothing, and the '
      'section is still editable [0923]', (tester) async {
    // D32 §1.2 / seam S25 — scripting is present standalone and may be absent
    // embedded, with no code fork. The absence is the affordance being gone,
    // never a control that fails when pressed.
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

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
    );
    addTearDown(app.dispose);
    registerWebworkContentViews(app);

    final doc = _document();
    await tester.pumpWidget(_host(app));
    app.workspace.openDocument(
      WebworkOpenDocument(locator: _locator, document: doc),
    );
    app.tabs.openSection(locator: _locator, sectionId: _idScript);
    await tester.pumpAndSettle();

    expect(app.scripts.isAvailable, isFalse);
    expect(find.byKey(const Key('webwork-action-script')), findsNothing);
    expect(find.byKey(const Key('webwork-script-source')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('webwork-script-source')),
      'int main() => 0;',
    );
    await tester.pump();
    expect(
      const WebworkScriptCodec()
          .scriptFromSection(doc.sections[_idScript]!)
          .source,
      'int main() => 0;',
      reason:
          'D33 §3.7 — the fallback is an editor, not an outage: editing and '
          'saving never depended on being able to run',
    );
  });
}

/// The shipped root releases the isolate it built.
void _teardownTests() {
  testWidgets('WONEPRPC108-E4: the composition root disposes the host it '
      'built [0923]', (tester) async {
    // `WebworkD4rtScriptHost` holds a **resident worker isolate**, and nothing
    // else in the process knows about it. A root that built one and never
    // released it would leak it for the life of the app — silently, because an
    // isolate leak is invisible to a test framework, which is why the host
    // carries `isDisposed` at all.
    final dir = Directory.systemTemp.createTempSync('webwork-c108-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final host = WebworkD4rtScriptHost();

    await tester.pumpWidget(
      WebworkApp(
        auditLog: AgentMemoryAuditLog(),
        aiTransports: (_) => const [],
        secrets: TomInMemorySecretStore(),
        dataDirectory: dir.path,
        scriptHost: host,
      ),
    );
    await tester.pumpAndSettle();
    expect(host.isDisposed, isFalse);

    // Unmounting the root is what a closing window does.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(host.isDisposed, isTrue);
  });
}

/// Records the group labels a document composes.
class _LabelRecorder implements WebworkMutationRecorder {
  _LabelRecorder(this.labels);

  @override
  void recordStoreEdit(WebworkStoreEdit edit) {}

  final List<String> labels;

  @override
  void record(WebworkMutation mutation) =>
      labels.add(webworkResolveText(mutation.label));

  @override
  void recordAnnotation(TomAnnotationEdit edit) =>
      throw UnsupportedError('no annotation is recorded in this test');

  @override
  Future<T> group<T>(ForgeText label, Future<T> Function() body) => body();
}
