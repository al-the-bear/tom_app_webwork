/// woneprpd81 — which section types have an anchorable unit, decided per type.
///
/// woneprpc67 wired the D2 §4.1 block report for four editors and left the
/// other types on the discarding default, which reads the same whether a type
/// has no unit or nobody got round to it. This file states the answer for
/// every type: five have a unit the projection resolves, four have none, and
/// each "none" is asserted against a fixture that *offers* something a naive
/// reporter might have forwarded — a board column's name and a pinned card's
/// reference, a script's line, a container's child — so the answer is a
/// decision rather than the absence of a lookup.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idBoard = 'd8100000-0000-4000-8000-000000000001';
const idTodo = 'd8100000-0000-4000-8000-000000000002';
const idScript = 'd8100000-0000-4000-8000-000000000003';
const idContainer = 'd8100000-0000-4000-8000-000000000004';
const idDataset = 'd8100000-0000-4000-8000-000000000005';
const idPassword = 'd8100000-0000-4000-8000-000000000006';
const idText = 'd8100000-0000-4000-8000-000000000007';

WebworkSection section(
  String id,
  WebworkSectionType type,
  Map<String, Object?> content, {
  List<WebworkChild> children = const [],
}) => WebworkSection(
  id: id,
  headline: 'Fixture',
  type: type,
  content: content,
  children: children,
);

