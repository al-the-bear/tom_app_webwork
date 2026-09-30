/// woneprpd87 — an enumeration that could not complete is reported, once,
/// naming its cause; a complete one reports nothing.
///
/// The fallback woneprpc70 built is correct and silent: a repository past
/// GitHub's search ceiling gets a create-flush that costs two searches per
/// section instead of none, and nothing says so until an import draws
/// throttles for no visible reason. The store holds the fact at exactly the
/// moment it matters, so it logs it — a D3 §7 finding at `warn`, locators
/// and counts only — with the cause, because the three causes have three
/// remedies. Both are driven from the fake without a thousand issues: the
/// fake's `searchIncomplete` for `incomplete_results`, and a one-issue page
/// against the store's ten-page ceiling for the ceiling.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_testkit/fake_github_server.dart';

import 'woneprp6_github_issue_store_test.dart' as h;
import 'woneprpc70_marker_enumeration_test.dart' show sectionIds;

WebworkGitHubIssueAnnotationStore storeWith(
  FakeGitHubServer server,
  WebworkInMemoryDiagnostics log,
) {
  final parts = h.slug.split('/');
  return WebworkGitHubIssueAnnotationStore(
    client: h.apiClient(server),
    owner: parts[0],
    repo: parts[1],
    scope: WebworkAnnotationScope('github:${h.slug}/handbook'),
    clock: h.fixedNow,
    listConsistencyWindow: Duration.zero,
    diagnostics: log,
  );
}

/// A repository holding [n] annotated sections, written by a store of its own.
Future<FakeGitHubServer> repositoryOf(int n) async {
  final server = h.serverWithRepos();
  final writer = h.storeOn(server);
  for (final id in sectionIds(n)) {
    await writer.addTodo(id, h.fullTodo(title: 'Task $id'));
  }
  await writer.flush();
  await writer.dispose();
  server.requestLog.clear();
  return server;
}

List<WebworkDiagnosticEvent> findings(WebworkInMemoryDiagnostics log) => log
    .events
    .where((e) => e.operation == 'annotation.marker-index.incomplete')
    .toList();

void main() {
  test('D87-01: a complete enumeration reports nothing [0930]', () async {
    final server = await repositoryOf(5);
    final log = WebworkInMemoryDiagnostics();
    final store = storeWith(server, log);
    addTearDown(store.dispose);

    await store.load();

    expect(store.markerIndexComplete, isTrue, reason: 'the premise');
    expect(findings(log), isEmpty);
  });

  test('D87-02: `incomplete_results` is reported once, as that cause [0930]',
      () async {
    final server = await repositoryOf(5)..searchIncomplete = true;
    final log = WebworkInMemoryDiagnostics();
    final store = storeWith(server, log);
    addTearDown(store.dispose);

    await store.load();

    expect(store.markerIndexComplete, isFalse);
    final finding = findings(log).single;
    expect(finding.level, WebworkDiagnosticLevel.warn);
    expect(finding.fields['cause'],
        WebworkGitHubIssueAnnotationStore.markerEnumerationIncompleteResults);
    expect(finding.fields['repository'], h.slug);
    expect(finding.fields['reportedTotal'], 5);
    expect(finding.fields['known'], 5, reason: 'the label walk saw them');
    // Counts and locators, never content.
    expect(finding.fields.values.join(' '), isNot(contains('Task ')));
  });

  test('D87-03: the page ceiling is reported once, as that cause [0930]',
      () async {
    // Eleven sections at one per page: the store stops at its tenth page
    // with one still to come, which is the shape of a repository past the
    // 1000-result ceiling without a thousand issues.
    final server = await repositoryOf(11)..pageSizeOverride = 1;
    final log = WebworkInMemoryDiagnostics();
    final store = storeWith(server, log);
    addTearDown(store.dispose);

    await store.load();

    expect(store.markerIndexComplete, isFalse);
    final finding = findings(log).single;
    expect(finding.fields['cause'],
        WebworkGitHubIssueAnnotationStore.markerEnumerationPageCeiling);
    expect(finding.fields['page'], 10);
    expect(finding.fields['reportedTotal'], 10, reason: 'seen, not claimed');
  });

  test('D87-04: an index behind the local witness is reported as that '
      'cause [0930]', () async {
    final server = await repositoryOf(6);
    // Two issues the search index has not absorbed (a transfer, a burst).
    final numbers = server.repo(h.slug).issues.keys.toList()..sort();
    server.searchIndexExcludes.addAll(numbers.take(2));
    final log = WebworkInMemoryDiagnostics();
    final store = storeWith(server, log);
    addTearDown(store.dispose);

    await store.load();

    expect(store.markerIndexComplete, isFalse);
    final finding = findings(log).single;
    expect(finding.fields['cause'],
        WebworkGitHubIssueAnnotationStore.markerEnumerationBehindWitness);
    expect(finding.fields['reportedTotal'], 4);
    expect(finding.fields['known'], 6);
  });

  test('D87-05: the default sink discards, and the store behaves the same '
      '[0930]', () async {
    final server = await repositoryOf(5)..searchIncomplete = true;
    final store = h.storeOn(server);
    addTearDown(store.dispose);
    await store.load();
    expect(store.markerIndexComplete, isFalse);
  });
}
