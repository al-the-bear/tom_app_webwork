/// woneprpc70 — a create-flush stops paying two searches per new section.
///
/// woneprpb20 measured the three flush shapes and found the binding constraint
/// is not the 5000/hour core quota but the **30-requests-per-minute search
/// budget**, which a create-flush spends at exactly 2.0 searches per new
/// section: §6.1's flush resolves each new section twice, and each pass ends
/// in a marker search. That is 15 new sections a minute. At n=50 the flush
/// drew four throttles and issued 145 searches for 50 sections.
///
/// The search is the last step of the §6.1 resolution order, and §6.1.1 says
/// an implementation MAY skip it when its index is warm — but MUST NOT when
/// cold, because the marker search is the transfer-recovery path.
///
/// **The warm index had to be built from the marker, not from the family
/// label.** That is the decision this file pins, and the reason is measured
/// rather than argued: `WONEPRP6-30` shows an issue arriving by transfer with
/// its labels *dropped*. A label-built index therefore cannot see it, so
/// trusting one would turn "the label found nothing" into "no issue exists"
/// and create a duplicate — losing §6.1's guarantee silently, in the normal
/// case of a store that has loaded. Enumerating the marker once, at load,
/// answers the same question the per-section search asks, for every section at
/// once, and keeps the guarantee.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';

import 'package:tom_webwork_testkit/fake_github_server.dart';
import 'woneprp6_github_issue_store_test.dart' as h;

int searchesIn(FakeGitHubServer server, [int from = 0]) => server.requestLog
    .skip(from)
    .where((r) => r.startsWith('GET /search/issues'))
    .length;

List<String> sectionIds(int n) => [
  for (var i = 1; i <= n; i++)
    'c7000000-0000-4a5b-8c6d-${i.toString().padLeft(12, '0')}',
];