void main() {
  group('woneprpd81 every type states whether it has an anchorable unit', () {
    test('D81-01: a board resolves neither a column nor a pinned card [0930]',
        () {
      final board = section(idBoard, WebworkSectionType.kanban, {
        'columns': [
          {
            'name': 'Open',
            'match': {'status': 'not-started'},
          },
          {
            'name': 'Focus',
            'manual': true,
            'order': ['#$idTodo!i1'],
          },
        ],
      });
      // The card is a todo in *another* section; D8 §5.4's anchor for it
      // names that section, not the board.
      for (final candidate in ['Open', 'Focus', '#$idTodo!i1', 'i1', '0']) {
        expect(webworkSectionHasBlock(board, candidate), isFalse,
            reason: '$candidate must not anchor on the board');
        expect(webworkSectionPlainText(board, blockId: candidate), isEmpty);
      }
      // …while the todo that owns the card anchors it as its own item.
      final todo = section(idTodo, WebworkSectionType.todo, {
        'items': [
          {'id': 'i1', 'title': 'Ship it', 'status': 'not-started'},
        ],
      });
      expect(webworkSectionHasBlock(todo, 'i1'), isTrue);
      expect(webworkSectionPlainText(todo, blockId: 'i1'), 'Ship it');
    });

    test('D81-02: a script has no unit — a line is a position [0930]', () {
      final script = section(idScript, WebworkSectionType.script, {
        'language': 'dart',
        'source': 'void main() {\n  print(1);\n}\n',
      });
      for (final candidate in ['1', '2', 'main', 'print(1);']) {
        expect(webworkSectionHasBlock(script, candidate), isFalse);
        expect(webworkSectionPlainText(script, blockId: candidate), isEmpty);
      }
      // The whole source still projects — the section anchors, not a line.
      expect(webworkSectionPlainText(script), contains('print(1)'));
    });

    test('D81-03: a container\'s units are sections, anchored as themselves '
        '[0930]', () {
      final container = section(
        idContainer,
        WebworkSectionType.container,
        const {},
        children: const [WebworkChild(ref: WebworkRef(sectionId: idText))],
      );
      expect(webworkSectionHasBlock(container, idText), isFalse);
      expect(webworkSectionHasBlock(container, '0'), isFalse);
      expect(webworkSectionPlainText(container, blockId: idText), isEmpty);
    });

    test('D81-04: a password never anchors a field (D10 §7) [0930]', () {
      final password = section(idPassword, WebworkSectionType.password, {
        'fields': {'UserName': 'alice', 'Password': 'hunter2'},
      });
      for (final field in ['UserName', 'Password', 'URL', 'Notes']) {
        expect(webworkSectionHasBlock(password, field), isFalse);
        expect(webworkSectionPlainText(password, blockId: field), isEmpty);
      }
    });

    test('D81-05: a dataset record is a unit, even with no body to pick it '
        '[0930]', () {
      // The unit exists in the contract now; what is absent in wave 1 is an
      // editor that offers it (D25 is wave 2). The fallback body that draws a
      // dataset today has no selection and so reports nothing — which is a
      // fact about the body, not about the type.
      final dataset = section(idDataset, WebworkSectionType.dataset, {
        'schema': [
          {'name': 'name', 'type': 'text'},
          {'name': 'tier', 'type': 'select'},
        ],
        'records': [
          {'id': '00000000-0000-4000-8000-0000000000e1', 'name': 'Acme', 'tier': 'gold'},
        ],
      });
      expect(webworkSectionHasBlock(dataset, '00000000-0000-4000-8000-0000000000e1'), isTrue);
      expect(webworkSectionPlainText(dataset, blockId: '00000000-0000-4000-8000-0000000000e1'), contains('Acme'));
      expect(webworkSectionHasBlock(dataset, '00000000-0000-4000-8000-0000000000e2'), isFalse);
    });

    test('D81-06: the decision is total over the section types [0930]', () {
      // The map is the statement; the switches in core are exhaustive, so a
      // tenth type fails to compile there and fails here until it is listed.
      const hasUnit = <WebworkSectionType, bool>{
        WebworkSectionType.text: true,
        WebworkSectionType.spreadsheet: true,
        WebworkSectionType.todo: true,
        WebworkSectionType.calendar: true,
        WebworkSectionType.dataset: true,
        WebworkSectionType.kanban: false,
        WebworkSectionType.script: false,
        WebworkSectionType.container: false,
        WebworkSectionType.password: false,
        // An opaque section (D6 §1): its units are a later build's.
        WebworkSectionType.unknown: false,
      };
      expect(hasUnit.keys.toSet(), WebworkSectionType.values.toSet());
      // A type with no unit answers no for *any* id; one with a unit answers
      // yes for some id — asserted through fixtures that hold one.
      final withUnit = <WebworkSectionType, (WebworkSection, String)>{
        WebworkSectionType.text: (
          section(idText, WebworkSectionType.text, {
            'blocks': [
              {
                'id': 'b1',
                'type': 'paragraph',
                'data': {
                  'delta': [
                    {'insert': 'x'},
                  ],
                },
              },
            ],
          }),
          'b1',
        ),
        WebworkSectionType.spreadsheet: (
          section(idText, WebworkSectionType.spreadsheet, {
            'cells': {
              'A1': {'value': 1},
            },
          }),
          'A1',
        ),
        WebworkSectionType.todo: (
          section(idTodo, WebworkSectionType.todo, {
            'items': [
              {'id': 'i1', 'title': 't', 'status': 'not-started'},
            ],
          }),
          'i1',
        ),
        WebworkSectionType.calendar: (
          section(idText, WebworkSectionType.calendar, {
            'appointments': [
              {'id': 'a1', 'title': 'a'},
            ],
          }),
          'a1',
        ),
        WebworkSectionType.dataset: (
          section(idDataset, WebworkSectionType.dataset, {
            'schema': [
              {'name': 'name', 'type': 'text'},
            ],
            'records': [
              {'id': '00000000-0000-4000-8000-0000000000e1', 'name': 'n'},
            ],
          }),
          '00000000-0000-4000-8000-0000000000e1',
        ),
      };
      for (final type in WebworkSectionType.values) {
        if (hasUnit[type]!) {
          final (fixture, id) = withUnit[type]!;
          expect(webworkSectionHasBlock(fixture, id), isTrue, reason: '$type');
        } else {
          final fixture = section(idText, type, const {'anything': 'x'});
          expect(webworkSectionHasBlock(fixture, 'anything'), isFalse,
              reason: '$type');
        }
      }
    });
  });
}
