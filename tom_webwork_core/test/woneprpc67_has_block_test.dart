/// woneprpc67 — `webworkSectionHasBlock`, the predicate an editor asks before
/// reporting a D2 §4.1 block selection.
///
/// It exists because the failure it prevents leaves no trace. An anchor naming
/// a unit the section does not hold quotes as the empty string, so the
/// annotation is written, looks anchored, and yields nothing — and nothing in
/// the system is in a position to notice, because "this block has no text" is a
/// legitimate state.
///
/// The property under test is therefore **agreement**, not correctness in
/// isolation: for every type and every id, the predicate must answer yes
/// exactly when the projection can reach something. A predicate maintained
/// beside the projection rather than through it would be one edit from
/// disagreeing, in a way that is invisible in both directions.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idText = 'c6700000-0000-4a5b-8c6d-000000000001';
const idSheet = 'c6700000-0000-4a5b-8c6d-000000000002';
const idTodo = 'c6700000-0000-4a5b-8c6d-000000000003';
const idCal = 'c6700000-0000-4a5b-8c6d-000000000004';
const idPassword = 'c6700000-0000-4a5b-8c6d-000000000005';
const idContainer = 'c6700000-0000-4a5b-8c6d-000000000006';

WebworkSection section(
  String id,
  WebworkSectionType type,
  Map<String, Object?> content,
) => WebworkSection(id: id, headline: 'H', type: type, content: content);

WebworkSection get text => section(idText, WebworkSectionType.text, {
  'format': 'appflowy/document/v1',
  'blocks': [
    {
      'id': 'blk-outer',
      'type': 'paragraph',
      'data': {
        'delta': [
          {'insert': 'Outer text'},
        ],
      },
      'children': [
        {
          'id': 'blk-inner',
          'type': 'paragraph',
          'data': {
            'delta': [
              {'insert': 'Inner text'},
            ],
          },
        },
      ],
    },
    {
      'type': 'paragraph',
      'data': {
        'delta': [
          {'insert': 'Unstamped'},
        ],
      },
    },
  ],
});

WebworkSection get sheet => section(idSheet, WebworkSectionType.spreadsheet, {
  'cells': {
    'A1': {'value': 42},
    'B2': {'formula': '=A1*2'},
  },
});

WebworkSection get todo => section(idTodo, WebworkSectionType.todo, {
  'items': [
    {'id': 'item-1', 'title': 'Buy milk', 'status': 'not-started'},
  ],
});

WebworkSection get calendar => section(idCal, WebworkSectionType.calendar, {
  'appointments': [
    {
      'id': 'appt-1',
      'title': 'Standup',
      'start': '2026-09-21T09:00:00Z',
      'end': '2026-09-21T09:15:00Z',
    },
  ],
});

