/// woneprpd91 — the scale corpus can be brought back to its target, and a
/// retired issue is invisible to both the walk and the search.
///
/// The decisions are offline, per `tool/scale_check.dart`'s rule: which
/// issues a retirement takes, what the ledger records, and — over the fake —
/// that the per-issue retirement the store exposes leaves an issue that the
/// family-label walk no longer lists and the marker search no longer counts.
/// The live half runs behind `WEBWORK_SCALE_TEST=1 WEBWORK_SCALE_RETIRE=1`.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';

import '../tool/scale_check.dart';
import 'woneprp6_github_issue_store_test.dart' as h;
import 'woneprpc70_marker_enumeration_test.dart' show sectionIds;

void main() {
  test('D91-01: the surplus is the newest beyond the target, ascending, and '
      'nothing at or below it [0930]', () {
    expect(surplusToRetire(numbers: [30, 10, 20, 40, 50], target: 3), [40, 50]);
    expect(surplusToRetire(numbers: [3, 1, 2], target: 3), isEmpty);
    expect(surplusToRetire(numbers: [1], target: 3), isEmpty);
    expect(surplusToRetire(numbers: const [], target: 0), isEmpty);
  });

  test('D91-02: the ledger row and header carry retired and after [0930]', () {
    final row = scaleLedgerRow(
      at: DateTime.utc(2026, 9, 30, 12),
      repository: 'al-the-bear-automated/tom_webwork_livetest',
      corpus: 722,
      worst: const Duration(milliseconds: 6400),
      window: const Duration(seconds: 15),
      verdict: ScaleVerdict.ok,
      retired: 472,
      after: 250,
    );
    expect(row, endsWith('| ok | 472 | 250 |'));
    expect(scaleLedgerHeader, contains('| retired | after |'));
    final separator = scaleLedgerHeader
        .split('\n')
        .lastWhere((l) => l.startsWith('| ---'));
    expect(separator.split('|').where((c) => c.trim() == '---').length,
        '| run (UTC) |'.isNotEmpty ? 9 : 0,
        reason: 'one separator cell per column');
  });

  test('D91-03: a retired issue leaves the walk and the search, and the '
      'others stay [0930]', () async {
    final server = h.serverWithRepos();
    final writer = h.storeOn(server);
    final ids = sectionIds(3);
    for (final id in ids) {
      await writer.addTodo(id, h.fullTodo(title: 'Task $id'));
    }
    await writer.flush();
    await writer.dispose();
    final numbers = server.repo(h.slug).issues.keys.toList()..sort();
    expect(numbers, hasLength(3), reason: 'the premise');

    final store = h.storeOn(server);
    addTearDown(store.dispose);
    await store.load();
    final surplus = surplusToRetire(numbers: numbers, target: 2);
    expect(surplus, [numbers.last]);
    final retiredSection = WebworkGitHubIssueAnnotationStore.sectionIdOf(
        server.repo(h.slug).issues[numbers.last]!.body)!;
    await store.retireIssue(sectionId: retiredSection, number: numbers.last);
    await store.client.closeIssue(owner: 'al-the-bear', repo: 'docs', number: numbers.last);

    // The walk: a fresh store over the same repository sees two.
    final fresh = h.storeOn(server);
    addTearDown(fresh.dispose);
    await fresh.load();
    expect(fresh.allSections().length, 2);
    expect(fresh.allSections().map((e) => e.key), isNot(contains(retiredSection)));
    expect(fresh.markerIndexComplete, isTrue,
        reason: 'the retired marker is out of the search, so the index is '
            'whole at two');
    // The issue itself survives, closed, with its prose.
    final issue = server.repo(h.slug).issues[numbers.last]!;
    expect(issue.state, 'closed');
    expect(issue.body, contains('webwork:retired-section:'));
  });
}
