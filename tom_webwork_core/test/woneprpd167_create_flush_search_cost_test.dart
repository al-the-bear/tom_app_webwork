/// woneprpd167 — a create-flush costs two searches per new section, however
/// long the edits before it took.
///
/// Measured live (woneprpc141): with GitHub's search index trailing the
/// repository, so the marker index cannot vouch for itself, 1 and 10 new
/// sections cost 2 searches each and 50 cost ~3, tripping the 30/minute
/// search throttle. The third was the flush's first pass searching again for
/// a section whose "no issue" — cached when the edit loaded it — had aged out
/// of [listConsistencyWindow] while the other forty-nine edits were made,
/// each paying for its own search. That search could only ever decide
/// "needs an issue", which the second pass asks again after the shared wait.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_testkit/fake_github_server.dart';

import 'woneprp6_github_issue_store_test.dart' as h;
import 'woneprpc70_marker_enumeration_test.dart' show sectionIds;

int _searches(FakeGitHubServer server) =>
    server.requestLog.where((r) => r == 'GET /search/issues').length;

void main() {
  test('WONEPRPD167-1: with the marker index incomplete, a new section costs '
      'two searches even when its cached negative expired before the flush '
      '[1001]', () async {
    final server = h.serverWithRepos()..searchIncomplete = true;
    var now = DateTime.utc(2026, 10, 1, 9);
    final parts = h.slug.split('/');
    final store = WebworkGitHubIssueAnnotationStore(
      client: h.apiClient(server),
      owner: parts[0],
      repo: parts[1],
      scope: WebworkAnnotationScope('github:${h.slug}/handbook'),
      clock: () => now,
      // Non-zero, so the negative cache is in play; short, so the shared wait
      // costs the test nothing.
      listConsistencyWindow: const Duration(milliseconds: 1),
    );
    addTearDown(store.dispose);
    await store.load();
    expect(store.markerIndexComplete, isFalse, reason: 'the premise');

    const n = 10;
    final ids = sectionIds(n);
    final before = _searches(server);
    for (final id in ids) {
      await store.addTodo(id, h.fullTodo(title: 'Task $id'));
    }
    final duringEdits = _searches(server) - before;
    expect(duringEdits, n, reason: 'each edit resolves its section once');

    // The long edit phase of a 50-section import: every negative is older
    // than the window by the time the flush runs.
    now = now.add(const Duration(minutes: 3));
    await store.flush();

    final total = _searches(server) - before;
    expect(
      total,
      2 * n,
      reason:
          'one search when the edit loaded the section, one confirming '
          'negative after the shared wait — the first pass asks the label '
          'and nothing more',
    );
    for (final id in ids) {
      expect(
        server
            .repo(h.slug)
            .issues
            .values
            .where(
              (i) =>
                  WebworkGitHubIssueAnnotationStore.sectionIdOf(i.body) == id,
            ),
        hasLength(1),
        reason: 'every section got exactly one issue',
      );
    }
  });
}
