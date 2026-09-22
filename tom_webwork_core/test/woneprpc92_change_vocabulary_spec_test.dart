/// woneprpc92 — D2 §8.2's change-kind table says what the code does.
///
/// **Why a test reads a specification.** `woneprpb27` made the *code* side
/// honest: every `WebworkChangeKind` has to be reachable from the mutation API
/// or the enum-coverage test fails. Nothing did the same for the prose, and it
/// drifted exactly as one would expect — §8.2 listed six kinds, seam S4 said
/// four, and the enum had seven, because `conflictsChanged` was added for the
/// §8.4 records and nobody went back. S4 is the contract five later specs
/// (D25, D26, D27, D28, D31) build indexes against, so a wrong cardinality
/// there is not a documentation slip: it is the one place a D25 author looks
/// to find out how many cases their index has to handle.
///
/// The fix has two halves and this is the second. The prose now states a
/// **partition** rather than a count, so S4 cannot go stale when a kind is
/// added. §8.2's table still enumerates, because that is where the enumeration
/// belongs — and an enumeration in prose is precisely the thing that rots, so
/// it is checked here against events the mutation API actually emitted.
///
/// **The comparison is against emitted events, not against the enum alone.**
/// Reading `WebworkChangeKind.values` would confirm the *names*; running the
/// mutations confirms the two columns that carry the meaning — whether a kind
/// is section-scoped, and whether it carries a `sectionId`. Those are the two
/// things D2 §8.2 tells an index author, and the two a table could state
/// wrongly while every name matched.
///
/// **It skips when the quest tree is absent, and that is correct scoping
/// rather than a hole.** `app_webwork` is a submodule; the specification lives
/// in `_ai`, a separate repository mounted above it. A checkout holding only
/// the code has no spec to compare against — and drift can only be *created*
/// on a machine that has both, which is a machine where this runs.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// The specification documents that state the §8.2 vocabulary.
const _specFile = 'wave1.spec_core_model.webwork.md';
const _s4Documents = <String>[
  _specFile,
  'specification.webwork.md',
  'webwork_feature_list.md',
];

void main() {
  final quest = _questFolder();

  if (quest == null) {
    test('WONEPRPC92: skipped — the quest tree is not mounted here [0922]',
        () {}, skip: 'no _ai/quests/webwork above ${Directory.current.path}');
    return;
  }

  /// One event per kind, from real mutations — the same seven the
  /// WONEPRPB27-8 coverage test drives, kept here rather than shared because
  /// the point is to observe them, not to assert reachability twice.
  late final Map<WebworkChangeKind, WebworkChangeEvent> emitted = _emitAll();

  test(
      'WONEPRPC92-1: §8.2 enumerates exactly the kinds the mutation API emits '
      '[0922]', () {
    final documented = _tableRows(quest).keys.toSet();

    expect(documented, emitted.keys.toSet(),
        reason: 'the §8.2 table and the change stream must name the same set. '
            'Adding a kind without a row leaves the one document a later '
            'index author reads incomplete.');
    // Anti-vacuity: a parser that matched nothing would satisfy the equality
    // above only if the API emitted nothing, but a parser that matched nothing
    // AND an API that broke would agree on empty. Name the floor.
    expect(documented, isNotEmpty);
  });

  test(
      'WONEPRPC92-2: the Scope column is what `isSectionScoped` answers '
      '[0922]', () {
    final rows = _tableRows(quest);

    for (final entry in emitted.entries) {
      final row = rows[entry.key];
      expect(row, isNotNull, reason: '${entry.key.name} has no §8.2 row');
      final documentScoped = row!.scope == 'document';
      expect(documentScoped, !entry.value.isSectionScoped,
          reason: '§8.2 calls ${entry.key.name} "${row.scope}"-scoped, and '
              'isSectionScoped says '
              '${entry.value.isSectionScoped ? "section" : "document"}. The '
              'partition is what every later index binds to, so the two '
              'cannot differ.');
    }
  });

  test('WONEPRPC92-3: the sectionId column matches what is carried [0922]', () {
    final rows = _tableRows(quest);

    for (final entry in emitted.entries) {
      final documentedNull = rows[entry.key]!.sectionId.contains('null');
      expect(documentedNull, entry.value.sectionId == null,
          reason: '§8.2 and the emitted ${entry.key.name} event disagree about '
              'whether a section is named. This is the column the todo that '
              'produced this test got wrong: document-scoped does NOT imply a '
              'null sectionId — a conflict record is anchored on a section '
              'while changing nothing about it.');
    }
  });

  test('WONEPRPC92-4: no document states a bare count of kinds [0922]', () {
    // S4's value is that it is stable. A count is the one formulation that a
    // new kind falsifies, and it falsified three documents at once before.
    final counted = RegExp(
      r'\b(one|two|three|four|five|six|seven|eight|nine|ten|\d+)\s+'
      r'((event|change)\s+)?kinds\b',
      caseSensitive: false,
    );
    // "N kinds" without the qualifier counts too — the conformance register
    // said "§6.1 says four kinds", which a narrower pattern read straight
    // past. Narrowed instead to lines that are *about* this vocabulary, so an
    // unrelated "three kinds" of something else elsewhere is not a failure.
    final aboutTheVocabulary =
        RegExp(r'S4|§8\.2|WebworkChangeKind|change stream');

    for (final name in _s4Documents) {
      final file = File('${quest.path}${Platform.pathSeparator}$name');
      expect(file.existsSync(), isTrue, reason: 'missing $name');
      final offenders = file
          .readAsLinesSync()
          .asMap()
          .entries
          .where((e) =>
              counted.hasMatch(e.value) &&
              aboutTheVocabulary.hasMatch(e.value))
          .map((e) => '$name:${e.key + 1}: ${e.value.trim()}')
          .toList();
      expect(offenders, isEmpty,
          reason: 'state the partition, not a number:\n'
              '${offenders.join('\n')}');
    }
  });
}

