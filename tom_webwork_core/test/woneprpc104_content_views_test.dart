/// woneprpc104 — the D32 §2.4 typed content views.
///
/// Before these, a script reached a body only as a raw `Map`. Every
/// interesting script is about a *type* — ticking a todo, writing a cell,
/// reading an appointment — so raw-map access made each one a
/// re-implementation of a codec the author cannot see, and it was the only
/// route by which a script could write a body shape the codec would reject.
///
/// What this file pins is the three things a view must be:
///
/// * a **projection**, not a second model — every write is one `updateContent`
///   through the existing DOM sink (S27), and reading back sees it;
/// * **total** over the section types, so a tenth type is a hole rather than a
///   silent nothing;
/// * **honest** about `password`, whose view is thin because the body is not
///   there rather than because a check hides it.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const _idRoot = '00000000-0000-4000-8000-000000000901';
const _idTodo = '00000000-0000-4000-8000-000000000902';
const _idSheet = '00000000-0000-4000-8000-000000000903';
const _idPassword = '00000000-0000-4000-8000-000000000904';
const _idText = '00000000-0000-4000-8000-000000000905';
const _idCalendar = '00000000-0000-4000-8000-000000000906';
const _idKanban = '00000000-0000-4000-8000-000000000907';
const _idScript = '00000000-0000-4000-8000-000000000908';
const _idDataset = '00000000-0000-4000-8000-000000000909';
const _idContainer = '00000000-0000-4000-8000-00000000090a';

WebworkDocument _doc() {
  final d = WebworkDocument(rootId: _idRoot);
  d.attachSection(WebworkSection(
      id: _idRoot, headline: 'Root', type: WebworkSectionType.container));
  d.attachSection(WebworkSection(
    id: _idTodo,
    headline: 'Tasks',
    type: WebworkSectionType.todo,
    content: {
      'items': [
        {'id': 'a', 'title': 'First', 'status': 'not-started'},
        {'id': 'b', 'title': 'Second', 'status': 'in-progress'},
      ],
    },
  ));
  d.attachSection(WebworkSection(
    id: _idSheet,
    headline: 'Numbers',
    type: WebworkSectionType.spreadsheet,
    content: {
      'columns': [
        {'key': 'A'},
        {'key': 'B'},
      ],
      'cells': {
        'A1': {'value': 2},
        'A2': {'value': 3},
        'B1': {'formula': '=A1*10'},
      },
    },
  ));
  d.attachSection(WebworkSection(
    id: _idPassword,
    headline: 'Bank',
    type: WebworkSectionType.password,
    // A body as a *stored* password section has one. Inside a run the snapshot
    // withholds it entirely; here it is present so the test can show that the
    // view never turns it into a value.
    content: {'UserName': 'alexis', 'Password': 'hunter2', 'URL': 'https://b'},
  ));
  d.attachSection(WebworkSection(
    id: _idText,
    headline: 'Note',
    type: WebworkSectionType.text,
    content: {
      'blocks': [
        {
          'type': 'paragraph',
          'id': 'blk1',
          'data': {
            'delta': [
              {'insert': 'Hello '},
              {'insert': 'world'},
            ],
          },
        },
      ],
    },
  ));
  d.attachSection(WebworkSection(
    id: _idCalendar,
    headline: 'Dates',
    type: WebworkSectionType.calendar,
    content: {
      'appointments': [
        {
          'id': 'ap1',
          'title': 'Standup',
          'start': '2026-09-22T09:00:00Z',
          'end': '2026-09-22T09:15:00Z',
        },
      ],
    },
  ));
  d.attachSection(WebworkSection(
    id: _idKanban,
    headline: 'Board',
    type: WebworkSectionType.kanban,
    content: {
      'columns': [
        {
          'name': 'Inbox',
          'manual': true,
          'order': ['#$_idTodo!a'],
        },
        {
          'name': 'Doing',
          'match': {
            'status': ['in-progress'],
          },
        },
        {'name': 'Later', 'manual': true, 'order': <String>[]},
      ],
    },
  ));
  d.attachSection(WebworkSection(
    id: _idScript,
    headline: 'Automation',
    type: WebworkSectionType.script,
    content: {'language': 'dart', 'source': 'int main() => 1;'},
  ));
  d.attachSection(WebworkSection(
    id: _idDataset,
    headline: 'Table',
    type: WebworkSectionType.dataset,
    content: {
      'schema': [
        {'name': 'Name', 'type': 'text'},
        {'name': 'Count', 'type': 'number'},
      ],
      // D25 §2.1 records are flat: `{ id: <uuid>, <column>: <value>, ... }`.
      'records': [
        {
          'id': '11111111-1111-4111-8111-111111111111',
          'Name': 'one',
          'Count': 1,
        },
      ],
    },
  ));
  d.attachSection(WebworkSection(
      id: _idContainer,
      headline: 'Folder',
      type: WebworkSectionType.container));
  d.markClean();
  return d;
}

