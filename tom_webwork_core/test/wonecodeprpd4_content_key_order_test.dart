/// wonecodeprpd4 — every body-bearing type emits its `content` in §7 order.
///
/// D1 §3.4 rule 1 fixes the key order inside `content` to the per-type schema
/// (§7), and §7 states the same obligation from its side. Until this todo the
/// codec enforced it for `dataset` only; the other six were passed through, so
/// their order was whatever the caller's map held — deterministic for exactly
/// as long as one writer built the body. Two writers assembling the same body
/// in different orders (an editor and an import, an agent tool and the UI)
/// produced two files for one document, which read as an edit on every save.
///
/// One case per type. Each builds the body **scrambled** — and asserts that it
/// was, so a case cannot pass on a fixture that happened to be in order — then
/// encodes and reads the keys back. Unknown keys sort after the listed ones by
/// code point (§3.4's woneprp9 rule), open mappings sort throughout, and a
/// value that is not its schema's shape passes through untouched.
library;

import 'package:test/test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:yaml/yaml.dart' as yaml;

const idA = 'd4000000-0000-4000-8000-000000000001';
const idB = 'd4000000-0000-4000-8000-000000000002';

final t0 = DateTime.utc(2026, 9, 29, 9);

const codec = WebworkSectionCodec();

WebworkSection _section(WebworkSectionType type, Map<String, Object?> content) =>
    WebworkSection(
      id: idA,
      headline: 'Body',
      type: type,
      created: t0,
      modified: t0,
      content: content,
    );

/// Encodes and reads back the `content` mapping as plain Dart, in emitted order.
Map<String, Object?> _emitted(WebworkSection section) {
  final map = tomYamlToPlain(yaml.loadYaml(codec.encode(section))) as Map<String, Object?>;
  return map['content'] as Map<String, Object?>;
}

/// A map with [entries] in **reverse** of the order given, so the scrambled
/// order is the opposite of the expected one rather than accidentally equal.
Map<String, Object?> _reversed(Map<String, Object?> inOrder) => {
      for (final key in inOrder.keys.toList().reversed) key: inOrder[key],
    };

void _expectScrambled(Map<String, Object?> body, List<String> expected) {
  expect(body.keys.toList(), isNot(expected),
      reason: 'the fixture must actually be out of order, or the case proves '
          'nothing');
}

void _expectRoundTrip(WebworkSection section) {
  final fragment = codec.encode(section);
  expect(codec.encode(codec.decode(fragment)), fragment,
      reason: '§3.4 round-trip: re-encoding a canonical fragment is the identity');
}

