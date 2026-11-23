/// tdmgroups2 — the shared todo model 3.0's status `group` and the field
/// `comprised_of` (a todo group: no work itself, its members listed).
///
///  (a) A C3 item carries both, and the body codec round-trips them like every
///      other field of the shared model.
///  (b) A group is no open work: not in the done group, not in the index's
///      open set, never `due: overdue`.
///  (c) A VTODO projects it to NEEDS-ACTION, as the other statuses RFC 5545
///      has no form for.
library;

import 'package:test/test.dart';
import 'package:tom_query/tom_query.dart';
import 'package:tom_todo_model/tom_todo_model.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const _todoCodec = WebworkTodoCodec();
final _today = DateTime.utc(2026, 11, 17);

const _group = {
  'id': 'release',
  'title': 'The release',
  'status': 'group',
  'comprised_of': ['build', 'publish'],
};

void main() {
  test('TDMGROUPS2-1: a C3 item round-trips the status and comprised_of '
      'through the body codec', () {
    final list = _todoCodec.listFromContent({
      'items': [_group],
    });
    final item = list.items.single;
    expect(item.status, TomTodoStatus.group);
    expect(item.isGroup, isTrue);
    expect(item.comprisedOf, ['build', 'publish']);

    final content = _todoCodec.contentFromList(list);
    final written = (content['items']! as List).single as Map;
    expect(written['status'], 'group');
    expect(written['comprised_of'], ['build', 'publish']);
    expect(_todoCodec.listFromContent(content).items.single.toMap(),
        item.toMap());
  });

  test('TDMGROUPS2-2: a group is no open work — not done, and never '
      '`due: overdue`', () {
    expect(TomItem.fromMap(_group).isDone, isFalse);
    final query = const WebworkMatchCondition(
      dueKeyword: WebworkDueKeyword.overdue,
    ).lower(today: _today);
    final statusTerm = query.terms
        .singleWhere((t) => t.key == WebworkMatchCondition.keyStatus);
    final open = (statusTerm.predicate as TomAnyOf).values;
    expect(open, isNot(contains('group')));
    expect(open, containsAll(['not-started', 'in-progress', 'waiting-for-repeat']));
  });

  test('TDMGROUPS2-3: a VTODO carries it as NEEDS-ACTION', () {
    const codec = WebworkICalendarCodec();
    final ics = codec.encode(todos: [
      WebworkICalTodo(todo: TomItem.fromMap(_group)),
    ]);
    expect(ics, contains('STATUS:NEEDS-ACTION'));
  });
}
