/// wonecodeprpd13 — losing a race while a document does not exist remotely.
///
/// A save that loses its compare-and-swap converges: it re-reads the
/// container, merges per section, and retries. Every lost-race test before
/// this one raced two writers over a document that already existed, so there
/// was always a container to re-read.
///
/// There need not be. On a git backend the compare-and-swap is on the
/// *branch*, so a save loses whenever anything moves the branch inside its
/// read-modify-write window — including a stranger saving a different
/// document. When ours does not exist remotely, "theirs" is empty: there is
/// nothing to read and nothing to merge, and the working copy is already the
/// whole truth. Reading anyway turned a conflict the retry loop was built to
/// absorb into `TomContainerNotFoundException` on a user's first save.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:test/test.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'package:tom_github_api/testing.dart';
import 'support/sync_workspace.dart';

const mine = 'github:$slug/library/mine.webwork';

void main() {
  group('wonecodeprpd13 a lost race with no remote container', () {
    late FakeGitHubServer server;
    late ({TomGitHubStorage storage, WebworkDocumentStore store}) a;
    late ({TomGitHubStorage storage, WebworkDocumentStore store}) b;

    setUp(() {
      server = FakeGitHubServer();
      server.repo(slug);
      // An initialized branch: no bootstrap and no replica lag take part.
      server.commitFiles(slug, {'other.txt': 'x'});
      a = device(server);
      b = device(server);
    });

    tearDown(() {
      a.store.close();
      b.store.close();
    });

    test('WONECODEPRPD13-1: a new document whose first save loses the branch '
        'race is created on the retry', () async {
      server.beforeRefUpdate =
          () => server.commitFiles(slug, {'someone-else.txt': 'y'});

      final result = await a.store.create(mine, seedDoc(), now: t0);

      expect(result.attempts, 2, reason: 'one lost race, one retry');
      expect(result.conflicts, isEmpty,
          reason: 'nothing of ours was contended; a stranger moved the '
              'branch');
      final read = await b.store.open(mine);
      expect(textOf(read.document, idIntro), 'original intro');
      expect(read.head, result.head);
    });

    test('WONECODEPRPD13-2: two devices creating two different documents at '
        'the same moment both succeed', () async {
      const theirs = 'github:$slug/library/theirs.webwork';
      var raced = false;
      // B's whole create lands inside A's window. `beforeRefUpdate` is
      // synchronous, so the competing commit is B's content placed directly.
      server.beforeRefUpdate = () {
        raced = true;
        server.commitFiles(slug, {'library/theirs.webwork/placeholder': 'b'});
      };

      final result = await a.store.create(mine, seedDoc(), now: t0);

      expect(raced, isTrue);
      expect(result.attempts, 2);
      expect(await a.storage.headOf(mine), isNotNull);
      expect(await a.storage.headOf(theirs), isNotNull,
          reason: 'the retry built on the winner rather than over it');
    });

    test('WONECODEPRPD13-3: a document DELETED remotely between our read and '
        'our save is written back whole, and says it needed a retry',
        () async {
      await a.store.create(mine, seedDoc(), now: t0);
      final open = await a.store.open(mine);
      final headBefore = open.head;
      expect(headBefore, isNotNull);

      await b.storage.delete(mine);
      expect(await b.storage.headOf(mine), isNull);

      editInPlace(open, idIntro, 'A kept writing', when: at(3));
      final result = await a.store.save(open, now: at(3));

      // Not the create route: this save *expected* a head and met none.
      expect(result.attempts, 2);
      expect(result.conflicts, isEmpty);
      final read = await b.store.open(mine);
      expect(textOf(read.document, idIntro), 'A kept writing');
      expect(textOf(read.document, idTasks), 'original tasks',
          reason: 'the container was gone, so the retry wrote every section '
              'and not only the one that changed');
      expect(read.document.sections.keys,
          containsAll([idRoot, idIntro, idTasks]));
    });

    test('WONECODEPRPD13-4: after such a save the handle is a normal one — '
        'the next save is uncontended and merges against what landed',
        () async {
      server.beforeRefUpdate =
          () => server.commitFiles(slug, {'someone-else.txt': 'y'});
      final open = WebworkOpenDocument(locator: mine, document: seedDoc());
      await a.store.save(open, now: t0);

      editInPlace(open, idTasks, 'second save', when: at(2));
      final second = await a.store.save(open, now: at(2));

      expect(second.attempts, 1);
      expect(textOf((await b.store.open(mine)).document, idTasks),
          'second save');
    });

    test('WONECODEPRPD13-5: a container that is THERE and unreadable still '
        'fails — absence is decided before the read, not by catching it',
        () async {
      // The competing writer leaves something at our locator that is not a
      // document. The retry must meet it and say so, not treat "could not
      // read" as "was not there" and write over it.
      server.beforeRefUpdate = () => server.commitFiles(
          slug, {'library/mine.webwork/webwork.yaml': 'not: [a, manifest'});

      await expectLater(
        a.store.create(mine, seedDoc(), now: t0),
        throwsA(isNot(isA<TomCasExhaustedException>())),
      );
      final tree = await a.storage.list(mine);
      expect(tree.map((e) => e.path), ['webwork.yaml'],
          reason: 'nothing of ours was written over what was found');
    });
  });
}
