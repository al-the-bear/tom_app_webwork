/// woneprpc63 — the D11 §5 composition root, against a **real repository**.
///
/// `woneprp6_github_issue_store_live_test.dart` proves the Issues backend works
/// by constructing `TomGitHubIssueAnnotationStore` directly. That leaves
/// the one function that knows all three transports — `webworkAnnotationStores`
/// — proven only against a fake token and a fake folder, and it is exactly
/// where a wrong `GitHubApiClient`, a missing token source, or a swallowed
/// `TomAnnotationBackendUnavailable` would hide.
///
/// So this suite starts one level up, at `TomAnnotationController.retain`,
/// and never names a store class to build one. §5's resolution and the root's
/// construction are one act from a caller's point of view, and a fallback could
/// only be introduced between them.
///
/// Three properties, one per test:
///
/// 1. **It really is the Issues backend, and it really round-trips.** A comment,
///    an anchored todo and a sidecar appointment through GitHub and back into a
///    second controller with its own client and empty cache.
/// 2. **No ambient credential.** Run with `GITHUB_TEST_TOKEN` in the
///    environment and an *empty* `TomTokenSource`, the factory must still
///    refuse. The offline suite proves it refuses when nothing is configured;
///    this proves it does not reach past its token source to something that is.
///    Refusing is the whole of D11 §5 — a sidecar store here would write a
///    user's review comments into a file beside the document while they
///    believed they were filing issues.
/// 3. **Disposing the store does not disturb storage.** The issue store owns
///    and closes its own `GitHubApiClient`; a separately registered
///    `TomGitHubStorage` holds another. If the root ever shared one,
///    closing an annotation folder would break every subsequent document read —
///    and nothing below the composition root could see it, because each half is
///    correct on its own.
///
/// Skipped without a credential, like every other live suite:
///
/// ```bash
/// export GITHUB_TEST_TOKEN=…              # Contents RW + Issues RW
/// export GITHUB_TEST_REPO=owner/repo      # optional; workspace default
/// flutter test test/woneprpc63_annotation_factory_live_test.dart
/// ```
///
/// **Which credential.** The requirement is **Contents: read & write and Issues: read & write** on that one repository —
/// a permission set, not a kind of token. Exercised under the fleet's
/// **classic** PAT (`ghp_` carrying `repo`, measured by `woneprpb22`); this
/// suite creates no branch, so `GitHubLiveBranch`'s scope refusal does not
/// reach it. A fine-grained PAT with the same permission should also work and
/// has **not** been tried — this fleet has never held one. See
/// `package:tom_test_support/github_live.dart` for the whole contract.
///
/// The credential-scope refusal `GitHubLiveBranch` enforces is deliberately not
/// repeated here, for the reason the sibling Issues suite does not enforce it
/// either: that refusal is about the per-run *branch* being a convention rather
/// than a boundary, and nothing in this file writes git data.
library;
// Section references: D11

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:uuid/uuid.dart';

import 'package:tom_test_support/github_live.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const _uuid = Uuid();
final _t0 = DateTime.utc(2026, 9, 21, 9);

