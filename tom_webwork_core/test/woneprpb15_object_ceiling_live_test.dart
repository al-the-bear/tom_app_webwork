/// woneprpb15 — the per-object ceiling, against a **real repository**.
///
/// `woneprpb15_object_ceiling_test.dart` pins the shape the decision took in
/// code. This pins the decision's one empirical claim: that
/// [WebworkGitHubStorage.maxBlobBytes] is genuinely the boundary, so a D21
/// ingest clamp built on it refuses exactly what would have failed and accepts
/// exactly what would have landed. A fake cannot establish that — it can only
/// repeat the constant back.
///
/// It also pins the finding the atomicity decision rests on: several objects in
/// **one** commit are not measured against a shared budget, so D3 §2.3's "one
/// save = one atomic commit" holds for an asset-bearing document.
///
/// ```bash
/// export GITHUB_TEST_TOKEN=…                   # Contents: read & write
/// export GITHUB_TEST_REPO=owner/repo           # optional; workspace default
/// dart test test/woneprpb15_object_ceiling_live_test.dart
/// ```
///
/// **Which credential.** The requirement is **Contents: read & write** on that one repository —
/// a permission set, not a kind of token. This suite creates a branch per run,
/// so `GitHubLiveBranch` **refuses a classic PAT carrying `repo`**: that scope
/// reaches every repository the account can reach, and the scratch-repo
/// convention is a convention rather than a boundary. The fleet's token *is*
/// such a PAT (`ghp_`, measured by `woneprpb22`), so running this suite on it
/// needs `WEBWORK_ALLOW_WIDE_TOKEN=1`. A fine-grained PAT scoped to the
/// scratch repository is the intended credential and has **never been held by
/// this fleet** — nothing here reports that it works. See
/// `support/github_live_config.dart` for the whole contract.
///
/// **This suite is slow and bandwidth-hungry by nature** — roughly 130 MiB of
/// upload at the ~1.5 MiB/s the API sustains, so budget a few minutes. That is
/// not incidental: the thing being measured *is* how a very large object is
/// treated, and there is no small version of that question. It is skipped
/// without a token, like every other live suite.
///
/// **Serialised against every other live suite** (woneprpc80). They share one
/// repository, one hourly quota and one 30/minute search budget, so they may
/// not run together.
///
/// The serialisation is the **runner's**: `tool/run_live_tests.dart` passes
/// `--concurrency=1`. It has to be, because a suite that queues inside its own
/// `setUpAll` is charged for the wait against a budget it does not control —
/// measured, a library `@Timeout` does not bound `setUpAll` at all, so the
/// annotation below buys this suite nothing to queue in. It is here for this
/// suite's own long tests and for nothing else.
///
/// [LiveGitHubLock] is still taken, as the guard for every path that is not the
/// runner: a plain `dart test` over the package starts the live suites together
/// whenever a credential is in the environment, and a second machine using the
/// same token starts its own. The lock is a ref in the scratch repository, taken
/// and heartbeated by fast-forward pushes, so it serialises suites **across
/// hosts**, not only within one. Queueing there is correct but can outlast a
/// `setUpAll`; a loud timeout is the acceptable failure, two suites on one
/// repository is not.
@Timeout(Duration(minutes: 30))
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';

import 'support/github_live.dart';

const mib = 1024 * 1024;

/// Incompressible bytes, so git's own zlib cannot make a large object look
/// small. This is the realistic case rather than a hostile one: a JPEG or a PNG
/// — the assets D21 stores — is already compressed.
Uint8List noise(int bytes, int seed) {
  final random = Random(seed);
  final out = Uint8List(bytes);
  for (var i = 0; i < bytes; i++) {
    out[i] = random.nextInt(256);
  }
  return out;
}

