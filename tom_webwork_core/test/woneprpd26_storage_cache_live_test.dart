/// woneprpd26 — the D3 §3 cache against a **real repository**.
///
/// The fake proves the mechanics. This proves the one assumption they rest
/// on: that an ETag GitHub handed to one client is honoured when *another*
/// client presents it — a second process, with its own connection and no
/// memory of the first. If it were not, `meta/` would be a store of questions
/// GitHub answers in full every time, and the cache would save the tree read
/// and never the quota.
///
/// Opt-in, like every live suite here: skipped without `GITHUB_TEST_TOKEN`,
/// and on the fleet's classic PAT it needs `WEBWORK_ALLOW_WIDE_TOKEN=1`. See
/// `woneprp5_github_storage_live_test.dart` for the credential contract.
@Timeout(Duration(minutes: 30))
library;

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';

import 'support/github_live.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000000001';
const idIntro = '7f3c9e21-2222-4a5b-8c6d-000000000002';

final t0 = DateTime.utc(2026, 9, 29, 12);

WebworkDocument sampleDoc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Cached Handbook',
    type: WebworkSectionType.container,
    created: t0,
    modified: t0,
    children: [WebworkChild(ref: WebworkRef(sectionId: idIntro))],
  ));
  doc.attachSection(WebworkSection(
    id: idIntro,
    headline: 'Introduction',
    type: WebworkSectionType.text,
    created: t0,
    modified: t0,
    content: {'text': 'Read once, kept.'},
  ));
  return doc;
}

void main() {
  final config = GitHubLiveConfig.fromEnvironment();
  if (config == null) {
    registerLiveSkip('WONEPRPD26-LIVE', 'the cache against a real repository');
    return;
  }

  late GitHubApiClient owner;
  late GitHubLiveBranch scratchBranch;
  // False until `setUpAll` has made the branch. A run the credential
  // preflight refuses never does, and `tearDownAll` runs all the same: it
  // must still reach the lock's release, or the next suite waits for the
  // lock to go stale.
  var scratchBranchMade = false;
  late LiveGitHubLock lock;
  final opened = <WebworkDocumentStore>[];

  setUpAll(() async {
    lock = await LiveGitHubLock.acquire('woneprpd26-cache');
    owner = GitHubApiClient(token: config.token);
    scratchBranch = await GitHubLiveBranch.create(
      owner,
      repoSlug: config.repo,
      suite: 'cache',
    );
    scratchBranchMade = true;
  });

  tearDownAll(() async {
    for (final store in opened) {
      store.close();
    }
    if (scratchBranchMade) await scratchBranch.dispose();
    owner.close();
    await lock.release();
  });

  /// One launch: a backend and a cache object, both new, over [medium].
  ({WebworkGitHubStorage storage, WebworkDocumentStore store}) process(
    TomBundleMedium medium,
  ) {
    final storage = WebworkGitHubStorage(
      tokens: TomInMemoryTokenSource([
        TomToken(host: WebworkGitHubStorage.host, secret: config.token),
      ]),
      cache: TomStorageCache(medium: medium),
    );
    final store = WebworkDocumentStore(
      backends: [storage],
      codecs: const [WebworkBundleDocumentCodec()],
    );
    opened.add(store);
    return (storage: storage, store: store);
  }

  test(
      'WONEPRPD26-L1: an ETag kept on disk by one process is honoured for the '
      'next — the second launch opens the document on 304s alone [0929]',
      () async {
    final locator =
        scratchBranch.locator('${liveRunPrefix()}/cached.webwork');
    final medium = TomMemoryBundleMedium();

    final writer = process(medium);
    final saved = await writer.store.create(locator, sampleDoc(), now: t0);
    await settleObject(writer.storage, locator, expected: saved.head);

    // The launch after a save: the save left no ETag, so the ref is answered
    // in full once — and nothing the save wrote is fetched.
    final second = process(medium);
    final reopened = await second.store.open(locator);
    expect(reopened.head, saved.head);
    expect(
      reopened.document.sections[idIntro]!.content['text'],
      'Read once, kept.',
    );

    // The launch after that presents the ETag the second one was given.
    final third = process(medium);
    final again = await third.store.open(locator);
    expect(again.head, saved.head);
    expect(
      again.document.sections[idIntro]!.content['text'],
      'Read once, kept.',
    );
    final counts = third.storage.requestCounts;
    expect(counts.requests, greaterThan(0));
    expect(counts.notModified, counts.requests,
        reason: 'every request of the third launch was answered 304; it '
            'issued ${counts.requests}, of which ${counts.notModified} were');
  });
}
