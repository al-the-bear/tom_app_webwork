/// woneqr32 — the script editor's write path normalizes (D33 §2.4).
///
/// The model stores the normalized source, so what the next save writes is
/// what the document holds. The field keeps what the user typed: normalizing
/// under the caret would strip the space a user has just typed at the end of a
/// line, because the editor writes on every keystroke.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-00000000a320';
const idScript = '00000000-0000-4000-8000-00000000a321';

WebworkDocument doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [WebworkChild(ref: WebworkRef(sectionId: idScript))],
    ),
    WebworkSection(
      id: idScript,
      headline: 'Script',
      type: WebworkSectionType.script,
      content: {'language': 'dart', 'source': 'int main() => 1;'},
    ),
  ]);
  d.markClean();
  return d;
}

Future<WebworkDocument> pumpBody(WidgetTester tester) async {
  final document = doc();
  final scope = WebworkRenderScope(
    document: document,
    registry: WebworkContentViewRegistry(),
    resolver: (ref) => document.sections[ref.sectionId],
  );
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: WebworkScriptSectionBody(
        data: WebworkContentViewContext(
          scope: scope,
          section: document.sections[idScript]!,
          mode: WebworkViewMode.rendered,
        ),
      ),
    ),
  ));
  return document;
}

void main() {
  final field = find.byKey(const Key('webwork-script-source'));

  testWidgets('WONEQR32-UI1: the editor stores the normalized source [1002]',
      (tester) async {
    final document = await pumpBody(tester);
    await tester.enterText(field, 'void main() {  \r\n\tprint(1);\t\r\n}\n\n\n');
    await tester.pump();
    expect(document.sections[idScript]!.content['source'],
        'void main() {\n  print(1);\n}\n');
  });

  testWidgets('WONEQR32-UI2: a trailing space typed is not taken back from the '
      'field [1002]', (tester) async {
    final document = await pumpBody(tester);
    await tester.enterText(field, 'final ');
    await tester.pump();
    expect(document.sections[idScript]!.content['source'], 'final');
    expect(tester.widget<TextField>(field).controller!.text, 'final ',
        reason: 'the model is normalized, the caret is left alone');

    await tester.enterText(field, 'final x');
    await tester.pump();
    expect(document.sections[idScript]!.content['source'], 'final x');
    expect(tester.widget<TextField>(field).controller!.text, 'final x');
  });
}