void main() {
  group('woneprpc70 a warm store creates without searching', () {
    test('C70-01: a create-flush over a loaded store spends zero searches '
        '[0921]', () async {
      final server = h.serverWithRepos();
      final store = h.storeOn(server);
      addTearDown(store.dispose);
      await store.load();

      final mark = server.requestLog.length;
      for (final id in sectionIds(5)) {
        await store.addTodo(id, h.fullTodo(title: 'Task $id'));
      }
      await store.flush();

      expect(server.repo(h.slug).issues, hasLength(5));
      expect(
        searchesIn(server, mark),
        0,
        reason:
            'ten searches at 2.0 per new section is what bound a '
            'create-flush to fifteen sections a minute',
      );
    });

    test('C70-02: the load pays one enumeration for the whole repository '
        '[0921]', () async {
      // Where the cost went. Two searches per *section* became a bounded
      // number of pages per *repository*, paid once — which is the same shape
      // the family-label walk already had.
      final server = h.serverWithRepos();
      final store = h.storeOn(server);
      addTearDown(store.dispose);

      final mark = server.requestLog.length;
      await store.load();

      expect(searchesIn(server, mark), 1);
    });

    test('C70-03: an edit-flush still spends nothing [0921]', () async {
      // The shape a working session actually has, and the one that was
      // already free. It must stay free: a resolution that hits the number
      // cache never reaches the label query, let alone the search.
      final server = h.serverWithRepos();
      final store = h.storeOn(server);
      addTearDown(store.dispose);
      await store.load();
      for (final id in sectionIds(3)) {
        await store.addTodo(id, h.fullTodo(title: 'Task $id'));
      }
      await store.flush();

      final mark = server.requestLog.length;
      await store.addComment(sectionIds(3).first, h.comment());
      await store.flush();

      expect(searchesIn(server, mark), 0);
    });

    test('C70-04: no section acquires a second issue [0921]', () async {
      // §6.1.1's own guarantee, restated against the cheaper path: the whole
      // point of the searches being skipped is that the question was already
      // answered, not that it stopped being asked.
      final server = h.serverWithRepos();
      final store = h.storeOn(server);
      addTearDown(store.dispose);
      await store.load();

      for (final id in sectionIds(6)) {
        await store.addTodo(id, h.fullTodo(title: 'Task $id'));
      }
      await store.flush();
      // A second flush over the same sections must resolve them, not recreate
      // them.
      for (final id in sectionIds(6)) {
        await store.addComment(id, h.comment());
      }
      await store.flush();

      final issues = server.repo(h.slug).issues.values.toList();
      expect(issues, hasLength(6));
      expect(
        issues
            .map((i) => WebworkGitHubIssueAnnotationStore.sectionIdOf(i.body))
            .toSet(),
        sectionIds(6).toSet(),
        reason: 'six issues over six distinct sections',
      );
    });
  });

  group('woneprpc70 the guarantee the skip must not cost', () {
    test('C70-05: a transferred issue is in the warm index, so it is not '
        'recreated [0921]', () async {
      // The case that decides the design. The issue arrives with its labels
      // dropped, so the family-label walk cannot see it — and a store that
      // trusted a label-built index would resolve "no issue" and create a
      // duplicate for a section that already has one.
      final server = h.serverWithRepos([h.slug, h.archiveSlug]);
      final origin = h.storeOn(server);
      await origin.addTodo(h.idTasks, h.fullTodo());
      await origin.flush();
      await origin.dispose();

      final mover = h.apiClient(server);
      await mover.transferIssue(
        owner: 'al-the-bear',
        repo: 'docs',
        number: h.onlyIssue(server).number,
        targetRepoSlug: h.archiveSlug,
      );
      mover.close();
      expect(
        h.onlyIssue(server, h.archiveSlug).labels,
        isEmpty,
        reason: 'the premise: GitHub dropped them on the way in',
      );

      final store = h.storeOn(server, repoSlug: h.archiveSlug);
      addTearDown(store.dispose);
      await store.load();
      await store.addComment(h.idTasks, h.comment());
      await store.flush();

      expect(
        server.repo(h.archiveSlug).issues,
        hasLength(1),
        reason: 'resolved, not recreated',
      );
      expect(store.annotationsFor(h.idTasks).todos.single, h.fullTodo());
    });

    test('C70-06: the rescued issue gets its labels back when it is used, '
        'not when it is found [0921]', () async {
      // Re-labelling everything the enumeration finds would turn a read-only
      // load into a burst of mutative writes against the ~80/minute
      // content-creation limit (§6.1.2) — on exactly the path whose cheapness
      // is the point. So the heal is lazy: it happens when the section is
      // actually resolved.
      final server = h.serverWithRepos([h.slug, h.archiveSlug]);
      final origin = h.storeOn(server);
      await origin.addTodo(h.idTasks, h.fullTodo());
      await origin.flush();
      await origin.dispose();

      final mover = h.apiClient(server);
      await mover.transferIssue(
        owner: 'al-the-bear',
        repo: 'docs',
        number: h.onlyIssue(server).number,
        targetRepoSlug: h.archiveSlug,
      );
      mover.close();

      final store = h.storeOn(server, repoSlug: h.archiveSlug);
      addTearDown(store.dispose);
      await store.load();
      expect(
        h.onlyIssue(server, h.archiveSlug).labels,
        isEmpty,
        reason: 'the load found it and wrote nothing',
      );

      await store.addComment(h.idTasks, h.comment());
      await store.flush();

      expect(
        h.onlyIssue(server, h.archiveSlug).labels,
        contains(WebworkGitHubIssueAnnotationStore.sectionLabel(h.idTasks)),
        reason: 'healed on use, so the issue rejoins the family-label walk',
      );
    });

    test('C70-07: an enumeration that could not see everything licenses '
        'nothing [0921]', () async {
      // The anti-vacuity half, and the one that keeps the skip honest. GitHub
      // answers `incomplete_results` under load and past its 1000-result
      // ceiling. An index that claimed to be whole would answer "no issue" for
      // sections it never reached — which is the duplicate this whole design
      // exists to avoid, reintroduced by trusting a partial answer.
      final server = h.serverWithRepos()..searchIncomplete = true;
      final store = h.storeOn(server);
      addTearDown(store.dispose);
      await store.load();

      final mark = server.requestLog.length;
      for (final id in sectionIds(2)) {
        await store.addTodo(id, h.fullTodo(title: 'Task $id'));
      }
      await store.flush();

      expect(
        searchesIn(server, mark),
        greaterThan(0),
        reason:
            'every resolution goes on paying for its own search when the '
            'index cannot be trusted',
      );
      expect(server.repo(h.slug).issues, hasLength(2));
    });

    test('C70-08: the enumeration pages, and completeness is read from the '
        'total rather than assumed [0921]', () async {
      // Every issue is label-less, so the family-label walk finds *nothing*
      // and the enumeration is the only route to any of them. That is what
      // makes the paging observable: an enumeration that declared itself whole
      // after its first page would index a prefix and lose the rest, and with
      // `_markerIndexComplete` set it would then answer "no issue" for them —
      // the duplicate this design exists to avoid, reintroduced by trusting a
      // partial answer.
      final server = h.serverWithRepos();
      final writer = h.storeOn(server);
      for (final id in sectionIds(7)) {
        await writer.addTodo(id, h.fullTodo(title: 'Task $id'));
      }
      await writer.flush();
      await writer.dispose();
      for (final issue in server.repo(h.slug).issues.values) {
        issue.labels.clear();
      }

      server.pageSizeOverride = 2;
      final reader = h.storeOn(server);
      addTearDown(reader.dispose);
      await reader.load();

      expect(
        reader.allSections().map((e) => e.key).toSet(),
        sectionIds(7).toSet(),
        reason: 'four pages of two, not one page called whole',
      );

      // And the index it built is trusted: a further create spends no search.
      server.pageSizeOverride = null;
      final mark = server.requestLog.length;
      await reader.addTodo(sectionIds(8).last, h.fullTodo(title: 'Eighth'));
      await reader.flush();
      expect(searchesIn(server, mark), 0);
      expect(server.repo(h.slug).issues, hasLength(8));
    });
  });
}