void main() {
  final config = TomGitHubLiveConfig.fromEnvironment();
  if (config == null) {
    test(
      'WONEPRPC63-LIVE: skipped — '
      '${tomLiveSkipTitle('the composition root against real Issues')} [0921]',
      () {},
      skip: tomLiveSkipReason(),
    );
    return;
  }

  final owner = config.repo.split('/')[0];
  final name = config.repo.split('/')[1];
  final folder = 'github:${config.repo}/woneprpc63';
  final locator = '$folder/handbook.webwork.kdbx';

  /// Issues this run opened, closed again in `tearDown`. GitHub's REST API
  /// cannot delete an issue, so closing is the tidiest exit available.
  final opened = <int>[];
  final controllers = <TomAnnotationController>[];

  /// A controller wired the way `tom_webwork_app` wires the real one: the
  /// §5 pin in the settings group, and the root's own factory underneath.
  TomAnnotationController controllerWith({
    Iterable<TomToken> tokens = const [
      TomToken(host: TomGitHubStorage.host, secret: ''),
    ],
    TomAnnotationBackend backend = TomAnnotationBackend.githubIssues,
  }) {
    final controller = TomAnnotationController(
      scopeFor: webworkAnnotationScopeFor,
      settings: TomCollaborationSettings(backends: {folder: backend}),
      createStore: webworkAnnotationStores(
        keys: TomKdbxKeyProvider(),
        tokens: TomInMemoryTokenSource(tokens),
        journalMedium: TomMemoryBundleMedium(),
        storageBackends: const [TomLocalFileSystemStorage()],
      ),
    );
    controllers.add(controller);
    return controller;
  }

  Iterable<TomToken> liveToken() => [
    TomToken(host: TomGitHubStorage.host, secret: config.token),
  ];

  tearDown(() async {
    for (final controller in controllers) {
      controller.dispose();
    }
    controllers.clear();

    if (opened.isEmpty) return;
    final client = GitHubApiClient(token: config.token);
    for (final number in opened) {
      try {
        await client.closeIssue(owner: owner, repo: name, number: number);
      } on GitHubException {
        // Best effort: an issue left open is untidy, not harmful.
      }
    }
    opened.clear();
    client.close();
  });

  /// The live store [controller] resolved for the test folder.
  TomGitHubIssueAnnotationStore issueStoreOf(
    TomAnnotationController controller,
  ) {
    final store = controller.storeForScope(
      TomAnnotationScope(names: webworkCollaborationNames, folder),
    );
    expect(store, isNotNull, reason: 'the folder should be open');
    expect(
      store,
      isA<TomGitHubIssueAnnotationStore>(),
      reason:
          'D11 §5 admits no fallback: a sidecar store here would write '
          'review comments into a file beside the document',
    );
    return store! as TomGitHubIssueAnnotationStore;
  }

  test('WONEPRPC63-L1: the root builds the Issues backend, and it round-trips '
      'all three kinds through real GitHub [0921]', () async {
    final sectionId = _uuid.v4();
    final controller = controllerWith(tokens: liveToken());
    await controller.retain(locator);
    final store = issueStoreOf(controller);

    await store.addComment(
      sectionId,
      TomComment(
        id: _uuid.v4(),
        created: _t0,
        author: 'woneprpc63',
        body: 'Filed through the composition root.',
      ),
    );
    await store.addTodo(
      sectionId,
      TomAnnotatedTodo(
        item: TomItem(
          id: _uuid.v4(),
          headline: 'Check the factory',
          status: TomTodoStatus.inProgress,
          priority: TomTodoPriority.high,
          created: _t0,
          author: 'woneprpc63',
        ),
      ),
    );
    await store.addAppointment(
      sectionId,
      CalendarAppointment(
        id: _uuid.v4(),
        title: 'Review call',
        start: DateTime.utc(2026, 9, 22, 14),
        end: DateTime.utc(2026, 9, 22, 15),
      ),
    );
    await store.flush();
    expect(
      store.offlineFailures,
      isEmpty,
      reason: 'the client the root built has to be able to reach GitHub',
    );

    final number = store.issueNumberFor(sectionId);
    expect(number, isNotNull, reason: 'the flush should have created an issue');
    opened.add(number!);

    // A second controller: its own factory call, its own client, an empty
    // cache. GitHub's issue *list* lags its writes, so the read is by section
    // and retried — the property under test is that the root's store finds
    // what the root's store wrote, not how fast GitHub's index settles.
    TomAnchorAnnotations? seen;
    for (var attempt = 1; attempt <= 8 && seen == null; attempt++) {
      final second = controllerWith(tokens: liveToken());
      await second.retain(locator);
      final store2 = issueStoreOf(second);
      await store2.loadAnchor(sectionId);
      final bucket = store2.annotationsFor(sectionId);
      if (bucket.isNotEmpty) seen = bucket;
      if (seen == null) {
        await Future<void>.delayed(Duration(seconds: attempt));
      }
    }

    expect(seen, isNotNull, reason: 'the annotations never came back');
    expect(seen!.comments.single.body, 'Filed through the composition root.');
    expect(seen.todos.single.item.headline, 'Check the factory');
    expect(seen.todos.single.item.priority, TomTodoPriority.high);
    expect(seen.appointments.single.title, 'Review call');
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('WONEPRPC63-L2: with a credential in the environment and none in the '
      'token source, the root still refuses [0921]', () async {
    // The offline suite proves the factory refuses when nothing is configured.
    // This proves it does not reach *past* its token source — the machine
    // running this has `GITHUB_TEST_TOKEN` set, and an ambient read would make
    // the refusal disappear on exactly the machines that run live tests.
    expect(config.token, isNotEmpty);
    final controller = controllerWith(tokens: const []);

    await controller.retain(locator);

    expect(
      controller.storeForScope(
        TomAnnotationScope(names: webworkCollaborationNames, folder),
      ),
      isNull,
      reason: 'no store at all, rather than the other backend',
    );
    expect(controller.errors, hasLength(1));
    expect(
      controller.errors.single.error,
      isA<TomAnnotationBackendUnavailable>(),
    );
  });

  test('WONEPRPC63-L3: disposing the annotation folder leaves a separately '
      'registered storage backend working [0921]', () async {
    // The issue store owns and closes its own client. A root that shared one
    // with `TomGitHubStorage` would break every document read after the
    // first folder closed — and each half would still be correct on its own,
    // which is why only a test at this level can see it.
    final storage = TomGitHubStorage(
      tokens: TomInMemoryTokenSource(liveToken()),
    );
    addTearDown(storage.close);
    // A path the scratch repository is guaranteed to have: `headOf` answers
    // with the object sha *for the path*, so probing the repository alone is
    // not a locator this backend accepts, and a path that does not exist
    // answers null — which would make the assertion below vacuous on a repo
    // this suite had never written to.
    final probe = 'github:${config.repo}/README.md';
    final before = await storage.headOf(probe);
    expect(
      before,
      isNotNull,
      reason:
          'the repository has to be readable '
          'before the question means anything',
    );

    final controller = controllerWith(tokens: liveToken());
    await controller.retain(locator);
    final store = issueStoreOf(controller);
    await controller.release(locator);

    // The other half of the claim, and the half that can actually fail: the
    // released store's own client really is closed. Without this the test
    // would pass just as well if `release` had closed nothing, which is the
    // reading under which "storage still works" says nothing about there
    // being two clients.
    //
    // Observed through §7.3 rather than as a throw, because that is what the
    // store does with it: `Client is already closed` is not a GitHub answer,
    // so `_push` reads it as the transport never landing, journals the write
    // and lets the flush succeed. An empty `offlineFailures` here would mean
    // the write reached GitHub through a client that was supposed to be shut.
    await store.addComment(
      _uuid.v4(),
      TomComment(
        id: _uuid.v4(),
        created: _t0,
        author: 'woneprpc63',
        body: 'after release',
      ),
    );
    await store.flush();
    expect(
      store.offlineFailures,
      isNotEmpty,
      reason: 'a released store must not be able to reach GitHub',
    );

    final after = await storage.headOf(probe);
    expect(
      after,
      before,
      reason: 'closing an annotation folder must not close storage\'s client',
    );
  }, timeout: const Timeout(Duration(minutes: 2)));
}