void main() {
  group('woneprpc67 the predicate agrees with the projection', () {
    test('C67-01: a stamped text block resolves at any depth [0921]', () {
      expect(webworkSectionHasBlock(text, 'blk-outer'), isTrue);
      expect(
        webworkSectionHasBlock(text, 'blk-inner'),
        isTrue,
        reason: 'a nested block is anchorable; the lookup recurses',
      );
      expect(
        webworkSectionPlainText(text, blockId: 'blk-inner'),
        contains('Inner text'),
      );
    });

    test('C67-02: an unstamped text block cannot be named at all [0921]', () {
      // The second block has no `id` key, which is every body written before
      // ids were stamped. There is no string an editor could report for it —
      // which is exactly why the reporter has to ask rather than forward the
      // runtime id it happens to hold.
      expect(webworkSectionHasBlock(text, 'Unstamped'), isFalse);
      expect(webworkSectionHasBlock(text, 'blk-nope'), isFalse);
      expect(webworkSectionPlainText(text, blockId: 'blk-nope'), '');
    });

    test('C67-03: a populated cell resolves, an empty one does not [0921]', () {
      expect(webworkSectionHasBlock(sheet, 'A1'), isTrue);
      expect(webworkSectionHasBlock(sheet, 'B2'), isTrue);
      expect(
        webworkSectionHasBlock(sheet, 'C3'),
        isFalse,
        reason: 'selecting blank space is not selecting a block',
      );
      expect(webworkSectionPlainText(sheet, blockId: 'A1'), '42');
    });

    test('C67-04: a todo item and an appointment resolve by id [0921]', () {
      expect(webworkSectionHasBlock(todo, 'item-1'), isTrue);
      expect(webworkSectionHasBlock(todo, 'item-2'), isFalse);
      expect(webworkSectionHasBlock(calendar, 'appt-1'), isTrue);
      expect(webworkSectionHasBlock(calendar, 'appt-2'), isFalse);
      expect(
        webworkSectionPlainText(todo, blockId: 'item-1'),
        contains('Buy milk'),
      );
      expect(
        webworkSectionPlainText(calendar, blockId: 'appt-1'),
        contains('Standup'),
      );
    });

    test('C67-05: types with no anchorable unit answer no [0921]', () {
      final password = section(idPassword, WebworkSectionType.password, {
        'fields': {'UserName': 'alice'},
      });
      final container = section(idContainer, WebworkSectionType.container, {});
      // D10 §7: a password section projects nothing however it is asked, so
      // there is nothing in it to anchor on either. Asserted here because the
      // predicate is a *second* place the rule could have been forgotten.
      expect(webworkSectionHasBlock(password, 'UserName'), isFalse);
      expect(webworkSectionHasBlock(container, 'anything'), isFalse);
    });

    test('C67-06: yes iff the projection can reach it, every type [0921]', () {
      // The anti-vacuity guard for this file: the agreement is asserted over
      // every section type in the enum rather than the five fixtures above, so
      // a tenth type added to `WebworkSectionType` fails here instead of
      // silently answering "no block is ever anchorable".
      final fixtures = <WebworkSectionType, WebworkSection>{
        WebworkSectionType.text: text,
        WebworkSectionType.spreadsheet: sheet,
        WebworkSectionType.todo: todo,
        WebworkSectionType.calendar: calendar,
        WebworkSectionType.kanban: section(
          idText,
          WebworkSectionType.kanban,
          const {'columns': []},
        ),
        WebworkSectionType.dataset: section(
          idText,
          WebworkSectionType.dataset,
          const {},
        ),
        WebworkSectionType.script: section(
          idText,
          WebworkSectionType.script,
          const {'source': 'x'},
        ),
        WebworkSectionType.password: section(
          idPassword,
          WebworkSectionType.password,
          const {},
        ),
        WebworkSectionType.container: section(
          idContainer,
          WebworkSectionType.container,
          const {},
        ),
        // An opaque section (D6 §1), as a store loads one.
        WebworkSectionType.unknown: const WebworkSectionCodec().decode(
          'id: $idText\ntype: diagram\nheadline: H\n'
          'created: 2026-10-04T00:00:00.000Z\n'
          'modified: 2026-10-04T00:00:00.000Z\n'
          'content: {blocks: [{id: blk-outer}]}\n',
        ),
      };
      expect(
        fixtures.keys.toSet(),
        WebworkSectionType.values.toSet(),
        reason:
            'every section type must be exercised, including the ones '
            'that legitimately anchor nothing',
      );

      const candidates = [
        'blk-outer',
        'blk-inner',
        'A1',
        'C3',
        'item-1',
        'appt-1',
        'nope',
        'UserName',
      ];
      var yes = 0;
      for (final entry in fixtures.entries) {
        for (final id in candidates) {
          final has = webworkSectionHasBlock(entry.value, id);
          final reachable =
              webworkSectionPlainText(entry.value, blockId: id) != '';
          if (has) yes++;
          if (reachable) {
            expect(
              has,
              isTrue,
              reason:
                  '${entry.key.name}/$id projects text but the predicate '
                  'says it is not anchorable — a false no downgrades the '
                  'anchor to the section silently',
            );
          }
        }
      }
      expect(
        yes,
        greaterThan(0),
        reason:
            'a sweep in which nothing was anchorable would pass '
            'vacuously',
      );
    });
  });
}
