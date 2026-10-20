/// woneprpc61 — the D11 §7.3 offline queue is durable in the shipped build.
///
/// §7.3's contract is that a write made while GitHub is unreachable *survives*:
/// `flush()` succeeds precisely because the work has moved somewhere durable
/// rather than staying in memory. `WebworkGitHubIssueAnnotationStore` defaults
/// its journal to `WebworkMemoryAnnotationJournal`, and until this test existed
/// **every composition root took that default** — so the one property the
/// queue exists for held in the store's own suite, where a test supplied a
/// journal, and in no build a user could install.
///
/// Asserted structurally rather than by a round trip, because reaching the
/// failure through the store means letting a real `GitHubApiClient` try a real
/// socket. What the root is responsible for is *which journal it hands over*,
/// and that is exactly what this reads.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

const _handbook = WebworkAnnotationScope('github:acme/docs/handbook');
const _manual = WebworkAnnotationScope('github:acme/docs/manual');

WebworkKeyProvider _keys() => WebworkKeyProvider();

Future<WebworkGitHubIssueAnnotationStore> _issueStore(
  TomBundleMedium medium,
  WebworkAnnotationScope scope,
) async {
  final factory = webworkAnnotationStores(
    keys: _keys(),
    tokens: TomInMemoryTokenSource(const [
      TomToken(host: TomGitHubStorage.host, secret: 'ghp_x'),
    ]),
    journalMedium: medium,
    storageBackends: const [TomLocalFileSystemStorage()],
  );
  final built =
      await factory(scope, WebworkAnnotationBackend.githubIssues, null);
  return built.store as WebworkGitHubIssueAnnotationStore;
}

void main() {
  group('woneprpc61 the desktop root hands over a durable queue', () {
    test(
        'WONEPRPC61-27: the Issues store gets a medium-backed journal, not the '
        'in-memory default [0921]', () async {
      final medium = TomMemoryBundleMedium();
      final store = await _issueStore(medium, _handbook);

      final journal = store.journal;
      expect(journal, isA<WebworkMediumAnnotationJournal>(),
          reason: 'an in-memory queue cannot fail the durability property '
              'because it cannot be asked about it');
      expect((journal as WebworkMediumAnnotationJournal).medium,
          same(medium));
      await store.dispose();
    });

    test(
        'WONEPRPC61-28: and each folder gets its own file, so a replay cannot '
        'push one repository\'s annotations into another [0921]', () async {
      final medium = TomMemoryBundleMedium();
      final one = await _issueStore(medium, _handbook);
      final two = await _issueStore(medium, _manual);

      final pathOne = (one.journal as WebworkMediumAnnotationJournal).path;
      final pathTwo = (two.journal as WebworkMediumAnnotationJournal).path;
      expect(pathOne, isNot(pathTwo));
      expect(pathOne, WebworkMediumAnnotationJournal.pathFor(_handbook));
      await one.dispose();
      await two.dispose();
    });

    test(
        'WONEPRPC61-29: an entry queued by one store is found by the next one '
        'over the same medium — the restart case [0921]', () async {
      final medium = TomMemoryBundleMedium();
      final before = await _issueStore(medium, _handbook);
      await before.journal.append(
        sectionId: 'c6100000-2222-4000-8000-000000000001',
        kind: WebworkAnnotationKind.comment,
        change: WebworkAnnotationChangeKind.added,
        id: 'c6100000-2222-4000-8000-00000000000a',
        payload: const {'body': 'written on a train'},
      );
      await before.dispose();

      final after = await _issueStore(medium, _handbook);
      expect((await after.journal.pending()).single.id,
          'c6100000-2222-4000-8000-00000000000a');
      await after.dispose();
    });
  });
}
