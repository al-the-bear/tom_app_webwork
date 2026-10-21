/// woneprpd13 — D5 §2's whole matrix, and §3's inline and reference.
///
/// Three properties carry the file. Every row of the matrix is either
/// performed or refused **with its reason**, and the test walks all of them
/// rather than the ones somebody thought of. Inline is the **inverse** of
/// extraction, so extract-then-inline returns the body it started from. And
/// each operation is one undo entry that leaves nothing behind.
library;

import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idHost = '11111111-1111-4111-8111-111111111111';
const idNew = '22222222-2222-4222-8222-222222222222';
const idOther = '33333333-3333-4333-8333-333333333333';

Map<String, Object?> paragraph(String id, String text) => {
      'id': id,
      'type': 'paragraph',
      'data': {
        'delta': [
          {'insert': text},
        ],
      },
    };

Map<String, Object?> bodyOf(WebworkSectionType type) => switch (type) {
      WebworkSectionType.text => {
          'format': webworkDocFormat,
          'blocks': [
            paragraph('b1', 'Kickoff 2026-08-10'),
            paragraph('b2', 'Review 2026-08-17'),
            paragraph('b3', 'No date here'),
          ],
        },
      WebworkSectionType.spreadsheet => {
          'columns': [
            {'key': 'A', 'width': 80.0},
            {'key': 'B'},
            {'key': 'C'},
          ],
          'cells': {
            'A1': {'value': 'Rent'},
            'B1': {'value': 10},
            'A2': {'value': 'Food'},
            'B2': {'value': 20},
            'B3': {'formula': '=B1+B2'},
            'C1': {'formula': '=B1*2'},
            'C3': {'formula': '=SUM(B1:B2)+C1'},
          },
        },
      WebworkSectionType.todo => {
          'items': [
            {'id': 'i1', 'title': 'Write', 'status': 'not-started'},
            {
              'id': 'i2',
              'title': 'Ship',
              'status': 'completed',
              'due': '2026-08-10',
            },
          ],
        },
      WebworkSectionType.calendar => {
          'appointments': [
            {
              'id': 'a1',
              'title': 'Standup',
              'allDay': true,
              'start': '2026-08-10',
              'end': '2026-08-10',
            },
            {
              'id': 'a2',
              'title': 'Offsite',
              'allDay': true,
              'start': '2026-08-12',
              'end': '2026-08-13',
              'location': 'Lisbon',
            },
          ],
        },
      WebworkSectionType.script => {
          'language': 'dart',
          'source': 'int main() {\n'
              '  var a = 1;\n'
              '  var b = a + 1;\n'
              '  return b;\n'
              '}',
        },
      _ => const {},
    };

WebworkSelection? selectionOf(WebworkSectionType type) => switch (type) {
      WebworkSectionType.text => const WebworkBlockRange(0, 2),
      WebworkSectionType.spreadsheet =>
        WebworkCellRange(CellRect.parse('A1:B2')),
      WebworkSectionType.todo => const WebworkItemSelection(['i2']),
      WebworkSectionType.calendar =>
        const WebworkAppointmentSelection(['a1']),
      WebworkSectionType.container => const WebworkChildRange(0, 1),
      WebworkSectionType.script => const WebworkLineRange(2, 2),
      _ => null,
    };

WebworkDocument documentWith(
  WebworkSectionType type, {
  Map<String, Object?>? content,
}) {
  final document = WebworkDocument(rootId: idRoot)
    ..attachSection(WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [const WebworkChild(ref: WebworkRef.section(idHost))],
    ))
    ..attachSection(WebworkSection(
      id: idHost,
      headline: 'Host',
      type: type,
      content: content ?? bodyOf(type),
      children: type == WebworkSectionType.container
          ? [
              const WebworkChild(ref: WebworkRef.section(idOther)),
              const WebworkChild(
                ref: WebworkRef.section('44444444-4444-4444-8444-444444444444'),
                alias: 'Second',
              ),
            ]
          : null,
    ));
  if (type == WebworkSectionType.container) {
    document
      ..attachSection(WebworkSection(
        id: idOther,
        headline: 'First child',
        type: WebworkSectionType.text,
      ))
      ..attachSection(WebworkSection(
        id: '44444444-4444-4444-8444-444444444444',
        headline: 'Second child',
        type: WebworkSectionType.text,
      ));
  }
  return document;
}

String Function() counter([String prefix = 'n']) {
  var next = 0;
  return () => '$prefix${next++}';
}

WebworkExtraction extract(
  WebworkDocument document,
  WebworkSectionType target, {
  WebworkSelection? selection,
}) {
  final host = document.sections[idHost]!;
  return webworkExtractSelection(
    host: host,
    selection: selection ?? selectionOf(host.type)!,
    target: target,
    newSectionId: idNew,
    newId: counter(),
  );
}

List<Map<Object?, Object?>> blocksOf(WebworkSection section) => [
      for (final block in section.content['blocks'] as List)
        block as Map<Object?, Object?>,
    ];

