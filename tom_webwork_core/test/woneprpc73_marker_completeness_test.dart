/// woneprpc73 — `total_count` describes the search index, not the repository.
///
/// The scale suite found this by being run. Against the live corpus repository
/// holding **460** markered issues, the marker search answered
/// `total_count: 283` with `incomplete_results: false`: a third of the
/// repository missing, reported as a complete answer — because from search's
/// point of view it *was* one. The list endpoint served all 460 at the same
/// instant, so the two indexes were a hundred and seventy-seven issues apart
/// and neither call said so.
///
/// woneprpc70's enumeration terminated on `seen >= total_count` and therefore
/// set `_markerIndexComplete` over a 62 %-complete index. That flag licenses a
/// resolution to read "the family label found nothing" as "no issue exists"
/// and create one — which is the duplicate the marker step exists to prevent,
/// reintroduced by believing a figure that was never about the repository.
///
/// The fix needs a **local** witness, and exactly one is available without
/// another request: the family-label walk that ran moments earlier. Every
/// issue this store creates carries both the label and the marker, so the
/// labelled set is a subset of the markered set, and a search total below the
/// labelled count proves the index is behind. It is a necessary condition and
/// not a sufficient one — a transferred issue has lost its label and is
/// outside the comparison — which is why what it buys is the removal of the
/// *silent* failure, not a guarantee.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';

import 'package:tom_webwork_testkit/fake_github_server.dart';
import 'woneprp6_github_issue_store_test.dart' as h;
import 'woneprpc70_marker_enumeration_test.dart' show searchesIn, sectionIds;

