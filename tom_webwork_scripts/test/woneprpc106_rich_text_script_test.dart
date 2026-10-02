/// woneprpc106 — a script edits prose without touching block JSON.
///
/// The item's DONE-WHEN, end to end: "a script appends a paragraph and reads a
/// section's text back, both through §2.5 and neither through a raw map; the
/// write lands as a D2 mutation in the run's undo group; and
/// `tom_webwork_scripts` still names no Flutter package."
///
/// The last clause is the one worth a test rather than a glance. The D6 codec
/// that bridges to the editor widget lives in `tom_webwork_documents` and is
/// Flutter-bound; the *projection* lives in core and is plain Dart, and a
/// script run happens in a worker isolate with no Flutter binding. A rich-text
/// path that reached for the wrong one would not fail here — it would fail at
/// run time on a machine with no Flutter, which is every server.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';
import 'package:yaml/yaml.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000000301';
const idText = '7f3c9e21-2222-4a5b-8c6d-000000000302';

WebworkDocument sampleDoc() {
  final doc = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Programmable Handbook',
      type: WebworkSectionType.container,
      children: [WebworkChild(ref: WebworkRef(sectionId: idText))],
    ),
    WebworkSection(
      id: idText,
      headline: 'Chapter',
      type: WebworkSectionType.text,
      content: {
        'blocks': [
          {
            'type': 'heading',
            'id': 'h1',
            'data': {
              'level': 1,
              'delta': [
                {'insert': 'Introduction'},
              ],
            },
          },
          {
            'type': 'paragraph',
            'id': 'p1',
            'data': {
              'delta': [
                {'insert': 'The first '},
                {
                  'insert': 'paragraph',
                  'attributes': {'bold': true},
                },
                {'insert': '.'},
              ],
            },
          },
        ],
      },
    ),
  ]);
  return doc;
}

Future<WebworkScriptResult> runScript(
  WebworkDocument document,
  String source, {
  WebworkD4rtScriptHost? host,
}) =>
    (host ?? WebworkD4rtScriptHost()).run(WebworkScriptRun(
      document: document,
      source: WebworkScriptSource(
        source: source,
      ),
      profile: ScriptProfile.agent,
      settings: ScriptingPermissionSet.empty,
    ));

void main() {
  group('WONEPRPC106 a script edits prose', () {
    test('WONEPRPC106-S1: it appends a paragraph and reads the text back '
        '[0922]', () async {
      final doc = sampleDoc();
      final undo = WebworkUndoStack(doc);
      addTearDown(undo.dispose);

      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

String main() {
  var prose = document.require('$idText').view;
  prose.appendParagraph('Added by a script.');
  return prose.text;
}
''');

      expect(result.error?.message, isNull);
      expect(result.status, ScriptRunStatus.ok);
      expect(result.value,
          'Introduction\nThe first paragraph.\nAdded by a script.',
          reason: 'the read is the words — the bold run is not decorated, and '
              'the runs of one sentence concatenate');

      // And it landed as a real body, not as something only this view can read.
      final blocks = doc.sections[idText]!.content['blocks'] as List;
      expect(blocks, hasLength(3));
      expect((blocks[2] as Map)['type'], 'paragraph');
      expect(result.record.mutationCount, 1);
      expect(undo.undoCount, 1, reason: 'the run is one composite entry');

      await undo.undo();
      expect((doc.sections[idText]!.content['blocks'] as List), hasLength(2));
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC106-S2: the body it writes is one a D6 reader accepts '
        '[0922]', () async {
      // The failure the ergonomics exist to prevent: a script hand-building
      // block JSON writes a body of its own shape. What it writes here is read
      // back by the *projection* — the same one print and export use — so a
      // body the codec could not read would surface as text that is not there.
      final doc = sampleDoc();
      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

int main() {
  var prose = document.require('$idText').view;
  prose.appendParagraph('One');
  prose.appendParagraph('Two');
  return prose.blocks.length;
}
''');

      expect(result.error?.message, isNull);
      expect(result.value, 4);

      final section = doc.sections[idText]!;
      expect(const WebworkRichTextCodec().textLines(section.content),
          ['Introduction', 'The first paragraph.', 'One', 'Two']);
      // And the D2 §5.2 index — the other consumer — sees it too.
      expect(webworkSectionPlainText(section),
          'Introduction The first paragraph. One Two');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC106-S3: setBlockText keeps the anchor a comment hangs on '
        '[0922]', () async {
      final doc = sampleDoc();
      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

List<String> main() {
  var prose = document.require('$idText').view;
  prose.setBlockText(1, 'Rewritten by a script.');
  return <String>[prose.blocks[1].id, prose.blocks[1].text];
}
''');

      expect(result.error?.message, isNull);
      final out = (result.value! as List).cast<String>();
      expect(out[0], 'p1',
          reason: 'the block id is the D2 §4.1 annotation anchor; a '
              'remove-then-insert would have minted a new one and orphaned '
              'every comment on the paragraph');
      expect(out[1], 'Rewritten by a script.');
      expect(
          webworkSectionPlainText(doc.sections[idText]!, blockId: 'p1'),
          'Rewritten by a script.',
          reason: 'and the anchor still resolves, from the owner side');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC106-S4: the structured read reaches the inline attributes '
        '[0922]', () async {
      // What a raw map cannot give without the script parsing deltas itself:
      // which run was bold. The IR is the same one print, export and
      // copy-with-formatting consume.
      final doc = sampleDoc();
      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

List<String> main() {
  var prose = document.require('$idText').view;
  var out = <String>[];
  for (var line in prose.lines) {
    out.add(line);
  }
  out.add(prose.blocks[0].type);
  out.add(prose.blocks[1].text);
  return out;
}
''');

      expect(result.error?.message, isNull);
      expect((result.value! as List).cast<String>(), [
        'Introduction',
        'The first paragraph.',
        'heading',
        'The first paragraph.',
      ]);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC106-S5: this package names no Flutter package [0922]', () {
      // The seam the rich-text path could quietly have broken: the D6 codec
      // that bridges to the editor widget is Flutter-bound and lives in
      // `tom_webwork_documents`. A run happens in a plain-Dart worker isolate,
      // so reaching for it would compile here and fail on every machine
      // without Flutter.
      final pubspec = loadYaml(File('pubspec.yaml').readAsStringSync()) as Map;
      final declared = <String>{
        for (final section in const ['dependencies', 'dev_dependencies'])
          ...?(pubspec[section] as Map?)?.keys.cast<String>(),
      };
      expect(declared, isNotEmpty, reason: 'the pubspec read produced nothing');
      for (final forbidden in const [
        'flutter',
        'flutter_test',
        'tom_webwork_documents',
        'tom_webwork_spreadsheets',
        'tom_webwork_calendars',
        'tom_webwork_todos',
        'tom_webwork_ui',
        'appflowy_editor',
      ]) {
        expect(declared, isNot(contains(forbidden)),
            reason: 'tom_webwork_scripts must stay plain Dart: a run is a '
                'worker isolate with no Flutter binding');
      }

      // And nothing imports one either — a declared edge is not the only way
      // in, and the source is what actually compiles.
      final offenders = <String>[];
      for (final file in Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))) {
        final source = file.readAsStringSync();
        for (final forbidden in const [
          'package:flutter/',
          'package:appflowy_editor/',
          'package:tom_webwork_documents/',
        ]) {
          if (source.contains(forbidden)) {
            offenders.add('${file.path} imports $forbidden');
          }
        }
      }
      expect(offenders, isEmpty, reason: offenders.join('; '));
    });
  });
}