void main() {
  final config = GitHubLiveConfig.fromEnvironment();
  if (config == null) {
    registerLiveSkip('B15L', 'the GitHub per-object ceiling');
    return;
  }

  late GitHubApiClient client;
  late GitHubLiveBranch branch;
  // False until `setUpAll` has made the branch. A run the credential
  // preflight refuses never does, and `tearDownAll` runs all the same: it
  // must still reach the lock's release, or the next suite waits for the
  // lock to go stale.
  var branchMade = false;
  late WebworkGitHubStorage storage;

  late LiveGitHubLock lock;
  setUpAll(() async {
    lock = await LiveGitHubLock.acquire('woneprpb15-object-ceiling');
    client = GitHubApiClient(token: config.token);
    branch = await GitHubLiveBranch.create(
      client,
      repoSlug: config.repo,
      suite: 'b15',
    );
    branchMade = true;
    storage = WebworkGitHubStorage.withClient(client);
  });

  tearDownAll(() async {
    // Order matters, and only in one direction: the storage shares this suite's
    // client, so closing it first would leave the branch undeletable.
    if (branchMade) await branch.dispose();
    storage.close();
    await lock.release();
  });

  test(
    'B15L-1: an object at the published ceiling is accepted [0803]',
    () async {
      final locator = branch.locator('b15/at-ceiling.webwork.kdbx');
      final head = await storage.commit(
        locator,
        WebworkChangeset(writes: {
          WebworkChangeset.containerPath:
              noise(WebworkGitHubStorage.maxBlobBytes, 1),
        }),
        message: 'b15: an object exactly at the published ceiling',
      );
      expect(head, isNotEmpty);
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'B15L-2: the next size up is refused — and refused as a storage failure, '
    'not as a raw GitHub error [0803]',
    () async {
      // Exactly 40 MiB: the smallest size the measurement found to be refused.
      // Asserting the *type* matters as much as the refusal: a D21 ingest clamp
      // that has to catch `GitHubException` would be reaching through the
      // storage port at the one moment the port exists to insulate it.
      final locator = branch.locator('b15/over-ceiling.webwork.kdbx');
      await expectLater(
        storage.commit(
          locator,
          WebworkChangeset(writes: {
            WebworkChangeset.containerPath: noise(40 * mib, 2),
          }),
          message: 'b15: one byte-range past the ceiling',
        ),
        throwsA(isA<WebworkStorageException>()),
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'B15L-3: many objects in one commit are not measured against a shared '
    'budget — the ceiling is per object [0803]',
    () async {
      // Six 8 MiB parts is 48 MiB in a single tree/commit/ref — past what any
      // single object may be, and it lands. (The full probe went to 96 MiB
      // across twelve blobs; six is the same claim at a size a test suite can
      // afford to repeat.)
      final locator = branch.locator('b15/bundle.webwork');
      final writes = <String, Uint8List>{
        for (var i = 0; i < 6; i++) 'part-$i.bin': noise(8 * mib, 10 + i),
      };
      expect(
        writes.values.fold<int>(0, (sum, bytes) => sum + bytes.length),
        greaterThan(WebworkGitHubStorage.maxBlobBytes),
        reason: 'the point of the test is a save larger than one object may be',
      );
      final head = await storage.commit(
        locator,
        WebworkChangeset(writes: writes),
        message: 'b15: 32 MiB across four objects in one commit',
      );
      expect(head, isNotEmpty);
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'B15L-4: a Git-LFS filter does not apply — the git data API stores raw '
    'bytes, not a pointer [0803]',
    () async {
      // LFS is a client-side clean/smudge filter; this backend writes objects
      // through the REST API, which never consults `.gitattributes`. So Webwork
      // cannot opt *into* LFS through this backend — and, the direction that
      // actually bites, a repository where a git client pushed LFS content will
      // hand `readBytes` a ~130-byte pointer instead of an image.
      final attributes = branch.locator('.gitattributes');
      await storage.commit(
        attributes,
        WebworkChangeset(writes: {
          WebworkChangeset.containerPath: Uint8List.fromList(
            '*.bin filter=lfs diff=lfs merge=lfs -text\n'.codeUnits,
          ),
        }),
        message: 'b15: track *.bin with LFS',
      );

      final tracked = branch.locator('b15/lfs-probe.webwork.kdbx');
      final payload = noise(mib, 99);
      await storage.commit(
        tracked,
        WebworkChangeset(
            writes: {WebworkChangeset.containerPath: payload}),
        message: 'b15: write to an LFS-tracked path through the data API',
      );

      final stored = await storage.readBytes(tracked);
      expect(stored.length, payload.length,
          reason: 'an LFS pointer would be ~130 bytes');
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
