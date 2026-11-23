/// wonetesta21 — D36 §10: what travels when todos move or copy between a
/// section, a board and a file, and the rules where they land.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const _root = '00000000-0000-4000-8000-0000000021a1';
const _list = '00000000-0000-4000-8000-0000000021a2';
const _board = '00000000-0000-4000-8000-0000000021a3';
const _a = '00000000-0000-4000-8000-0000000021b1';
const _b = '00000000-0000-4000-8000-0000000021b2';
const _c = '00000000-0000-4000-8000-0000000021b3';

WebworkDocument _doc() {
  const codec = WebworkTodoCodec();
  final todos = WebworkSection(
    id: _list,
    headline: 'Tasks',
    type: WebworkSectionType.todo,
    content: const {},
  );
  final document = WebworkDocument.of(rootId: _root, sections: [
    WebworkSection(
      id: _root,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: _list)),
        WebworkChild(ref: WebworkRef(sectionId: _board)),
      ],
    ),
    todos,
    WebworkSection(
      id: _board,
      headline: 'Board',
      type: WebworkSectionType.kanban,
      content: {
        'columns': [
          {
            'name': 'Pinned',
            'manual': true,
            'order': ['#$_list!$_b'],
          },
        ],
      },
    ),
  ]);
  codec.storeListInSection(
    document.sections[_list]!,
    WebworkTodoList(items: [
      TomItem(id: _a, headline: 'A', dependencies: [_b]),
      TomItem(id: _b, headline: 'B', status: TomTodoStatus.inProgress),
      TomItem(id: _c, headline: 'C', blockedBy: [_b]),
    ]),
    label: 'seed',
  );
  return document;
}

List<TomItem> _items(WebworkDocument d) =>
    const WebworkTodoCodec().listFromSection(d.sections[_list]!).items;

void main() {
  test('WONETESTA21-C1: a section source names its document and section '
      '[1012]', () {
    final d = _doc();
    final source = WebworkTodoTransferSource.section(d.sections[_list]!);
    expect(source.label, 'Handbook § Tasks');
    expect(source.kind, WebworkTodoTransferSourceKind.section);
    expect(
        WebworkTodoTransferSource.section(d.sections[_list]!, board: true).kind,
        WebworkTodoTransferSourceKind.board);
  });

  test('WONETESTA21-C2: the links a move leaves across the boundary, both '
      'ways, and the board pins naming a moved item [1012]', () {
    final d = _doc();
    final items = _items(d);
    final moved = items.where((t) => t.id == _b);
    final links = webworkTodoTransferLinks(moved: moved, remaining: items);
    expect([for (final l in links) '${l.from}:${l.field}:${l.to}:${l.fromMoved}'],
        ['$_a:dependencies:$_b:false', '$_c:blocked_by:$_b:false']);
    final back = webworkTodoTransferLinks(
        moved: items.where((t) => t.id == _a), remaining: items);
    expect(back.single.fromMoved, isTrue);
    expect(back.single.toString(), contains('stayed behind'));

    final pins = webworkTodoTransferPins(d, _list, {_b});
    expect(pins.single.toString(), '"Board" pins $_b in column "Pinned"');
    expect(webworkTodoTransferPins(d, _list, {_a}), isEmpty);
  });

  test('WONETESTA21-C3: into a section a move keeps a free id, a collision '
      'and a copy get fresh ones; every todo names its source; fields travel '
      '[1012]', () {
    final d = _doc();
    final source = WebworkTodoTransferSource.section(d.sections[_list]!);
    final transfer = WebworkTodoTransfer(
      todos: [
        TomItem(id: 'gq1_ajlv-x', headline: 'X', tags: ['t'],
            due: DateTime.utc(2026, 11, 1), dependencies: [_a]),
        TomItem(id: _a, headline: 'Twin'),
      ],
      source: source,
    ).asMove();
    var n = 0;
    final landed = webworkTodosIntoSection(transfer,
        existingIds: {_a}, newId: () => 'fresh-${n++}');
    expect([for (final t in landed) t.id], ['gq1_ajlv-x', 'fresh-0']);
    expect(landed.first.tags, ['t']);
    expect(landed.first.due, DateTime.utc(2026, 11, 1));
    expect(landed.first.dependencies, [_a]);
    expect(landed.first.links.external.single.description,
        'moved from Handbook § Tasks, item gq1_ajlv-x');

    final copies = webworkTodosIntoSection(transfer.asCopy(),
        existingIds: {}, newId: () => 'c-${n++}');
    expect([for (final t in copies) t.id], ['c-1', 'c-2']);
    expect(copies.last.links.external.single.description,
        'copied from Handbook § Tasks, item $_a');
  });

  test('WONETESTA21-C4: the plain-text flavour is schema-shaped todo YAML '
      'and reads back; a todo file pastes too; other text does not [1012]',
      () {
    final todos = [
      TomItem(id: 'gq1_ajlv-x', headline: 'X: with a colon',
          priority: TomTodoPriority.high, blockedBy: ['gq0_ajlv-y']),
      TomItem(id: 'gq2_ajlv-z', headline: 'Z', description: 'two\nlines'),
    ];
    final text = webworkTodoTransferText(todos);
    expect(text, startsWith('- '));
    final back = webworkParseTodoTransferText(text)!;
    expect([for (final t in back) t.toMap()], [for (final t in todos) t.toMap()]);

    expect(webworkParseTodoTransferText('quest: q\ntodos:\n  - id: a1\n'
        '    title: T\n    status: not-started\n')!.single.headline, 'T');
    expect(webworkParseTodoTransferText('just words'), isNull);
    expect(webworkParseTodoTransferText('- id: a1\n  bogus: 1\n'), isNull);
    expect(webworkParseTodoTransferText('[]'), isNull);
  });

  test('WONETESTA21-C5: removing from and inserting into a section are one '
      'write each [1012]', () {
    final d = _doc();
    final history = WebworkUndoStack(d);
    addTearDown(history.dispose);
    final before = history.undoCount;
    webworkRemoveTodosFromSection(d.sections[_list]!, {_b, _c},
        label: 'Move 2 todos out');
    expect([for (final t in _items(d)) t.id], [_a]);
    webworkInsertTodosIntoSection(
        d.sections[_list]!, [TomItem(id: 'n', headline: 'N')],
        after: _a, label: 'Paste 1 todo');
    expect([for (final t in _items(d)) t.id], [_a, 'n']);
    expect(history.undoCount, before + 2);
  });
}