/// A parsed `| kind | scope | sectionId | … |` row of the §8.2 table.
class _Row {
  final String scope;
  final String sectionId;
  const _Row(this.scope, this.sectionId);
}

/// The §8.2 table, keyed by kind.
///
/// Scoped to the text between the §8.2 and §8.3 headings, so a table elsewhere
/// in the document cannot stand in for the one under test — which would make
/// every assertion here pass against the wrong rows.
Map<WebworkChangeKind, _Row> _tableRows(Directory quest) {
  final body =
      File('${quest.path}${Platform.pathSeparator}$_specFile').readAsStringSync();
  final start = body.indexOf('### 8.2 Change notification');
  final end = body.indexOf('### 8.3', start + 1);
  expect(start, isNonNegative, reason: '§8.2 heading not found in $_specFile');
  expect(end, greaterThan(start), reason: '§8.3 heading not found after §8.2');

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
        reason: '§8.2 has a row for `$name`, which is not a WebworkChangeKind');
    rows[kind!] = _Row(match.group(2)!, match.group(3)!);
  }
  return rows;
}

/// Drives one mutation per kind and returns the event each produced.
Map<WebworkChangeKind, WebworkChangeEvent> _emitAll() {
  final doc = WebworkDocument(rootId: 'root');
  doc.adoptSection(WebworkSection(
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
  doc.recordConflict(WebworkConflictRecord(sectionId: 's1'));
  doc.deleteSection('s1');

  subscription.cancel();

  // The stream is synchronous (§8.2), so everything is already here. If that
  // ever stops being true this reads as a missing kind rather than as a race.
  expect(seen.keys.toSet(), WebworkChangeKind.values.toSet(),
      reason: 'this test cannot check a kind it never provoked');
  return seen;
}

/// `_ai/quests/webwork`, found by walking up, or null.
Directory? _questFolder() {
  final sep = Platform.pathSeparator;
  var dir = Directory.current;
  for (var i = 0; i < 8; i++) {
    final candidate = Directory('${dir.path}${sep}_ai${sep}quests${sep}webwork');
    if (File('${candidate.path}$sep$_specFile').existsSync()) return candidate;
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return null;
}
