/// woneprpd13 — a run compiles the spliced source (D33 §6.3).
///
/// The splice itself is settled in `tom_webwork_core`. What the controller
/// adds is that it is what a run is handed, that a splice which cannot be made
/// is a refusal rather than a run of half a program, and that a frame comes
/// back counted in the section its line was written in — and that activating
/// such a frame opens that section as its own tab, with the caret on the line
/// (woneprpd152).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'woneprpc108_script_controller_test.dart' show FakeScriptHost;

const idRoot = '00000000-0000-4000-8000-0000000d1301';
const idScript = '00000000-0000-4000-8000-0000000d1302';
const idHelper = '00000000-0000-4000-8000-0000000d1303';
const source =
    'int main() {\n'
    '  var a = 1;\n'
    '  var b = a + 1;\n'
    '  return b;\n'
    '}';

WebworkDocument doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef.section(idScript))],
    ),
    WebworkSection(
      id: idScript,
      headline: 'Tidy up',
      type: WebworkSectionType.script,
      content: const {'language': 'dart', 'source': source},
    ),
  ]);
  return d;
}

void main() {
  test('WONEPRPD13-S1: after a helper is extracted, the run is handed the '
      'program it had before', () async {
    final host = FakeScriptHost();
    final scripts = WebworkScriptController(host: host);
    addTearDown(scripts.dispose);
    final document = doc();
    webworkExtractSelection(
      host: document.sections[idScript]!,
      selection: const WebworkLineRange(2, 2),
      target: WebworkSectionType.script,
      newSectionId: idHelper,
      newId: () => 'n',
    );
    expect(
      document.sections[idScript]!.content['source'],
      contains('webwork:embed'),
    );

    final run = scripts.run(
      document: document,
      locator: 'a.webwork',
      section: document.sections[idScript]!,
    );
    await Future<void>.delayed(Duration.zero);
    expect(host.runs.single.source.source, source);
    host.finish();
    await run;
  });

  test('WONEPRPD13-S2: a frame in a spliced section names that section and '
      'its own line', () async {
    final host = FakeScriptHost();
    final scripts = WebworkScriptController(host: host);
    addTearDown(scripts.dispose);
    final document = doc();
    webworkExtractSelection(
      host: document.sections[idScript]!,
      selection: const WebworkLineRange(2, 2),
      target: WebworkSectionType.script,
      newSectionId: idHelper,
      newId: () => 'n',
    );
    final run = scripts.run(
      document: document,
      locator: 'a.webwork',
      section: document.sections[idScript]!,
    );
    await Future<void>.delayed(Duration.zero);
    host.pending!.complete(
      host.result(
        status: ScriptRunStatus.failed,
        error: const WebworkScriptError(
          'Expected an identifier.',
          frames: [
            WebworkScriptFrame(line: 3, column: 7),
            WebworkScriptFrame(line: 4),
          ],
        ),
      ),
    );
    await run;

    final frames = scripts.resultFor('a.webwork', idScript)!.error!.frames;
    expect(frames.first.sectionId, idHelper);
    expect(frames.first.line, 2);
    expect(frames.first.column, 7);
    expect(frames.last.sectionId, isNull);
    expect(
      frames.last.line,
      3,
      reason: 'the host lost a line when two became one marker',
    );
  });

  test('WONEPRPD13-S3: a script that embeds itself is not run, and the '
      'refusal says why', () async {
    final host = FakeScriptHost();
    final scripts = WebworkScriptController(host: host);
    addTearDown(scripts.dispose);
    final document = doc();
    document.updateContent(idScript, {
      'language': 'dart',
      'source': '// webwork:embed #$idScript',
    });

    final result = await scripts.run(
      document: document,
      locator: 'a.webwork',
      section: document.sections[idScript]!,
    );
    expect(result, isNull);
    expect(host.runs, isEmpty);
    expect(scripts.pendingNotice, contains('embeds itself'));
  });

  testWidgets(
    'WONEPRPD152-1: activating a frame in a spliced section opens that '
    'section as its own tab, caret on its own line [1001]',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final host = FakeScriptHost();
      final keys = WebworkKeyController(
        provider: WebworkKeyProvider(),
        store: TomInMemoryKeyStore(),
      );
      final state = WebworkAppState(
        workspace: WebworkWorkspaceController(),
        lifecycle: WebworkLifecycleController(
          keys: keys,
          backends: const [TomLocalFileSystemStorage()],
        ),
        keys: keys,
        scripts: WebworkScriptController(host: host),
      );
      addTearDown(state.dispose);
      state.registry.register(
        WebworkSectionType.script,
        (context, data) => WebworkScriptSectionBody(
          key: ValueKey(data.section.id),
          data: data,
        ),
      );
      final document = doc();
      webworkExtractSelection(
        host: document.sections[idScript]!,
        selection: const WebworkLineRange(2, 3),
        target: WebworkSectionType.script,
        newSectionId: idHelper,
        newId: () => 'n',
      );
      state.workspace.openDocument(
        WebworkOpenDocument(locator: 'a.webwork', document: document),
      );
      state.workspace.openSection(locator: 'a.webwork', sectionId: idScript);
      await tester.pumpWidget(
        MaterialApp(
          home: WebworkAppScope(
            state: state,
            child: const Scaffold(body: SafeArea(child: WebworkShell())),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('webwork-action-script')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-script-run')));
      await tester.pump();
      // Spliced line 3 is the helper's second line ("var b = a + 1;").
      host.pending!.complete(
        host.result(
          status: ScriptRunStatus.failed,
          error: const WebworkScriptError(
            'Expected an identifier.',
            frames: [WebworkScriptFrame(line: 3, column: 7)],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final frame = state.scripts
          .resultFor('a.webwork', idScript)!
          .error!
          .frames
          .single;
      expect(frame.sectionId, idHelper);

      await tester.tap(find.byKey(const Key('webwork-script-frame-0')));
      await tester.pumpAndSettle();

      expect(
        state.workspace.activeTab?.sectionId,
        idHelper,
        reason: 'the frame opened the section it was written in',
      );
      final helperSource = const WebworkScriptCodec()
          .scriptFromContent(document.sections[idHelper]!.content)
          .source;
      final field = tester
          .widgetList<TextField>(find.byKey(const Key('webwork-script-source')))
          .singleWhere((f) => f.controller!.text == helperSource);
      final lines = helperSource.split('\n');
      final expected =
          lines
              .take(frame.line - 1)
              .fold<int>(0, (sum, line) => sum + line.length + 1) +
          (frame.column! - 1);
      expect(
        field.controller!.selection.baseOffset,
        expected,
        reason: 'the caret is on the helper\'s own line, not the marker',
      );
    },
  );
}