void main() {
  group('WONECODEPRPD4 §7 key order per type', () {
    test('1: text — format, blocks; blocks left opaque [0929]', () {
      final blocks = [
        {'type': 'paragraph', 'zeta': 1, 'alpha': 2},
      ];
      final body = _reversed({'format': 'appflowy-doc/1', 'blocks': blocks});
      _expectScrambled(body, ['format', 'blocks']);
      final section = _section(WebworkSectionType.text, body);

      final out = _emitted(section);
      expect(out.keys.toList(), ['format', 'blocks']);
      expect(((out['blocks'] as List).single as Map).keys.toList(),
          ['type', 'zeta', 'alpha'],
          reason: '§7.1: the block list is the dialect\'s own, not reordered');
      _expectRoundTrip(section);
    });

    test('2: spreadsheet — columns, rows, cells; items ordered, cells sorted '
        'by address [0929]', () {
      final body = _reversed({
        'columns': [
          _reversed({'key': 'A', 'width': 120}),
        ],
        'rows': [
          _reversed({'key': '2', 'height': 96}),
        ],
        'cells': {
          'B1': {'formula': '=A1*2'},
          'A2': {r'$ref': '#$idB'},
          'A10': {'value': 10},
          'A1': {'value': 42},
        },
      });
      _expectScrambled(body, ['columns', 'rows', 'cells']);
      final section = _section(WebworkSectionType.spreadsheet, body);

      final out = _emitted(section);
      expect(out.keys.toList(), ['columns', 'rows', 'cells']);
      expect(((out['columns'] as List).single as Map).keys.toList(),
          ['key', 'width']);
      expect(((out['rows'] as List).single as Map).keys.toList(),
          ['key', 'height']);
      expect((out['cells'] as Map).keys.toList(), ['A1', 'A10', 'A2', 'B1'],
          reason: 'an address-keyed mapping is an open key set: code-point '
              'order, not insertion order (§3.4 woneprp9)');
      _expectRoundTrip(section);
    });

    test('3: todo — items; the nine shared fields in exactly §7.3\'s order, '
        'unknown keys after them sorted [0929]', () {
      const inOrder = [
        'id', 'title', 'description', 'status', 'priority', 'due',
        'estimate', 'tags', 'dependencies',
      ];
      final item = _reversed({
        'id': idB,
        'title': 'Ship',
        'description': 'd',
        'status': 'not-started',
        'priority': 'high',
        'due': '2026-10-01',
        'estimate': 'P1D',
        'tags': ['a'],
        'dependencies': [idA],
      })
        ..['zz-later'] = true
        ..['aa-later'] = true;
      _expectScrambled(item, [...inOrder, 'aa-later', 'zz-later']);
      final section = _section(WebworkSectionType.todo, {
        'items': [item],
      });

      final out = _emitted(section);
      expect(((out['items'] as List).single as Map).keys.toList(),
          [...inOrder, 'aa-later', 'zz-later']);
      _expectRoundTrip(section);
    });

    test('4: kanban — sort, columns; a column is name, match, sort / name, '
        'manual, order; match sorts as an open mapping [0929]', () {
      final body = _reversed({
        'sort': 'priority',
        'columns': [
          _reversed({
            'name': 'Open',
            'match': {'type': 'todo', 'status': 'not-started', 'category': 'x'},
            'sort': 'due',
          }),
          _reversed({
            'name': 'Waiting',
            'manual': true,
            'order': ['#$idB'],
          }),
        ],
      });
      _expectScrambled(body, ['sort', 'columns']);
      final section = _section(WebworkSectionType.kanban, body);

      final out = _emitted(section);
      expect(out.keys.toList(), ['sort', 'columns']);
      final columns = out['columns'] as List;
      expect((columns[0] as Map).keys.toList(), ['name', 'match', 'sort']);
      expect(((columns[0] as Map)['match'] as Map).keys.toList(),
          ['category', 'status', 'type'],
          reason: 'the condition vocabulary is D8\'s, not §7\'s: an open '
              'mapping, sorted');
      expect((columns[1] as Map).keys.toList(), ['name', 'manual', 'order']);
      _expectRoundTrip(section);
    });

    test('5: calendar — appointments in §7.5\'s order, allDay between title '
        'and start [0929]', () {
      const inOrder = [
        'id', 'title', 'allDay', 'start', 'end', 'description', 'location',
        'recurrence', 'exceptions',
      ];
      final appointment = _reversed({
        'id': idB,
        'title': 'Conference',
        'allDay': true,
        'start': '2026-09-14',
        'end': '2026-09-16',
        'description': 'd',
        'location': 'l',
        'recurrence': 'FREQ=WEEKLY',
        'exceptions': ['2026-09-21'],
      });
      _expectScrambled(appointment, inOrder);
      final section = _section(WebworkSectionType.calendar, {
        'appointments': [appointment],
      });

      final out = _emitted(section);
      expect(out.keys.toList(), ['appointments']);
      expect(((out['appointments'] as List).single as Map).keys.toList(),
          inOrder);
      _expectRoundTrip(section);
    });

    test('6: script — language, source [0929]', () {
      final body = _reversed({'language': 'dart', 'source': 'void main() {}\n'});
      _expectScrambled(body, ['language', 'source']);
      final section = _section(WebworkSectionType.script, body);

      expect(_emitted(section).keys.toList(), ['language', 'source']);
      _expectRoundTrip(section);
    });

    test('7: a body that is not its schema\'s shape passes through [0929]', () {
      // `items` that is a mapping rather than a list, and an item that is a
      // scalar: neither is reordered, and nothing is dropped.
      final section = _section(WebworkSectionType.todo, {
        'items': {'zeta': 1, 'alpha': 2},
      });
      expect((_emitted(section)['items'] as Map).keys.toList(), ['zeta', 'alpha']);

      final odd = _section(WebworkSectionType.calendar, {
        'appointments': ['not a mapping', 3],
      });
      expect(_emitted(odd)['appointments'], ['not a mapping', 3]);
    });

    test('8: two writers, two insertion orders, one fragment [0929]', () {
      // The reason §3.4 is normative at all.
      final editor = _section(WebworkSectionType.script,
          {'language': 'dart', 'source': 'x\n'});
      final agent = _section(WebworkSectionType.script,
          {'source': 'x\n', 'language': 'dart'});
      expect(codec.encode(agent), codec.encode(editor));
    });
  });
}