void main() {
  group('WONEPRPD13 — the matrix is total', () {
    test('WONEPRPD13-1: every pair is performed or refused with its reason',
        () {
      var performed = 0;
      var refused = 0;
      for (final source in WebworkSectionType.values) {
        final selection = selectionOf(source);
        for (final target in WebworkSectionType.values) {
          final offered = webworkExtractionTargets(source).contains(target);
          final reason = webworkExtractionRefusal(source, target);
          expect(reason == null, offered,
              reason: '${source.name} → ${target.name}: the offer and the '
                  'refusal are one answer');
          // A board and the types with no selection of their own are refused
          // whatever is asked of them.
          final document = documentWith(source);
          final host = document.sections[idHost]!;
          final before = Map<String, Object?>.of(host.content);
          final slots = [...host.children];
          if (offered && selection != null) {
            final result = extract(document, target);
            expect(result.section.type, target,
                reason: '${source.name} → ${target.name}');
            expect(document.sections[idNew], same(result.section));
            expect(
              host.children.where((c) => c.ref.sectionId == idNew && c.embedded),
              hasLength(1),
              reason: '${source.name} → ${target.name}: the host references '
                  'the new part, embedded',
            );
            performed++;
            continue;
          }
          expect(
            () => webworkExtractSelection(
              host: host,
              selection: selection ?? const WebworkItemSelection(['x']),
              target: target,
              newSectionId: idNew,
              newId: counter(),
            ),
            throwsA(isA<WebworkExtractionRefused>()
                .having((e) => e.reason, 'reason', isNotEmpty)),
            reason: '${source.name} → ${target.name} is unlisted',
          );
          expect(host.content, before);
          expect(host.children, slots);
          expect(document.sections.containsKey(idNew), isFalse);
          refused++;
        }
      }
      // text 6, spreadsheet 3, todo 3, calendar 3, container 1, script 2.
      expect(performed, 18);
      expect(refused, WebworkSectionType.values.length *
              WebworkSectionType.values.length -
          18);
    });

    test('WONEPRPD13-2: script and password are refused in both directions, '
        'and the reason says why', () {
      for (final pair in [
        (WebworkSectionType.script, WebworkSectionType.password),
        (WebworkSectionType.password, WebworkSectionType.script),
      ]) {
        expect(webworkExtractionRefusal(pair.$1, pair.$2),
            contains('protected content'));
      }
    });

    test('WONEPRPD13-3: a board refers a card to the section holding its item',
        () {
      final document = documentWith(WebworkSectionType.kanban);
      expect(
        () => webworkExtractSelection(
          host: document.sections[idHost]!,
          selection: const WebworkItemSelection(['i1']),
          target: WebworkSectionType.todo,
          newSectionId: idNew,
          newId: counter(),
        ),
        throwsA(isA<WebworkExtractionRefused>()
            .having((e) => e.reason, 'reason', contains('holds its item'))),
      );
    });
  });

  group('WONEPRPD13 — text blocks', () {
    test('WONEPRPD13-4: verbatim moves the blocks and marks their place', () {
      final document = documentWith(WebworkSectionType.text);
      final result = extract(document, WebworkSectionType.text);
      expect([for (final b in blocksOf(result.section)) b['id']], ['b1', 'b2'],
          reason: 'the blocks keep their ids, which are annotation anchors');
      final left = blocksOf(document.sections[idHost]!);
      expect(left, hasLength(2));
      expect(left.first['type'], webworkEmbedBlockType);
      expect((left.first['data'] as Map)[webworkEmbedRefKey], '#$idNew');
      expect(left.last['id'], 'b3');
      expect(result.section.headline, 'Kickoff 2026-08-10');
      expect(result.section.categories, isEmpty,
          reason: '§1.1: categories start empty, so they inherit');
    });

    test('WONEPRPD13-5: → todo makes one item per block', () {
      final result =
          extract(documentWith(WebworkSectionType.text), WebworkSectionType.todo);
      final items = const WebworkTodoCodec().listFromSection(result.section).items;
      expect([for (final i in items) i.title],
          ['Kickoff 2026-08-10', 'Review 2026-08-17']);
      expect(items.every((i) => i.status == TomTodoStatus.notStarted),
          isTrue);
      expect(items.every((i) => i.due == null), isTrue,
          reason: 'a date in the text is text; nothing is inferred into a '
              'field the selection did not have');
    });

    test('WONEPRPD13-6: → spreadsheet makes one row per block, one cell', () {
      final result = extract(
          documentWith(WebworkSectionType.text), WebworkSectionType.spreadsheet);
      final sheet = const WebworkSheetCodec().sheetFromSection(result.section);
      expect(sheet.cells[CellAddress.parse('A1')]!.value, 'Kickoff 2026-08-10');
      expect(sheet.cells[CellAddress.parse('A2')]!.value, 'Review 2026-08-17');
      expect(sheet.cells, hasLength(2));
    });

    test('WONEPRPD13-7: → spreadsheet turns a table block into rows and cells',
        () {
      final document = documentWith(WebworkSectionType.text, content: {
        'format': webworkDocFormat,
        'blocks': [
          {
            'id': 't',
            'type': 'table',
            'data': {'colsLen': 2, 'rowsLen': 2},
            'children': [
              for (final (r, c, text) in [
                (0, 0, 'Item'),
                (0, 1, 'Cost'),
                (1, 0, 'Rent'),
                (1, 1, '10'),
              ])
                {
                  'id': 'c$r$c',
                  'type': 'table/cell',
                  'data': {'rowPosition': r, 'colPosition': c},
                  'children': [paragraph('p$r$c', text)],
                },
            ],
          },
        ],
      });
      final result = extract(document, WebworkSectionType.spreadsheet,
          selection: const WebworkBlockRange(0, 1));
      final sheet = const WebworkSheetCodec().sheetFromSection(result.section);
      expect(sheet.cells[CellAddress.parse('B1')]!.value, 'Cost');
      expect(sheet.cells[CellAddress.parse('B2')]!.value, 10,
          reason: 'numeric text is a number, as a typed cell would be');
    });

    test('WONEPRPD13-8: → calendar takes the date written in the block', () {
      final result = extract(
          documentWith(WebworkSectionType.text), WebworkSectionType.calendar);
      final all =
          const WebworkCalendarCodec().appointmentsFromSection(result.section);
      expect(all, hasLength(2));
      expect(all.first.allDay, isTrue);
      expect(all.first.start, DateTime.utc(2026, 8, 10));
      expect(all.first.end, all.first.start);
      expect(all.first.title, 'Kickoff 2026-08-10');
    });

    test('WONEPRPD13-9: → calendar refuses a block with no date, naming it, '
        'and writes nothing', () {
      final document = documentWith(WebworkSectionType.text);
      final host = document.sections[idHost]!;
      final before = Map<String, Object?>.of(host.content);
      expect(
        () => extract(document, WebworkSectionType.calendar,
            selection: const WebworkBlockRange(1, 2)),
        throwsA(isA<WebworkExtractionRefused>()
            .having((e) => e.itemIds, 'itemIds', ['2'])
            .having((e) => e.reason, 'reason', contains('needs a date'))),
      );
      expect(host.content, before);
      expect(document.sections.containsKey(idNew), isFalse);
    });

    test('WONEPRPD13-10: → container puts the blocks in one text child', () {
      final document = documentWith(WebworkSectionType.text);
      final result = extract(document, WebworkSectionType.container);
      expect(result.section.children, hasLength(1));
      final child =
          document.resolveRef(result.section.children.single.ref)!;
      expect(child.type, WebworkSectionType.text);
      expect([for (final b in blocksOf(child)) b['id']], ['b1', 'b2']);
    });

    test('WONEPRPD13-11: → script is the plain text, and asks for its editor',
        () {
      final result = extract(
          documentWith(WebworkSectionType.text), WebworkSectionType.script);
      expect(result.section.content['source'],
          'Kickoff 2026-08-10\nReview 2026-08-17');
      expect(result.opensEditor, isTrue,
          reason: '§2 rule 1: a script holds the text, which is not yet Dart');
    });

    test('WONEPRPD13-12: a range spanning an embedded section is refused', () {
      final document = documentWith(WebworkSectionType.text, content: {
        'format': webworkDocFormat,
        'blocks': [
          paragraph('b1', 'Before'),
          {
            'id': 'e',
            'type': webworkEmbedBlockType,
            'data': {webworkEmbedRefKey: '#$idOther'},
          },
        ],
      });
      expect(
        () => extract(document, WebworkSectionType.text,
            selection: const WebworkBlockRange(0, 2)),
        throwsA(isA<WebworkExtractionRefused>()
            .having((e) => e.itemIds, 'itemIds', ['1'])
            .having((e) => e.reason, 'reason', contains('already a part'))),
      );
    });
  });

  group('WONEPRPD13 — spreadsheet range', () {
    Object? valueAt(WebworkSection section, String a1) =>
        formulaValueToDart(
            webworkSheetEngine(section).valueOf(CellAddress.parse(a1)));

    test('WONEPRPD13-13: verbatim keeps every formula pointing at the same '
        'cells, on both sides', () {
      final document = documentWith(WebworkSectionType.spreadsheet);
      final host = document.sections[idHost]!;
      final before = {
        for (final a1 in ['B3', 'C1', 'C3']) a1: valueAt(host, a1),
      };
      expect(before, {'B3': 30, 'C1': 20, 'C3': 50});

      final result = extract(document, WebworkSectionType.spreadsheet,
          selection: WebworkCellRange(CellRect.parse('B1:B3')));

      final moved = const WebworkSheetCodec().sheetFromSection(result.section);
      expect(moved.cells[CellAddress.parse('A3')]!.formula, '=A1+A2',
          reason: 'rebased to A1: B1:B3 is now A1:A3');
      expect(valueAt(result.section, 'A3'), 30);

      final left = const WebworkSheetCodec().sheetFromSection(host);
      expect(left.cells[CellAddress.parse('B1')]!.ref,
          const WebworkRef.section(idNew),
          reason: 'the section cell holds the place');
      expect(left.cells[CellAddress.parse('C1')]!.formula, "='#$idNew'!A1*2");
      expect(left.cells[CellAddress.parse('C3')]!.formula,
          "=SUM('#$idNew'!A1:A2)+C1");
      expect(valueAt(host, 'C1'), before['C1']);
      expect(valueAt(host, 'C3'), before['C3']);
    });

    test('WONEPRPD13-14: a formula that reads a cell left behind reads it '
        'through a cross-section reference', () {
      final document = documentWith(WebworkSectionType.spreadsheet);
      final host = document.sections[idHost]!;
      final result = extract(document, WebworkSectionType.spreadsheet,
          selection: WebworkCellRange(CellRect.parse('C1:C1')));
      final moved = const WebworkSheetCodec().sheetFromSection(result.section);
      expect(moved.cells[CellAddress.parse('A1')]!.formula,
          "='#$idHost'!B1*2");
      expect(valueAt(result.section, 'A1'), 20);
      expect(valueAt(host, 'C3'), 50,
          reason: 'and C3, which read C1, now reads it in the new sheet');
    });

    test('WONEPRPD13-15: a range read half from inside is refused', () {
      final document = documentWith(WebworkSectionType.spreadsheet);
      expect(
        () => extract(document, WebworkSectionType.spreadsheet,
            selection: WebworkCellRange(CellRect.parse('B1:B1'))),
        throwsA(isA<WebworkExtractionRefused>()
            .having((e) => e.itemIds, 'itemIds', contains('C3'))
            .having((e) => e.reason, 'reason', contains('partly inside'))),
      );
    });

    test('WONEPRPD13-16: column widths travel with their columns', () {
      final result = extract(
          documentWith(WebworkSectionType.spreadsheet),
          WebworkSectionType.spreadsheet);
      final moved = const WebworkSheetCodec().sheetFromSection(result.section);
      expect(moved.columns.first.width, 80.0);
    });

    test('WONEPRPD13-17: → text is a table of computed values', () {
      final result = extract(
          documentWith(WebworkSectionType.spreadsheet), WebworkSectionType.text);
      final projected =
          const WebworkRichTextCodec().project(result.section.content);
      expect(projected.single, isA<WebworkTableBlock>());
      expect((projected.single as WebworkTableBlock).rows, [
        ['Rent', '10'],
        ['Food', '20'],
      ]);
    });

    test('WONEPRPD13-18: → todo is one item per row, the first column its '
        'title', () {
      final result = extract(
          documentWith(WebworkSectionType.spreadsheet), WebworkSectionType.todo);
      final items = const WebworkTodoCodec().listFromSection(result.section).items;
      expect([for (final i in items) i.title], ['Rent', 'Food']);
      expect([for (final i in items) i.description], ['10', '20'],
          reason: 'the rest of the row is kept rather than dropped');
    });

    test('WONEPRPD13-19: → todo refuses a row with nothing in its first '
        'column', () {
      expect(
        () => extract(documentWith(WebworkSectionType.spreadsheet),
            WebworkSectionType.todo,
            selection: WebworkCellRange(CellRect.parse('A1:B3'))),
        throwsA(isA<WebworkExtractionRefused>()
            .having((e) => e.itemIds, 'itemIds', ['3'])),
      );
    });
  });

  group('WONEPRPD13 — calendar, container, script', () {
    test('WONEPRPD13-20: calendar verbatim moves the appointment', () {
      final document = documentWith(WebworkSectionType.calendar);
      final result = extract(document, WebworkSectionType.calendar);
      const codec = WebworkCalendarCodec();
      expect([for (final a in codec.appointmentsFromSection(result.section)) a.id],
          ['a1']);
      expect([
        for (final a in codec.appointmentsFromSection(document.sections[idHost]!))
          a.id,
      ], [
        'a2',
      ]);
    });

    test('WONEPRPD13-21: calendar → todo sets due to the start date and names '
        'what a todo cannot hold', () {
      final result = extract(
          documentWith(WebworkSectionType.calendar), WebworkSectionType.todo,
          selection: const WebworkAppointmentSelection(['a1', 'a2']));
      final items = const WebworkTodoCodec().listFromSection(result.section).items;
      expect([for (final i in items) i.due],
          [DateTime.utc(2026, 8, 10), DateTime.utc(2026, 8, 12)]);
      expect(result.lossyItems, ['a2'],
          reason: 'a2 has an end and a location a todo has no field for');
    });

    test('WONEPRPD13-22: calendar → text is one block per appointment, title '
        'and date', () {
      final result = extract(
          documentWith(WebworkSectionType.calendar), WebworkSectionType.text);
      final lines =
          const WebworkRichTextCodec().textLines(result.section.content);
      expect(lines.single, contains('Standup'));
      expect(lines.single, contains('2026-08-10'));
    });

    test('WONEPRPD13-23: container moves the slots, ids and aliases intact, '
        'and takes their place', () {
      final document = documentWith(WebworkSectionType.container);
      final result = extract(document, WebworkSectionType.container,
          selection: const WebworkChildRange(1, 1));
      expect(result.section.children.single.alias, 'Second');
      final host = document.sections[idHost]!;
      expect([for (final c in host.children) c.ref.sectionId],
          [idOther, idNew]);
      expect(host.children.last.embedded, isTrue);
    });

    test('WONEPRPD13-24: script verbatim dedents the lines and leaves a '
        'marker at their indentation', () {
      final document = documentWith(WebworkSectionType.script);
      final result = extract(document, WebworkSectionType.script);
      expect(result.section.content['source'], 'var a = 1;\nvar b = a + 1;');
      expect(result.section.headline, 'var a = 1;');
      expect(
        document.sections[idHost]!.content['source'],
        'int main() {\n'
        '  // webwork:embed #$idNew\n'
        '  return b;\n'
        '}',
      );
    });

    test('WONEPRPD13-25: script → text is one code block, which is prose', () {
      final result = extract(
          documentWith(WebworkSectionType.script), WebworkSectionType.text);
      final block = blocksOf(result.section).single;
      expect(block['type'], 'code');
      expect((block['data'] as Map)['language'], 'dart');
    });

    test('WONEPRPD13-26: a line range spanning an embed marker is refused',
        () {
      final document = documentWith(WebworkSectionType.script);
      extract(document, WebworkSectionType.script);
      expect(
        () => webworkExtractSelection(
          host: document.sections[idHost]!,
          selection: const WebworkLineRange(1, 3),
          target: WebworkSectionType.script,
          newSectionId: idOther,
          newId: counter(),
        ),
        throwsA(isA<WebworkExtractionRefused>()
            .having((e) => e.itemIds, 'itemIds', ['2'])),
      );
    });
  });

  group('WONEPRPD13 — one undo entry', () {
    for (final source in [
      WebworkSectionType.text,
      WebworkSectionType.spreadsheet,
      WebworkSectionType.calendar,
      WebworkSectionType.container,
      WebworkSectionType.script,
    ]) {
      test('WONEPRPD13-27 ${source.name}: undo restores the host and removes '
          'the part', () async {
        final document = documentWith(source);
        final host = document.sections[idHost]!;
        final before = Map<String, Object?>.of(host.content);
        final slots = [...host.children];
        final count = document.sections.length;
        final stack = WebworkUndoStack(document);
        addTearDown(stack.dispose);

        extract(document, webworkExtractionTargets(source).last);
        expect(stack.undoCount, 1);
        await stack.undo();

        expect(host.content, before);
        expect(host.children, slots);
        expect(document.sections, hasLength(count));
      });
    }
  });

  group('WONEPRPD13 — inline is the inverse of extraction', () {
    for (final source in [
      WebworkSectionType.text,
      WebworkSectionType.spreadsheet,
      WebworkSectionType.calendar,
      WebworkSectionType.container,
      WebworkSectionType.script,
    ]) {
      test('WONEPRPD13-28 ${source.name}: extract then inline returns the '
          'body it started from', () {
        final document = documentWith(source);
        final host = document.sections[idHost]!;
        final before = Map<String, Object?>.of(host.content);
        final slots = [...host.children];

        extract(document, source);
        final result = webworkInlineEmbedded(
          host: host,
          ref: const WebworkRef.section(idNew),
          newId: counter('m'),
        );

        expect(host.content, before);
        expect(host.children, slots);
        expect(result.partDeleted, isTrue);
        expect(document.sections.containsKey(idNew), isFalse);
      });
    }

    test('WONEPRPD13-29: todo items come back with their ids', () {
      final document = documentWith(WebworkSectionType.todo);
      final host = document.sections[idHost]!;
      extract(document, WebworkSectionType.todo);
      webworkInlineEmbedded(
        host: host,
        ref: const WebworkRef.section(idNew),
        newId: counter('m'),
      );
      expect([
        for (final i in const WebworkTodoCodec().listFromSection(host).items)
          i.id,
      ], unorderedEquals(['i1', 'i2']));
      expect(host.children, isEmpty);
    });

    test('WONEPRPD13-30: it is one undo entry', () async {
      final document = documentWith(WebworkSectionType.text);
      final host = document.sections[idHost]!;
      extract(document, WebworkSectionType.text);
      final extracted = Map<String, Object?>.of(host.content);
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);

      webworkInlineEmbedded(
        host: host,
        ref: const WebworkRef.section(idNew),
        newId: counter('m'),
      );
      expect(stack.undoCount, 1);
      await stack.undo();

      expect(host.content, extracted);
      expect(document.sections.containsKey(idNew), isTrue,
          reason: '§3.1: undo restores the \$ref and the part');
      expect(host.children.single.ref, const WebworkRef.section(idNew));
    });

    test('WONEPRPD13-31: a copy is inlined under new identity and the part '
        'stays', () {
      final document = documentWith(WebworkSectionType.text);
      final host = document.sections[idHost]!;
      extract(document, WebworkSectionType.text);
      final result = webworkInlineEmbedded(
        host: host,
        ref: const WebworkRef.section(idNew),
        newId: counter('m'),
        mode: WebworkInlineMode.copy,
      );
      expect(result.partDeleted, isFalse);
      expect(document.sections.containsKey(idNew), isTrue);
      expect([for (final b in blocksOf(host)) b['id']], ['m0', 'm1', 'b3']);
      expect([
        for (final b in blocksOf(document.sections[idNew]!)) b['id'],
      ], [
        'b1',
        'b2',
      ]);
    });

    test('WONEPRPD13-32: a part something else still references is kept', () {
      final document = documentWith(WebworkSectionType.text);
      final host = document.sections[idHost]!;
      extract(document, WebworkSectionType.text);
      document.insertChild(idRoot, null, const WebworkRef.section(idNew));
      expect(
        webworkReferenceSites(document: document, sectionId: idNew)
            .map((s) => s.sectionId),
        unorderedEquals([idHost, idRoot]),
      );
      final result = webworkInlineEmbedded(
        host: host,
        ref: const WebworkRef.section(idNew),
        newId: counter('m'),
      );
      expect(result.partDeleted, isFalse);
      expect(document.sections.containsKey(idNew), isTrue);
    });

    test('WONEPRPD13-33: a part of another type is converted by the matrix',
        () {
      final document = documentWith(WebworkSectionType.text);
      final host = document.sections[idHost]!;
      document.attachSection(WebworkSection(
        id: idOther,
        headline: 'Tasks',
        type: WebworkSectionType.todo,
        content: bodyOf(WebworkSectionType.todo),
      ));
      webworkInsertReference(
        host: host,
        ref: const WebworkRef.section(idOther),
        newId: counter('r'),
        blockIndex: 1,
      );
      webworkInlineEmbedded(
        host: host,
        ref: const WebworkRef.section(idOther),
        newId: counter('m'),
      );
      final blocks = blocksOf(host);
      expect([for (final b in blocks) b['type']],
          ['paragraph', 'todo_list', 'todo_list', 'paragraph', 'paragraph']);
    });

    test('WONEPRPD13-34: what cannot be expressed inline is refused, the '
        'part kept, the reason named', () {
      final document = documentWith(WebworkSectionType.text);
      final host = document.sections[idHost]!;
      document.attachSection(WebworkSection(
        id: idOther,
        headline: 'Budget',
        type: WebworkSectionType.spreadsheet,
        content: bodyOf(WebworkSectionType.spreadsheet),
      ));
      webworkInsertReference(
        host: host,
        ref: const WebworkRef.section(idOther),
        newId: counter('r'),
      );
      final before = Map<String, Object?>.of(host.content);
      expect(
        () => webworkInlineEmbedded(
          host: host,
          ref: const WebworkRef.section(idOther),
          newId: counter('m'),
        ),
        throwsA(isA<WebworkInlineRefused>()
            .having((e) => e.reason, 'reason', contains('formulas'))),
      );
      expect(host.content, before);
      expect(document.sections.containsKey(idOther), isTrue);
    });

    test('WONEPRPD13-35: the inline table is total, and a password is never '
        'in it', () {
      for (final host in WebworkSectionType.values) {
        for (final part in WebworkSectionType.values) {
          final reason = webworkInlineRefusal(host: host, part: part);
          if (host == WebworkSectionType.password ||
              part == WebworkSectionType.password) {
            expect(reason, contains('protected content'));
          }
        }
      }
      expect(
          {
            for (final part in WebworkSectionType.values)
              if (webworkInlineRefusal(
                      host: WebworkSectionType.script, part: part) ==
                  null)
                part,
          },
          {WebworkSectionType.script},
          reason: 'only source goes into source');
    });

    test('WONEPRPD13-36: a sheet range that would land on a filled cell is '
        'refused, naming the cell', () {
      final document = documentWith(WebworkSectionType.spreadsheet);
      final host = document.sections[idHost]!;
      extract(document, WebworkSectionType.spreadsheet,
          selection: WebworkCellRange(CellRect.parse('A1:A2')));
      const codec = WebworkSheetCodec();
      final sheet = codec.sheetFromSection(host)
        ..cells[CellAddress.parse('A2')] = FormulaCell.value('in the way');
      codec.storeSheetInSection(host, sheet);
      expect(
        () => webworkInlineEmbedded(
          host: host,
          ref: const WebworkRef.section(idNew),
          newId: counter('m'),
        ),
        throwsA(isA<WebworkInlineRefused>()
            .having((e) => e.itemIds, 'itemIds', ['A2'])),
      );
    });
  });

  group('WONEPRPD13 — reference an existing part', () {
    WebworkDocument linked() {
      final document = documentWith(WebworkSectionType.text);
      document.attachSection(WebworkSection(
        id: idOther,
        headline: 'Appendix',
        type: WebworkSectionType.text,
        content: {
          'format': webworkDocFormat,
          'blocks': [paragraph('x1', 'Appendix text')],
        },
      ));
      return document;
    }

    test('WONEPRPD13-37: nothing moves; the host gains the slot and the '
        'block, as one undo entry', () async {
      final document = linked();
      final host = document.sections[idHost]!;
      final target = Map<String, Object?>.of(
          document.sections[idOther]!.content);
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);

      webworkInsertReference(
        host: host,
        ref: const WebworkRef.section(idOther),
        newId: counter('r'),
        blockIndex: 1,
      );

      expect(document.sections[idOther]!.content, target);
      expect(host.children.single,
          const WebworkChild(ref: WebworkRef.section(idOther), embedded: true));
      expect(blocksOf(host)[1]['type'], webworkEmbedBlockType);
      expect(stack.undoCount, 1);
      await stack.undo();
      expect(host.children, isEmpty);
      expect(blocksOf(host), hasLength(3));
    });

    test('WONEPRPD13-38: a section cannot reference itself', () {
      final document = linked();
      expect(
        () => webworkInsertReference(
          host: document.sections[idHost]!,
          ref: const WebworkRef.section(idHost),
          newId: counter('r'),
        ),
        throwsA(isA<WebworkReferenceRefused>()
            .having((e) => e.cycle, 'cycle', ['Host', 'Host'])),
      );
    });

    test('WONEPRPD13-39: a transitive cycle is refused with the cycle named, '
        'whether the link is a slot or a block', () {
      final document = linked();
      final host = document.sections[idHost]!;
      webworkInsertReference(
        host: host,
        ref: const WebworkRef.section(idOther),
        newId: counter('r'),
      );
      // Host → Appendix through a block. Appendix → Host would close it.
      final before = Map<String, Object?>.of(
          document.sections[idOther]!.content);
      expect(
        () => webworkInsertReference(
          host: document.sections[idOther]!,
          ref: const WebworkRef.section(idHost),
          newId: counter('r'),
        ),
        throwsA(isA<WebworkReferenceRefused>()
            .having((e) => e.cycle, 'cycle', ['Appendix', 'Host', 'Appendix'])
            .having((e) => e.reason, 'reason', contains('embed itself'))),
      );
      expect(document.sections[idOther]!.content, before);
      expect(document.sections[idOther]!.children, isEmpty);

      // The root holds Host in a slot, so Host → Root closes one too.
      expect(
        webworkReferenceCycle(
          host: host,
          ref: const WebworkRef.section(idRoot),
        )!.map((s) => s.headline),
        ['Host', 'Root', 'Host'],
      );
    });

    test('WONEPRPD13-40: a reference that does not resolve is refused', () {
      final document = linked();
      expect(
        () => webworkInsertReference(
          host: document.sections[idHost]!,
          ref: const WebworkRef(
              documentLocator: '../other.webwork', sectionId: idOther),
          newId: counter('r'),
        ),
        throwsA(isA<WebworkReferenceRefused>()
            .having((e) => e.reason, 'reason', contains('does not resolve'))),
      );
    });

    test('WONEPRPD13-41: a reference into another open document resolves '
        'through the resolver', () {
      final document = linked();
      final other = WebworkDocument(rootId: 'r2')
        ..attachSection(WebworkSection(
          id: 'r2',
          headline: 'Handbook',
          type: WebworkSectionType.text,
        ));
      const ref = WebworkRef(documentLocator: 'handbook.webwork', sectionId: 'r2');
      webworkInsertReference(
        host: document.sections[idHost]!,
        ref: ref,
        newId: counter('r'),
        resolver: WebworkOpenDocuments({'handbook.webwork': other}),
      );
      expect(document.sections[idHost]!.children.single.ref, ref);
    });

    test('WONEPRPD13-42: a relative locator is relative to the referencing '
        'document, and a reference into another storage backend is refused '
        '(D3 §2.2)', () {
      expect(
        webworkRelativeLocator(
            from: 'docs/a/plan.webwork', to: 'docs/handbook.webwork'),
        '../handbook.webwork',
      );
      expect(
        webworkRelativeLocator(
            from: 'github:o/r/docs/plan.webwork',
            to: 'github:o/r/docs/b/x.webwork'),
        'b/x.webwork',
      );

      // A local document and a GitHub one have no relative form — and in 1.0
      // no reference either: the pair is refused before anything is written,
      // although the target is open and would resolve.
      final document = linked();
      final other = WebworkDocument(rootId: 'r2')
        ..attachSection(WebworkSection(
          id: 'r2',
          headline: 'Handbook',
          type: WebworkSectionType.text,
        ));
      final resolver = WebworkOpenDocuments({
        'docs/plan.webwork': document,
        'github:o/r/x.webwork': other,
      });
      final written = webworkRelativeLocator(
          from: 'docs/plan.webwork', to: 'github:o/r/x.webwork');
      expect(written, 'github:o/r/x.webwork');
      final before = document.sections[idHost]!.children.length;
      expect(
        () => webworkInsertReference(
          host: document.sections[idHost]!,
          ref: WebworkRef(documentLocator: written, sectionId: 'r2'),
          newId: counter('r'),
          resolver: resolver,
        ),
        throwsA(isA<WebworkReferenceRefused>()
            .having((e) => e.kind, 'kind', WebworkReferenceRefusal.crossBackend)
            .having((e) => e.crossBackend?.holderBackend, 'holder', 'local')
            .having((e) => e.crossBackend?.targetBackend, 'target', 'github')
            .having((e) => e.reason, 'reason', contains('storage backend'))),
      );
      expect(document.sections[idHost]!.children.length, before);
    });
  });

  group('WONEPRPD13 — the formula grammar the rewrite needs (D7 §2.2, §2.3)',
      () {
    test('WONEPRPD13-43: parse and print are inverses', () {
      for (final formula in [
        r'=$A$1+B$2*$C3',
        "='#$idOther'!B2*2",
        "=SUM('../budget.webwork#$idOther'!A1:A9)",
        '=(A1+B1)*C1',
        '=A1-(B1-C1)',
        '=A1-B1-C1',
        '=2^3^2',
        '=(2^3)^2',
        '=-(A1+B1)',
        '=IF(A1>=B1,"a ""quoted"" word",TRUE)',
        '=A1&B1=C1',
        r'=SUM($A1:B$3)',
      ]) {
        expect(formulaSource(FormulaParser.parse(formula)), formula);
      }
    });

    test('WONEPRPD13-44: a dollar sign changes nothing about the value', () {
      final sheet = WebworkSheet(columns: const [], cells: {
        CellAddress.parse('A1'): FormulaCell.value(4),
        CellAddress.parse('B1'): FormulaCell.formula(r'=$A$1*2'),
      });
      expect(SheetEngine(sheet.cells).valueOf(CellAddress.parse('B1')),
          const FormulaNumber(8));
    });

    test('WONEPRPD13-45: a rewrite leaves a cell name inside a string alone',
        () {
      expect(
        rewriteFormulaReferences(
          '="see A1"&A1',
          (reference) => formulaReferenceInSheet(reference, '#x'),
        ),
        "=\"see A1\"&'#x'!A1",
      );
    });

    test('WONEPRPD13-46: a reference into another sheet evaluates, is #REF! '
        'when it does not resolve, and #CYCLE! when it comes back', () {
      final document = documentWith(WebworkSectionType.spreadsheet, content: {
        'columns': const [],
        'cells': {
          'A1': {'formula': "='#$idOther'!A1+1"},
          'A2': {'formula': "='#nowhere'!A1"},
          'A3': {'formula': "='#$idRoot'!A1"},
        },
      });
      document.attachSection(WebworkSection(
        id: idOther,
        headline: 'Other',
        type: WebworkSectionType.spreadsheet,
        content: {
          'columns': const [],
          'cells': {
            'A1': {'value': 41},
            'B1': {'formula': "='#$idHost'!A1"},
          },
        },
      ));
      final host = webworkSheetEngine(document.sections[idHost]!);
      expect(host.valueOf(CellAddress.parse('A1')), const FormulaNumber(42));
      expect(host.valueOf(CellAddress.parse('A2')), FormulaError.ref);
      expect(host.valueOf(CellAddress.parse('A3')), FormulaError.ref,
          reason: 'the target must be a spreadsheet');
      final other = webworkSheetEngine(document.sections[idOther]!);
      expect(other.valueOf(CellAddress.parse('B1')), const FormulaNumber(42));

      // Two sheets that read each other.
      document.updateContent(idOther, {
        'columns': const [],
        'cells': {
          'A1': {'formula': "='#$idHost'!A1"},
        },
      });
      expect(
        webworkSheetEngine(document.sections[idHost]!)
            .valueOf(CellAddress.parse('A1')),
        isA<FormulaError>(),
      );
    });
  });

  group('WONEPRPD13 — splicing (D33 §6.3)', () {
    test('WONEPRPD13-47: extracting a helper leaves a script that compiles as '
        'it did', () {
      final document = documentWith(WebworkSectionType.script);
      final host = document.sections[idHost]!;
      final before = host.content['source'];
      extract(document, WebworkSectionType.script);

      final spliced = webworkSpliceScript(host);
      expect(spliced.source, before);
      expect(spliced.origin(1), const WebworkSplicedLine(idHost, 1));
      expect(spliced.origin(2), const WebworkSplicedLine(idNew, 1));
      expect(spliced.origin(3), const WebworkSplicedLine(idNew, 2));
      expect(spliced.origin(4), const WebworkSplicedLine(idHost, 3),
          reason: 'the host lost a line: two left, one marker arrived');
    });

    test('WONEPRPD13-48: a documentation embed is not spliced', () {
      final document = documentWith(WebworkSectionType.script);
      final host = document.sections[idHost]!;
      extract(document, WebworkSectionType.text);
      expect(webworkSpliceScript(host).source, host.content['source']);
    });

    test('WONEPRPD13-49: a splice cycle fails with the cycle named', () {
      final document = documentWith(WebworkSectionType.script, content: {
        'language': 'dart',
        'source': '// webwork:embed #$idOther',
      });
      document.attachSection(WebworkSection(
        id: idOther,
        headline: 'Helper',
        type: WebworkSectionType.script,
        content: {'language': 'dart', 'source': '// webwork:embed #$idHost'},
      ));
      expect(
        () => webworkSpliceScript(document.sections[idHost]!),
        throwsA(isA<WebworkScriptSpliceRefused>()
            .having((e) => e.cycle, 'cycle', ['Host', 'Helper', 'Host'])),
      );
    });
  });

  group('WONEPRPD13 — a placed embed renders once', () {
    test('WONEPRPD13-50: a text host that holds the reference in a block and '
        'in a slot expands it one time', () {
      final document = documentWith(WebworkSectionType.text);
      extract(document, WebworkSectionType.text,
          selection: const WebworkBlockRange(0, 1));
      final text = webworkRenderClipboard(
        document: document,
        rootId: idHost,
      ).text;
      expect(
        text.split('\n').where((line) => line == 'Kickoff 2026-08-10'),
        hasLength(1),
      );
    });
  });
}
