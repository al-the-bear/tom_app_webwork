/// woneprpc104 — the §2.4 typed views, reached from a real script.
///
/// The core suite proves the views are projections over the mutation API. This
/// one proves they are *reachable*: that the bridge corpus resolves them, that
/// a script written the way a user writes one can tick a todo and set a cell,
/// and that both land as D2 mutations inside the run's single undo group.
///
/// Both halves are needed, and the second is the one that could fail on its
/// own. A view is useless to a script that cannot name it, and a bridge is the
/// one place in the product where a missing member is a runtime error rather
/// than a compile-time one.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000000101';
const idTodo = '7f3c9e21-2222-4a5b-8c6d-000000000102';
const idSheet = '7f3c9e21-3333-4a5b-8c6d-000000000103';
const idPassword = '7f3c9e21-4444-4a5b-8c6d-000000000104';
const idText = '7f3c9e21-5555-4a5b-8c6d-000000000105';

WebworkDocument sampleDoc() {
  final doc = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Programmable Handbook',
      type: WebworkSectionType.container,
      children: [
        WebworkChild(ref: WebworkRef(sectionId: idTodo)),
        WebworkChild(ref: WebworkRef(sectionId: idSheet)),
        WebworkChild(ref: WebworkRef(sectionId: idPassword)),
        WebworkChild(ref: WebworkRef(sectionId: idText)),
      ],
    ),
    WebworkSection(
      id: idTodo,
      headline: 'Tasks',
      type: WebworkSectionType.todo,
      content: {
        'items': [
          {'id': 'a', 'title': 'Write the views', 'status': 'not-started'},
          {'id': 'b', 'title': 'Bridge them', 'status': 'not-started'},
        ],
      },
    ),
    WebworkSection(
      id: idSheet,
      headline: 'Numbers',
      type: WebworkSectionType.spreadsheet,
      content: {
        'columns': [
          {'key': 'A'},
          {'key': 'B'},
        ],
        'cells': {
          'A1': {'value': 2},
          'B1': {'formula': '=A1*10'},
        },
      },
    ),
    WebworkSection(
      id: idPassword,
      headline: 'Bank',
      type: WebworkSectionType.password,
      content: {'UserName': 'alexis', 'Password': 'hunter2'},
    ),
    WebworkSection(
      id: idText,
      headline: 'Note',
      type: WebworkSectionType.text,
      content: {
        'blocks': [
          {
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'A note.'},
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
  ScriptProfile profile = ScriptProfile.agent,
  WebworkD4rtScriptHost? host,
}) =>
    (host ?? WebworkD4rtScriptHost()).run(WebworkScriptRun(
      document: document,
      source: WebworkScriptSource(
        source: source,
      ),
      profile: profile,
      settings: ScriptingPermissionSet.empty,
    ));

void main() {
  group('WONEPRPC104 a script reaches the typed views', () {
    test('WONEPRPC104-S1: it ticks a todo and writes a cell, in one group '
        '[0922]', () async {
      // The item's headline DONE-WHEN, end to end and in one script — because
      // "each works" and "both land in the one group" are different claims and
      // only the second is about the run.
      final doc = sampleDoc();
      final undo = WebworkUndoStack(doc);
      addTearDown(undo.dispose);
      final host = WebworkD4rtScriptHost();
      addTearDown(host.dispose);

      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

int main() {
  var tasks = document.require('$idTodo').view;
  tasks.complete('a');

  var numbers = document.require('$idSheet').view;
  numbers.setValue('A1', 7);

  return numbers.cell('B1').value;
}
''', host: host);

      expect(result.error?.message, isNull);
      expect(result.status, ScriptRunStatus.ok);
      expect(result.value, 70,
          reason: 'the script read back the dependent it had just caused to '
              'recompute — a view is a live projection, not a snapshot');

      final items = doc.sections[idTodo]!.content['items'] as List;
      expect((items.first as Map)['status'], 'completed');
      final cells = doc.sections[idSheet]!.content['cells'] as Map;
      expect((cells['A1'] as Map)['value'], 7);
      expect((cells['B1'] as Map)['formula'], '=A1*10',
          reason: 'and the computed 70 was never written back (D7 §1.1)');

      expect(result.record.mutationCount, 2,
          reason: 'two body writes — one per view call, no read-modify-write');
      expect(undo.undoCount, 1,
          reason: 'D32 §3.1: the whole run is one composite entry');
      await undo.undo();
      expect((doc.sections[idTodo]!.content['items'] as List).first,
          containsPair('status', 'not-started'));
      expect(
          ((doc.sections[idSheet]!.content['cells'] as Map)['A1'] as Map)['value'],
          2,
          reason: 'one press reversed both');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC104-S2: the view a script gets matches the section type '
        '[0922]', () async {
      final doc = sampleDoc();
      // The user's own path (D35 §4.7): an agent-initiated run's document
      // does not carry a password section at all, which woneprpd137 tests.
      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

List<String> main() {
  var out = <String>[];
  for (var slot in document.root.children.toList()) {
    var section = slot.target;
    out.add(section.type + ':' + section.view.toString());
  }
  return out;
}
''', profile: ScriptProfile.full);

      expect(result.error?.message, isNull);
      final out = (result.value! as List).cast<String>();
      expect(out[0], startsWith('todo:WebworkTodoContentView'));
      expect(out[1], startsWith('spreadsheet:WebworkSheetContentView'));
      expect(out[2], startsWith('password:WebworkPasswordContentView'));
      expect(out[3], startsWith('text:WebworkTextContentView'));
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC104-S3: the password view yields no field value [0922]',
        () async {
      // Two mechanisms, and the test has to reach past the first to be worth
      // anything. The snapshot a run reads withholds a password body entirely
      // (format §7.6), so `fieldNames` is empty inside a run — which is why
      // `content` is asked for too: it is the raw map, and the *only* reason it
      // is empty is the snapshot, not a check the view makes.
      final doc = sampleDoc();
      // The user's path: the password view exists there, and yields no value.
      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

List<String> main() {
  var section = document.require('$idPassword');
  var view = section.view;
  return <String>[
    view.title,
    view.plainText,
    view.isProtected.toString(),
    view.fieldNames.join(','),
    section.content.keys.join(','),
  ];
}
''', profile: ScriptProfile.full);

      expect(result.error?.message, isNull);
      final out = (result.value! as List).cast<String>();
      expect(out[0], 'Bank', reason: 'the title is the whole of what it shows');
      expect(out[1], 'Bank', reason: 'D32 §2.4: plainText is the Title');
      expect(out[2], 'true');
      expect(out[3], isEmpty,
          reason: 'no field names inside a run, because there is no body');
      expect(out[4], isEmpty,
          reason: 'and the raw content map is empty for the same reason — the '
              'exclusion is the shape of the snapshot, not a rule the view '
              'applies');
      for (final secret in const ['hunter2', 'alexis']) {
        expect(out.join(' '), isNot(contains(secret)));
      }
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC104-S4: a todo item reads as the wire strings [0922]',
        () async {
      // The corpus rule already settled for `Section.type`: an enum-valued
      // field is exposed as the string the document itself stores, so a script
      // that reads a status can write it back without a second vocabulary.
      //
      // `in-progress` and `not-started` are chosen deliberately: they are the
      // two statuses whose **wire string differs from the Dart enum name**
      // (`inProgress`, `notStarted`). A test using `blocked` would pass against
      // a bridge that exposed `.name`, because for that member the two
      // spellings coincide — which is exactly the bridge defect this assertion
      // exists to catch.
      final doc = sampleDoc();
      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

List<String> main() {
  var view = document.require('$idTodo').view;
  view.update('b', status: 'in-progress', priority: 'high');
  var item = view.item('b');
  var untouched = view.item('a');
  return <String>[item.id, item.title, item.status, item.priority,
      item.isDone.toString(), untouched.status];
}
''');

      expect(result.error?.message, isNull);
      expect((result.value! as List).cast<String>(),
          ['b', 'Bridge them', 'in-progress', 'high', 'false', 'not-started']);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC104-S5: a range reads computed values row-major [0922]',
        () async {
      // The D34 lowering target. It is read from a script here rather than
      // only from Dart because the bridge is where `range(...)` acquires its
      // four positional arguments, and a lowered expression will arrive that
      // way.
      final doc = sampleDoc();
      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

List<Object> main() {
  var view = document.require('$idSheet').view;
  view.setValue('A2', 5);
  var range = view.range(0, 0, 1, 1);
  return <Object>[range.rowCount, range.columnCount, range.values.toString()];
}
''');

      expect(result.error?.message, isNull);
      final out = result.value! as List;
      expect(out[0], 2);
      expect(out[1], 2);
      expect(out[2], '[[2, 20], [5, null]]');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC104-S6: a text body edits as blocks [0922]', () async {
      final doc = sampleDoc();
      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

String main() {
  var view = document.require('$idText').view;
  view.insertBlock(1, 'paragraph', text: 'Added by a script');
  return view.blocks[1].text;
}
''');

      expect(result.error?.message, isNull);
      expect(result.value, 'Added by a script');
      final blocks = doc.sections[idText]!.content['blocks'] as List;
      expect(blocks, hasLength(2));
      expect((blocks[1] as Map)['type'], 'paragraph');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC104-S7: a failed view write rolls the whole run back [0922]',
        () async {
      // A view raises for a bad id like anything else, and the raise is a
      // script failure rather than a host one — so the group rolls back the
      // write that had already landed.
      final doc = sampleDoc();
      final undo = WebworkUndoStack(doc);
      addTearDown(undo.dispose);

      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

void main() {
  var view = document.require('$idTodo').view;
  view.complete('a');
  view.complete('no-such-item');
}
''');

      expect(result.status, ScriptRunStatus.failed);
      expect(result.record.mutationCount, 1,
          reason: 'what it applied is reported, including a run that then '
              'rolled back');
      expect(result.record.undoEntryId, isNull);
      final items = doc.sections[idTodo]!.content['items'] as List;
      expect((items.first as Map)['status'], 'not-started',
          reason: 'the tick that had landed was reversed');
      expect(undo.canUndo, isFalse);
    }, timeout: const Timeout(Duration(seconds: 90)));
  });
}
