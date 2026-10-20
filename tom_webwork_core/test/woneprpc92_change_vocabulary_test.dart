/// woneprpc92 — the README's change-kind table says what the code does.
///
/// `woneprpb27` made the *code* side honest: every `WebworkChangeKind` has to
/// be reachable from the mutation API or the enum-coverage test fails. An
/// enumeration in prose is the thing that rots — a table once listed six kinds
/// while the enum had seven — so the one this package publishes is checked
/// against events the mutation API actually emitted.
///
/// **The comparison is against emitted events, not against the enum alone.**
/// Reading `WebworkChangeKind.values` would confirm the *names*; running the
/// mutations confirms the two columns that carry the meaning — whether a kind
/// is section-scoped, and whether it carries a `sectionId`. Those are the two
/// things an index author needs, and the two a table could state wrongly
/// while every name matched.
///
/// The table is this package's own, in its README, between two markers. What
/// the specification says is compared with it by the workspace, which is the
/// only place that sees both.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:async';

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// The markers the table sits between.
const _open = '<!-- change-kinds -->';
const _close = '<!-- /change-kinds -->';

void main() {
  /// One event per kind, from real mutations — the same seven the
  /// WONEPRPB27-8 coverage test drives, kept here rather than shared because
  /// the point is to observe them, not to assert reachability twice.
  late final Map<WebworkChangeKind, WebworkChangeEvent> emitted = _emitAll();

  test(
      'WONEPRPC92-1: the table enumerates exactly the kinds the mutation API '
      'emits '
      '[0922]', () {
    final documented = _tableRows().keys.toSet();

    expect(documented, emitted.keys.toSet(),
        reason: 'the table and the change stream must name the same set. '
            'Adding a kind without a row leaves the table an index author '
            'reads incomplete.');
    // Anti-vacuity: a parser that matched nothing would satisfy the equality
    // above only if the API emitted nothing, but a parser that matched nothing
    // AND an API that broke would agree on empty. Name the floor.
    expect(documented, isNotEmpty);
  });

  test(
      'WONEPRPC92-2: the Scope column is what `isSectionScoped` answers '
      '[0922]', () {
    final rows = _tableRows();

    for (final entry in emitted.entries) {
      final row = rows[entry.key];
      expect(row, isNotNull, reason: '${entry.key.name} has no row');
      final documentScoped = row!.scope == 'document';
      expect(documentScoped, !entry.value.isSectionScoped,
          reason: 'the table calls ${entry.key.name} "${row.scope}"-scoped, and '
              'isSectionScoped says '
              '${entry.value.isSectionScoped ? "section" : "document"}. The '
              'partition is what every later index binds to, so the two '
              'cannot differ.');
    }
  });

  test('WONEPRPC92-3: the sectionId column matches what is carried [0922]', () {
    final rows = _tableRows();

    for (final entry in emitted.entries) {
      final documentedNull = rows[entry.key]!.sectionId.contains('null');
      expect(documentedNull, entry.value.sectionId == null,
          reason: 'the table and the emitted ${entry.key.name} event disagree about '
              'whether a section is named. This is the column the todo that '
              'produced this test got wrong: document-scoped does NOT imply a '
              'null sectionId — a conflict record is anchored on a section '
              'while changing nothing about it.');
    }
  });
}

/// A parsed `| kind | scope | sectionId |` row of the table.
class _Row {
  final String scope;
  final String sectionId;
  const _Row(this.scope, this.sectionId);
}

/// The table, keyed by kind.
///
/// Scoped to the text between the two markers, so a table elsewhere in the
/// README cannot stand in for the one under test.
Map<WebworkChangeKind, _Row> _tableRows() {
  final body = File('README.md').readAsStringSync();
  final start = body.indexOf(_open);
  final end = body.indexOf(_close, start + 1);
  expect(start, isNonNegative, reason: '$_open not found in README.md');
  expect(end, greaterThan(start), reason: '$_close not found after it');

  final rows = <WebworkChangeKind, _Row>{};
  final cell = RegExp(r'^\|\s*`(\w+)`\s*\|\s*([^|]+?)\s*\|\s*([^|]+?)\s*\|');
  for (final line in body.substring(start, end).split('\n')) {
    final match = cell.firstMatch(line);
    if (match == null) continue;
    final name = match.group(1)!;
    final kind = WebworkChangeKind.values
        .where((k) => k.name == name)
        .cast<WebworkChangeKind?>()
        .firstWhere((k) => true, orElse: () => null);
    // A row naming something that is not a kind is a documentation error in
    // its own right, and one this test would otherwise swallow.
    expect(kind, isNotNull,
        reason: 'the table has a row for `$name`, which is not a '
            'WebworkChangeKind');
    rows[kind!] = _Row(match.group(2)!, match.group(3)!);
  }
  return rows;
}

/// Drives one mutation per kind and returns the event each produced.
Map<WebworkChangeKind, WebworkChangeEvent> _emitAll() {
  final doc = WebworkDocument(rootId: 'root');
  doc.attachSection(WebworkSection(
    id: 'root',
    headline: 'Root',
    type: WebworkSectionType.container,
  ));
  doc.markClean();

  final seen = <WebworkChangeKind, WebworkChangeEvent>{};
  final subscription = doc.changes.listen((e) => seen.putIfAbsent(e.kind, () => e));

  doc.createSection(id: 's1', type: WebworkSectionType.text);
  doc.updateContent('s1', {'blocks': <Object?>[]});
  doc.updateHeadline('s1', 'One');
  doc.insertChild('root', null, const WebworkRef(sectionId: 's1'));
  doc.updatePreferences(WebworkPreferences.scriptingGroup, {'profile': 'full'});
  doc.recordConflict(TomConflictRecord<WebworkSection>(key: 's1'));
  doc.deleteSection('s1');

  unawaited(subscription.cancel());

  // The stream is synchronous (§8.2), so everything is already here. If that
  // ever stops being true this reads as a missing kind rather than as a race.
  expect(seen.keys.toSet(), WebworkChangeKind.values.toSet(),
      reason: 'this test cannot check a kind it never provoked');
  return seen;
}
