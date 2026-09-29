/// woneprpd13 — a run compiles the spliced source (D33 §6.3).
///
/// The splice itself is settled in `tom_webwork_core`. What the controller
/// adds is that it is what a run is handed, that a splice which cannot be made
/// is a refusal rather than a run of half a program, and that a frame comes
/// back counted in the section its line was written in.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'woneprpc108_script_controller_test.dart' show FakeScriptHost;

const idRoot = '00000000-0000-4000-8000-0000000d1301';
const idScript = '00000000-0000-4000-8000-0000000d1302';
const idHelper = '00000000-0000-4000-8000-0000000d1303';
const source = 'int main() {\n'
    '  var a = 1;\n'
    '  var b = a + 1;\n'
    '  return b;\n'
    '}';

WebworkDocument doc() {
  final d = WebworkDocument(rootId: idRoot);
  d.adoptSection(WebworkSection(
    id: idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    children: const [WebworkChild(ref: WebworkRef.section(idScript))],
  ));
  d.adoptSection(WebworkSection(
    id: idScript,
    headline: 'Tidy up',
    type: WebworkSectionType.script,
    content: const {'language': 'dart', 'source': source},
  ));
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
    expect(document.sections[idScript]!.content['source'],
        contains('webwork:embed'));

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
    host.pending!.complete(host.result(
      status: ScriptRunStatus.failed,
      error: const WebworkScriptError('Expected an identifier.', frames: [
        WebworkScriptFrame(line: 3, column: 7),
        WebworkScriptFrame(line: 4),
      ]),
    ));
    await run;

    final frames =
        scripts.resultFor('a.webwork', idScript)!.error!.frames;
    expect(frames.first.sectionId, idHelper);
    expect(frames.first.line, 2);
    expect(frames.first.column, 7);
    expect(frames.last.sectionId, isNull);
    expect(frames.last.line, 3,
        reason: 'the host lost a line when two became one marker');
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
}