void main() {
  group('woneprpc73 the marker index needs a local witness', () {
    /// A repository whose search index is [behind] issues short of its list.
    Future<FakeGitHubServer> laggingSearch(int total, int behind) async {
      final server = h.serverWithRepos();
      final writer = h.storeOn(server);
      for (final id in sectionIds(total)) {
        await writer.addTodo(id, h.fullTodo(title: 'Task $id'));
      }
      await writer.flush();
      await writer.dispose();
      final numbers = server.repo(h.slug).issues.keys.toList()..sort();
      server.searchIndexExcludes.addAll(numbers.take(behind));
      return server;
    }

    test(
        'C73-15: a search total below the labelled count is not a complete '
        'index, however confidently search reports it [0921]', () async {
      final server = await laggingSearch(6, 2);
      // The refutation of the obvious reading: search is not *incomplete*, it
      // is complete about a smaller world. This is the exact shape the live
      // repository presented, and the one `incompleteResults` does not cover.
      expect(server.searchIndexExcludes, hasLength(2));

      final store = h.storeOn(server);
      addTearDown(store.dispose);
      await store.load();

      expect(store.markerIndexCoverage, (indexed: 4, known: 6),
          reason: 'the two figures, side by side — search says four, the '
              'label walk proved six');
      expect(store.markerIndexComplete, isFalse,
          reason: 'four cannot be every marker in a repository that holds at '
              'least six');
    });

    test(
        'C73-16: an index the store cannot trust goes on paying for its own '
        'search, rather than answering "no issue" [0921]', () async {
      final server = await laggingSearch(6, 2);
      final store = h.storeOn(server);
      addTearDown(store.dispose);
      await store.load();

      // The consequence, which is the whole point. A section the label walk
      // cannot see — transferred, so its labels were dropped — and which
      // search has not absorbed either: with a wrongly-complete index the
      // store concludes "no issue exists" and mints a second one.
      final orphan = sectionIds(7).last;
      final issue = server.repo(h.slug).issues.values.first;
      issue.labels.clear();
      issue.body = WebworkGitHubIssueAnnotationStore.encodeIssueBody(
        orphan,
        null,
        WebworkSectionAnnotations(),
      );
      server.searchIndexExcludes.add(issue.number);

      final before = server.repo(h.slug).issues.length;
      final mark = server.requestLog.length;
      await store.addComment(orphan, h.comment());
      await store.flush();

      expect(searchesIn(server, mark), greaterThan(0),
          reason: 'the per-section search is the transfer-recovery path and '
              'must not be skipped on an index that is behind');
      expect(server.repo(h.slug).issues, hasLength(before + 1),
          reason: 'search could not see it either, so a create is correct '
              'here — what is asserted is that the store ASKED');
    });

    test(
        'C73-17: a caught-up index is still trusted, so the fix costs the '
        'normal case nothing [0921]', () async {
      final server = await laggingSearch(6, 0);
      final store = h.storeOn(server);
      addTearDown(store.dispose);
      await store.load();

      expect(store.markerIndexCoverage, (indexed: 6, known: 6));
      expect(store.markerIndexComplete, isTrue);

      final mark = server.requestLog.length;
      await store.addTodo(sectionIds(7).last, h.fullTodo(title: 'Seventh'));
      await store.flush();
      expect(searchesIn(server, mark), 0,
          reason: 'woneprpc70s whole saving — a warm index resolves a new '
              'section without asking search anything');
    });

    test(
        'C73-18: a rescue is part of what search must account for, not part '
        'of the evidence that it did [0921]', () async {
      // THE CASE THAT DECIDES THE WITNESS. Three labelled issues search has
      // not absorbed, and three transferred ones — label-less, so invisible to
      // the walk — that it has. `total_count` is 3.
      //
      // Against the LABELLED count that is 3 >= 3: complete. And it is plainly
      // not: search holds none of the three it was being compared against.
      // Against everything the load has established exists it is 3 >= 6:
      // incomplete, which is the truth. Counting the rescues is therefore not
      // symmetry — it is the difference between the two answers.
      final server = await laggingSearch(6, 0);
      final numbers = server.repo(h.slug).issues.keys.toList()..sort();
      for (final number in numbers.take(3)) {
        server.repo(h.slug).issues[number]!.labels.clear();
      }
      server.searchIndexExcludes.addAll(numbers.skip(3));

      final store = h.storeOn(server);
      addTearDown(store.dispose);
      await store.load();

      expect(store.allSections(), hasLength(6),
          reason: 'three by label, three rescued by the marker search');
      expect(store.markerIndexCoverage, (indexed: 3, known: 6));
      expect(store.markerIndexComplete, isFalse,
          reason: 'search accounted for three of six, and the three it '
              'accounted for are exactly the ones the label walk could not '
              'have told it about');
    });

    test(
        'C73-19: a rescue that search did see leaves the index complete, so '
        'the stricter witness does not distrust a healthy one [0921]', () async {
      // The mirror of the case above, and the reason the witness is a count
      // rather than a rule about transfers: here search really does hold all
      // six, three of which the label walk missed. Nothing is behind, and a
      // witness that read every rescue as evidence of lag would make every
      // transferred repository permanently expensive.
      final server = await laggingSearch(6, 0);
      for (final issue in server.repo(h.slug).issues.values.take(3)) {
        issue.labels.clear();
      }
      final store = h.storeOn(server);
      addTearDown(store.dispose);
      await store.load();

      expect(store.allSections(), hasLength(6));
      expect(store.markerIndexCoverage, (indexed: 6, known: 6));
      expect(store.markerIndexComplete, isTrue);
    });

    test(
        'C73-20: an empty repository is completely enumerated, and says so '
        '[0921]', () async {
      // The degenerate case, named because the comparison is `>=`: zero is not
      // less than zero, so an empty scope must read as complete rather than as
      // an index that is behind. A store that started life distrusting its own
      // index would pay a search for every section it ever created.
      final server = h.serverWithRepos();
      final store = h.storeOn(server);
      addTearDown(store.dispose);
      await store.load();

      expect(store.markerIndexCoverage, (indexed: 0, known: 0));
      expect(store.markerIndexComplete, isTrue);
    });
  });
}