/// A DOM over [document] whose commands are also recorded, so a test can say
/// *which* write a view made rather than only that the body changed.
({WebworkDom dom, List<WebworkDomCommand> commands}) _dom(
    WebworkDocument document) {
  final commands = <WebworkDomCommand>[];
  final sink = _RecordingSink(WebworkLocalDomSink(document), commands);
  return (dom: WebworkDom(document, sink), commands: commands);
}

class _RecordingSink implements WebworkDomSink {
  _RecordingSink(this._inner, this._commands);

  final WebworkDomSink _inner;
  final List<WebworkDomCommand> _commands;

  @override
  int get mutationCount => _inner.mutationCount;

  @override
  void apply(WebworkDomCommand command) {
    _commands.add(command);
    _inner.apply(command);
  }
}

void main() {
  group('WONEPRPC104 the typed content views', () {
    test('WONEPRPC104-1: the dispatch is total over the section types [0922]',
        () {
      // The failure this prevents is the one the §5.2 extractors and the §7
      // projections were each fixed for: a type absent from the table answers
      // with nothing, which reads exactly like a body that has nothing in it.
      expect(webworkContentViewBuilders.keys.toSet(),
          WebworkSectionType.values.toSet(),
          reason: 'every section type has a view, and no view is registered '
              'for a type that does not exist');

      final document = _doc();
      final dom = _dom(document).dom;
      for (final section in dom.currentDocument.sections) {
        expect(() => section.view, returnsNormally,
            reason: 'section ${section.id} (${section.type.name}) has no view');
      }
    });

    test('WONEPRPC104-2: every view names its own section type [0922]', () {
      final document = _doc();
      final dom = _dom(document).dom;
      final byType = {
        for (final section in dom.currentDocument.sections)
          section.type: section.view.runtimeType,
      };
      expect(byType, {
        WebworkSectionType.container: WebworkBodylessContentView,
        WebworkSectionType.todo: WebworkTodoContentView,
        WebworkSectionType.spreadsheet: WebworkSheetContentView,
        WebworkSectionType.password: WebworkPasswordContentView,
        WebworkSectionType.text: WebworkTextContentView,
        WebworkSectionType.calendar: WebworkCalendarContentView,
        WebworkSectionType.kanban: WebworkKanbanContentView,
        WebworkSectionType.script: WebworkScriptContentView,
        WebworkSectionType.dataset: WebworkDatasetContentView,
      });
    });

    test('WONEPRPC104-3: a todo tick is one updateContent, and reads back '
        '[0922]', () {
      final document = _doc();
      final h = _dom(document);
      final view = h.dom.currentDocument.require(_idTodo).view as WebworkTodoContentView;

      expect(
          view.items.map((i) => i.status.wire), ['not-started', 'in-progress']);
      view.complete('a');

      expect(h.commands, hasLength(1),
          reason: 'one body write, not a read-modify-write of three');
      expect(h.commands.single.kind, WebworkDomCommandKind.updateContent,
          reason: 'S27: a view adds no command kind of its own');
      expect(view.item('a')!.status, TomTodoStatus.completed,
          reason: 'the view is a live projection, so it reads back its own '
              'write');
      expect(document.sections[_idTodo]!.content['items'], isA<List>());
      expect(document.dirty, isTrue);
    });

    test('WONEPRPC104-4: the item a view hands out is detached [0922]', () {
      // A script that could mutate a handed-out item would be writing to the
      // document with no mutation behind it — no event, no inverse, no dirty
      // flag. Two things prevent that, and it is worth being precise about
      // which does the work:
      //
      // 1. **The list is re-parsed on every access.** `_list` builds a fresh
      //    `WebworkTodoList` from the `content` map each time, so the items a
      //    caller receives were never the document's to begin with. This is
      //    what actually guarantees detachment today, and the identity
      //    assertion below is what pins it.
      // 2. `items` copies as well. That is a **second** guard with no
      //    discriminator while (1) holds — removing it leaves this test green —
      //    and it is kept because (1) is a performance property: the obvious
      //    optimisation is to memoise the parse, and the person making it would
      //    have no way to know it was load-bearing.
      final document = _doc();
      final h = _dom(document);
      final view = h.dom.currentDocument.require(_idTodo).view as WebworkTodoContentView;

      expect(identical(view.items.first, view.items.first), isFalse,
          reason: 'each access re-reads the body, so no caller holds the '
              'document\'s own item');

      view.items.first.headline = 'Changed in a copy';

      expect(h.commands, isEmpty);
      expect(view.item('a')!.headline, 'First');
      expect(document.dirty, isFalse);
    });

    test('WONEPRPC104-5: add / update / remove / reorder [0922]', () {
      final document = _doc();
      final h = _dom(document);
      final view = h.dom.currentDocument.require(_idTodo).view as WebworkTodoContentView;

      view.add(id: 'c', title: 'Third', priority: 'high');
      expect(view.items.map((i) => i.id), ['a', 'b', 'c']);
      expect(view.item('c')!.priority, TomTodoPriority.high);

      view.update('c', title: 'Third, renamed', status: 'blocked');
      expect(view.item('c')!.headline, 'Third, renamed');
      expect(view.item('c')!.status, TomTodoStatus.blocked);

      view.reorder(2, 0);
      expect(view.items.map((i) => i.id), ['c', 'a', 'b']);

      view.remove('a');
      expect(view.items.map((i) => i.id), ['c', 'b']);

      expect(h.commands.map((c) => c.kind).toSet(),
          {WebworkDomCommandKind.updateContent},
          reason: 'four edits, four whole-body writes, no second write path');

      expect(() => view.add(id: 'c', title: 'Duplicate'),
          throwsA(isA<WebworkDomException>()));
      expect(
          () => view.update('nope', title: 'x'),
          throwsA(isA<WebworkDomException>()));
      expect(() => view.remove('nope'), throwsA(isA<WebworkDomException>()));
      expect(() => view.reorder(0, 9), throwsA(isA<WebworkDomException>()));
    });

    test('WONEPRPC104-6: a sheet cell reads its COMPUTED value [0922]', () {
      final document = _doc();
      final h = _dom(document);
      final view = h.dom.currentDocument.require(_idSheet).view as WebworkSheetContentView;

      expect(view.cell('A1').value, 2);
      expect(view.cell('B1').raw, '=A1*10',
          reason: 'raw is what is stored — the formula source');
      expect(view.cell('B1').formula, '=A1*10');
      expect(view.cell('B1').value, 20,
          reason: 'and value is what D7 §4 computes, which is never persisted');
      expect(view.cell('Z9').value, isNull,
          reason: 'out of bounds is an empty cell, not an error');
      expect(view.cell('Z9').raw, isEmpty);
    });

    test('WONEPRPC104-7: writing a cell recalculates its dependents [0922]',
        () {
      final document = _doc();
      final h = _dom(document);
      final view = h.dom.currentDocument.require(_idSheet).view as WebworkSheetContentView;

      view.setValue('A1', 5);

      expect(h.commands, hasLength(1));
      expect(h.commands.single.kind, WebworkDomCommandKind.updateContent);
      expect(view.cell('A1').value, 5);
      expect(view.cell('B1').value, 50,
          reason: 'the dependent recomputed — the view builds the engine over '
              'the body it just wrote, so a script sees its own edit');
      // The computed value is not in the document.
      final cells = document.sections[_idSheet]!.content['cells'] as Map;
      expect((cells['B1'] as Map)['formula'], '=A1*10');
      expect((cells['B1'] as Map).containsKey('value'), isFalse,
          reason: 'D7 §1.1 — a computed value is never persisted');
    });

    test('WONEPRPC104-8: formulas, refs and clearing [0922]', () {
      final document = _doc();
      final h = _dom(document);
      final view = h.dom.currentDocument.require(_idSheet).view as WebworkSheetContentView;

      view.setFormula('C1', '=A1+A2');
      expect(view.cell('C1').value, 5);

      view.embedSection('C2', const WebworkRef(sectionId: _idTodo));
      expect(view.cell('C2').ref?.sectionId, _idTodo);
      expect(view.cell('C2').formula, isNull);

      view.clearCell('C1');
      expect(view.cell('C1').raw, isEmpty);

      expect(
          () => view.setFormula('D1', 'A1+1'), throwsA(isA<FormatException>()),
          reason: 'the leading = is required, and is checked where the cell is '
              'built rather than three saves later');
    });

    test('WONEPRPC104-9: a range is 0-based, inclusive, and row-major [0922]',
        () {
      final document = _doc();
      final view = _dom(document).dom.currentDocument.require(_idSheet).view
          as WebworkSheetContentView;

      final range = view.range(0, 0, 1, 1); // A1:B2
      expect(range.rowCount, 2);
      expect(range.columnCount, 2);
      expect(range.values, [
        [2, 20],
        [3, null],
      ]);
      expect(range.map((c) => c.address).toList(), ['A1', 'B1', 'A2', 'B2']);
      expect(() => view.range(1, 0, 0, 0), throwsA(isA<WebworkDomException>()));
    });

    test('WONEPRPC104-10: the password view yields no field value [0922]', () {
      // The section here *does* carry a body, which is the harder case: inside
      // a run the snapshot withholds it, so a view that leaked would leak
      // nothing. Here there is something to leak, and nothing does.
      final document = _doc();
      final h = _dom(document);
      final view =
          h.dom.currentDocument.require(_idPassword).view as WebworkPasswordContentView;

      expect(view.title, 'Bank');
      expect(view.isProtected, isTrue);
      expect(view.fieldNames, {'UserName', 'Password', 'URL'},
          reason: 'names, which is what §2.4 asks for');

      // Every string this surface can produce, and none of them is a value.
      final surfaced = [
        view.title,
        view.plainText,
        view.toString(),
        ...view.fieldNames,
      ].join(' ');
      for (final secret in const ['hunter2', 'alexis', 'https://b']) {
        expect(surfaced, isNot(contains(secret)),
            reason: 'no DOM surface returns a password field value, under any '
                'profile (D32 §5)');
      }

      expect(view.plainText, 'Bank',
          reason: 'D32 §2.4: plainText is the Title only — the one S9 '
              'visitor gives a password section no body text at all');
    });

    test('WONEPRPC104-11: text blocks read and edit [0922]', () {
      final document = _doc();
      final h = _dom(document);
      final view = h.dom.currentDocument.require(_idText).view as WebworkTextContentView;

      expect(view.blocks, hasLength(1));
      expect(view.blocks.single.type, 'paragraph');
      expect(view.blocks.single.id, 'blk1');
      expect(view.blocks.single.text, 'Hello world',
          reason: 'concatenated across delta runs');

      view.insertBlock(1, 'heading', attributes: {'level': 2}, text: 'Title');
      expect(view.blocks, hasLength(2));
      expect(view.blocks[1].type, 'heading');
      expect(view.blocks[1].text, 'Title');
      expect(view.blocks[1].attributes['level'], 2);

      view.embedSection(0, const WebworkRef(sectionId: _idTodo));
      expect(view.blocks.first.type, 'webwork_embed');
      expect(view.blocks.first.attributes['ref'], '#$_idTodo');

      view.removeBlock(0);
      expect(view.blocks.map((b) => b.type), ['paragraph', 'heading']);

      expect(() => view.insertBlock(99, 'paragraph'),
          throwsA(isA<WebworkDomException>()));
      expect(() => view.removeBlock(-1), throwsA(isA<WebworkDomException>()));
      expect(h.commands.map((c) => c.kind).toSet(),
          {WebworkDomCommandKind.updateContent});
    });

    test('WONEPRPC104-12: appointments read and edit, in UTC [0922]', () {
      final document = _doc();
      final h = _dom(document);
      final view =
          h.dom.currentDocument.require(_idCalendar).view as WebworkCalendarContentView;

      expect(view.appointments, hasLength(1));
      expect(view.appointment('ap1')!.title, 'Standup');
      expect(view.appointment('ap1')!.start.isUtc, isTrue);

      view.add(
        id: 'ap2',
        title: 'Review',
        start: DateTime.utc(2026, 9, 22, 14),
        end: DateTime.utc(2026, 9, 22, 15),
        location: 'Room 2',
      );
      expect(view.appointments.map((a) => a.id), ['ap1', 'ap2']);
      expect(view.appointment('ap2')!.location, 'Room 2');

      view.update('ap2',
          title: 'Review, moved',
          start: DateTime.utc(2026, 9, 22, 16),
          end: DateTime.utc(2026, 9, 22, 17));
      expect(view.appointment('ap2')!.title, 'Review, moved');
      expect(view.appointment('ap2')!.start.hour, 16);

      view.remove('ap1');
      expect(view.appointments.map((a) => a.id), ['ap2']);

      expect(
          () => view.add(
              id: 'ap2',
              title: 'dup',
              start: DateTime.utc(2026),
              end: DateTime.utc(2026)),
          throwsA(isA<WebworkDomException>()));
      expect(() => view.remove('nope'), throwsA(isA<WebworkDomException>()));
      expect(h.commands.map((c) => c.kind).toSet(),
          {WebworkDomCommandKind.updateContent});
    });

    test('WONEPRPC104-13: a kanban card moves between manual columns [0922]',
        () {
      final document = _doc();
      final h = _dom(document);
      final view = h.dom.currentDocument.require(_idKanban).view as WebworkKanbanContentView;

      expect(view.columnNames, ['Inbox', 'Doing', 'Later']);
      expect(view.isManualColumn(0), isTrue);
      expect(view.isManualColumn(1), isFalse);
      // The condition's own canonical form, which collapses a one-element
      // list to the scalar — the shape the body stores and the shape a script
      // would write back.
      expect(view.matchOf(1), {'status': 'in-progress'});
      expect(view.orderOf(0), ['#$_idTodo!a']);

      view.moveCard(fromColumn: 0, fromIndex: 0, toColumn: 2, toIndex: 0);
      expect(view.orderOf(0), isEmpty);
      expect(view.orderOf(2), ['#$_idTodo!a']);

      view.renameColumn(2, 'Done');
      expect(view.columnNames, ['Inbox', 'Doing', 'Done']);

      // A condition column's membership follows its match:, so there is no
      // order to move a card into — D8 §7.1 makes that an edit of the todo,
      // which a script makes through the todo view.
      expect(
          () => view.moveCard(
              fromColumn: 2, fromIndex: 0, toColumn: 1, toIndex: 0),
          throwsA(isA<WebworkDomException>()));
      expect(() => view.matchOf(9), throwsA(isA<WebworkDomException>()));
    });

    test('WONEPRPC104-14: script source reads and writes [0922]', () {
      final document = _doc();
      final h = _dom(document);
      final view = h.dom.currentDocument.require(_idScript).view as WebworkScriptContentView;

      expect(view.language, 'dart');
      expect(view.source, 'int main() => 1;');

      view.source = 'int main() => 2;';
      expect(view.source, 'int main() => 2;');
      expect(view.language, 'dart',
          reason: 'the language survives a source write');
      expect(h.commands.single.kind, WebworkDomCommandKind.updateContent);
    });

    test('WONEPRPC104-15: a dataset reads its stored table [0922]', () {
      final document = _doc();
      final view = _dom(document).dom.currentDocument.require(_idDataset).view
          as WebworkDatasetContentView;

      expect(view.wellFormed, isTrue);
      expect(view.sectionBacked, isFalse);
      expect(view.columnNames, ['Name', 'Count']);
      expect(view.rows, [
        {'Name': 'one', 'Count': 1},
      ]);
    });

    test('WONEPRPC104-16: plainText is the search projection, not a second one '
        '[0922]', () {
      // One answer to "what does this section say". A view that derived its own
      // would be a second, and the password rule in particular must not be
      // restated anywhere a later edit could weaken it.
      final document = _doc();
      final dom = _dom(document).dom;
      for (final section in dom.currentDocument.sections) {
        expect(
            section.view.plainText,
            // D32 §2.4: a password view says its Title, and the projection
            // says nothing at all of it.
            section.type == WebworkSectionType.password
                ? section.headline
                : webworkSectionPlainText(section.rawSection),
            reason: '${section.type.name} view derives its own plain text');
      }
    });

    test('WONEPRPC104-17: a view write is undoable as one entry [0922]',
        () async {
      final document = _doc();
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);
      final view =
          _dom(document).dom.currentDocument.require(_idTodo).view as WebworkTodoContentView;

      view.complete('a');
      expect(stack.undoCount, 1,
          reason: 'one body write is one entry — the inverse is the previous '
              'body, which the D2 mutation API already computes');

      await stack.undo();
      expect(view.item('a')!.status, TomTodoStatus.notStarted);
    });
  });
}
