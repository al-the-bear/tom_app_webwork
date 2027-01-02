/// woneprpc66 — the D11 §8.1 annotation panel against a **real repository**.
///
/// `woneprpb19` drives the panel over a real `TomAnnotationStoreBase` with
/// an in-memory `persist`, which is the right level for a widget that never
/// names a backend. It is not the same claim as "the panel works on both
/// backends": the Issues store is the one where a write is a network round
/// trip, where D11 §6.1's provisional-miss rule bites, and where D11 §7.3 turns
/// a transport failure into a journalled write. The panel is the surface that
/// reaches all of it and nothing walked it.
///
/// **Every interaction that writes happens inside `tester.runAsync`, and that
/// is not decoration.** `testWidgets` runs its body in a fake-async zone where
/// a real socket's future never resolves — measured while writing this: a tap
/// outside `runAsync` dispatches, the handler starts, and the `await` after the
/// first request is still pending when the test ends, so the assertion that
/// follows reads the state *before* the write. The failure is silent and looks
/// like the panel not having written. `HttpOverrides.global = null` is the
/// other half: the binding installs a mock that answers every request `400`.
///
/// **And no `pumpAndSettle` ever waits for GitHub.** The wait for a round trip
/// is `tester.pumpUntil` (`package:tom_ui_testing/tom_ui_testing.dart`):
/// real time for the request, frames for the panel, until the result shows.
/// A settle over a load in flight times out on the panel's own loading state
/// — four of four, ledger run 2026-09-30 (qr36) — and is only issued once a
/// wait has proved the load over, or after a purely local interaction.
///
/// Skipped without a credential, like every other live suite:
///
/// ```bash
/// export GITHUB_TEST_TOKEN=…              # Issues: read & write
/// export GITHUB_TEST_REPO=owner/repo      # optional; workspace default
/// flutter test test/woneprpc66_annotation_panel_live_test.dart
/// ```
///
/// **Which credential.** The requirement is **Issues: read & write** on that one repository —
/// a permission set, not a kind of token. Exercised under the fleet's
/// **classic** PAT (`ghp_` carrying `repo`, measured by `woneprpb22`); this
/// suite creates no branch, so `GitHubLiveBranch`'s scope refusal does not
/// reach it. A fine-grained PAT with the same permission should also work and
/// has **not** been tried — this fleet has never held one. See
/// `package:tom_test_support/github_live.dart` for the whole contract.
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:uuid/uuid.dart';

import 'package:tom_test_support/github_live.dart';

import 'package:tom_ui_testing/tom_ui_testing.dart';

const _uuid = Uuid();
final _t0 = DateTime.utc(2026, 9, 21, 9);

const idRoot = 'c6600000-0000-4000-8000-000000000001';
const idText = 'c6600000-0000-4000-8000-000000000002';

final identity = TomIdentity(
  authorId: 'woneprpc66',
  displayName: 'Live panel test',
);

WebworkDocument document() {
  final doc = WebworkDocument.of(
    rootId: idRoot,
    sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Handbook',
        type: WebworkBodyKind.container,
        created: _t0,
        children: const [WebworkChild(ref: WebworkRef(sectionId: idText))],
      ),
      WebworkSection(
        id: idText,
        headline: 'Chapter 1',
        type: WebworkBodyKind.richtext,
        created: _t0,
        content: {'text': 'base'},
      ),
    ],
  );
  return doc;
}

void main() {
  final config = TomGitHubLiveConfig.fromEnvironment();
  if (config == null) {
    test(
      'WONEPRPC66-LIVE: skipped — '
      '${tomLiveSkipTitle('the annotation panel against real Issues')} [0921]',
      () {},
      skip: tomLiveSkipReason(),
    );
    return;
  }

  final owner = config.repo.split('/')[0];
  final name = config.repo.split('/')[1];
  final folder = 'github:${config.repo}/woneprpc66';
  final locator = '$folder/handbook.webwork.kdbx';
  final scope = TomAnnotationScope(names: webworkCollaborationNames, folder);

  final opened = <int>[];
  final controllers = <TomAnnotationController>[];
  late String sectionId;

  setUp(() {
    // The binding installs an `HttpOverrides` that answers every request 400.
    HttpOverrides.global = null;
    // Fresh per test, so two runs of this suite cannot adopt each other's
    // issues and a failure leaves no state the next test has to tolerate.
    sectionId = _uuid.v4();
  });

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
        // An issue left open is untidy, not harmful; the REST API cannot
        // delete one.
      }
    }
    opened.clear();
    client.close();
  });

  /// The shell, wired the way the desktop root wires it.
  WebworkAppState appState({TomAnnotationStoreFactory? stores}) {
    final keys = WebworkKeyController(
      provider: TomKdbxKeyProvider(),
      collaborationProvider: TomKdbxKeyProvider(),
      store: TomInMemoryKeyStore(),
    );
    final controller = TomAnnotationController(
      scopeFor: webworkAnnotationScopeFor,
      settings: TomCollaborationSettings(
        backends: {folder: TomAnnotationBackend.githubIssues},
      ),
      identity: identity,
      createStore:
          stores ??
          webworkAnnotationStores(
            keys: TomKdbxKeyProvider(),
            tokens: TomInMemoryTokenSource([
              TomToken(host: TomGitHubStorage.host, secret: config.token),
            ]),
            journalMedium: TomMemoryBundleMedium(),
            storageBackends: const [TomLocalFileSystemStorage()],
          ),
    );
    controllers.add(controller);
    final app = WebworkAppState(
      workspace: WebworkWorkspaceController(),
      lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
      keys: keys,
      annotations: controller,
    );
    // The composition root's own registration, so the panel's todo slot holds
    // the production D8 §4 row (`WebworkAnnotationTodoRow`) and not a
    // lookalike — this is the only place that row meets real GitHub.
    registerWebworkContentViews(app);
    // The appointment editor stays stubbed: it is a modal dialog returning a
    // `Future`, and driving a modal across a network round trip tests the
    // dialog, not the join.
    app.annotationEditors.appointmentEditor = (context, initial) async =>
        initial.copy()..title = 'Edited by the panel';
    app.workspace.openDocument(
      WebworkOpenDocument(locator: locator, document: document()),
    );
    return app;
  }

  Widget host(WebworkAppState state) => MaterialApp(
    home: WebworkAppScope(
      state: state,
      child: Scaffold(
        body: SizedBox(
          width: 420,
          child: WebworkSectionAnnotationPanel(
            documentLocator: locator,
            sectionId: sectionId,
          ),
        ),
      ),
    ),
  );

  /// One widget interaction whose handler reaches GitHub.
  ///
  /// The gesture runs inside `runAsync` — see the library comment — and the
  /// wait for its result is `pumpUntilTrue`: real time for the round trip,
  /// frames for the panel, never a settle over a request in flight. [until]
  /// states the *result* ("the comment is in the store and nothing is
  /// pending") and never the absence of one — "nothing is pending" is true
  /// the instant the tap returns, before the handler has reached its first
  /// await; measured, the first version of this helper reported a comment
  /// count of zero on a panel that went on to write one. [what] names the
  /// result for the report.
  Future<void> act(
    WidgetTester tester,
    Future<void> Function() interaction, {
    required bool Function() until,
    required String what,
  }) async {
    await tester.runAsync(interaction);
    await tester.pumpUntilTrue(until, what: what);
    // Nothing is in flight now — [until] said so — so there is something to
    // settle to.
    await tester.pumpAndSettle();
  }

  TomGitHubIssueAnnotationStore storeOf(WebworkAppState app) =>
      app.annotations!.storeForScope(scope)! as TomGitHubIssueAnnotationStore;

  /// Waits for the panel's thread to **arrive**, then settles.
  ///
  /// While `loadSection` is in flight against real GitHub the panel shows its
  /// indeterminate loading state (D11 §8.1), which schedules a frame for as
  /// long as the load takes — in real time, outside the tester's clock — so a
  /// settle over it can never finish (qr36). The wait is for the loading key
  /// to go; only then is there anything to settle. The load itself must have
  /// been started in real time as well — see [openPanel].
  Future<void> threadArrived(WidgetTester tester) async {
    await tester.pumpUntilGone(
      find.byKey(const Key('tom-annotations-loading')),
      what: "the section's thread (the loading state ending)",
      hint:
          'The store is the subject, not the panel: loadSection did not '
          'return inside the deadline.',
    );
    await tester.pumpAndSettle();
  }

  /// Opens the folder and pumps the panel over it.
  Future<WebworkAppState> openPanel(
    WidgetTester tester, {
    TomAnnotationStoreFactory? stores,
  }) async {
    // **The whole construction runs inside `runAsync`**, not just the retain.
    // `WebworkAppState._syncIndex` retains the folder itself, fire-and-forget,
    // the moment a document opens — so a state built in the fake-async zone
    // starts a network-backed open whose future never resolves there, and the
    // explicit retain below *joins* it rather than starting its own. The test
    // then hangs on a future that cannot complete, which reads as the panel
    // being slow.
    final app = (await tester.runAsync(() async {
      final state = appState(stores: stores);
      await state.annotations!.retain(locator);
      return state;
    }))!;
    // The first build inside `runAsync` too: the panel asks the store for the
    // section's thread from `build`, and a request started in the fake-async
    // zone delivers its answer into that zone, where real time never reaches
    // it — so the thread would never arrive however long the wait.
    await tester.runAsync(() => tester.pumpWidget(host(app)));
    await threadArrived(tester);
    return app;
  }

  /// Writes a comment through the composer and returns it.
  Future<TomComment> writeComment(
    WidgetTester tester,
    WebworkAppState app,
    String body, {
    Key? from,
  }) async {
    await tester.tap(
      find.byKey(from ?? const Key('tom-annotation-add-comment')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('tom-comment-draft')), body);
    final store = storeOf(app);
    await act(
      tester,
      () => tester.tap(find.byKey(const Key('tom-comment-submit'))),
      until: () =>
          store.annotationsFor(sectionId).comments.any((c) => c.body == body) &&
          !store.hasPendingWrites,
      what: 'the comment "$body" on real Issues',
    );
    return store
        .annotationsFor(sectionId)
        .comments
        .firstWhere((c) => c.body == body);
  }

  /// A second controller over the same folder, with its own client and an
  /// empty cache, that has actually seen [sectionId]'s issue.
  ///
  /// GitHub's issue *list* lags its writes, so a clone built the instant after
  /// one legitimately sees nothing; the retry is a claim about eventual
  /// consistency, not a way of papering over the store.
  Future<TomAnnotationStore> clone(WidgetTester tester) async {
    TomAnnotationStore? seen;
    await tester.runAsync(() async {
      for (var attempt = 1; attempt <= 8 && seen == null; attempt++) {
        final app = appState();
        await app.annotations!.retain(locator);
        final store = app.annotations!.storeForScope(scope)!;
        await store.loadAnchor(sectionId);
        if (store.annotationsFor(sectionId).isNotEmpty) {
          seen = store;
          break;
        }
        await Future<void>.delayed(Duration(seconds: attempt));
      }
    });
    expect(seen, isNotNull, reason: 'the annotations never came back');
    return seen!;
  }

  void track(WebworkAppState app) {
    final number = storeOf(app).issueNumberFor(sectionId);
    if (number != null && !opened.contains(number)) opened.add(number);
  }

  testWidgets(
    'WONEPRPC66-L1: the comment lifecycle runs through the widget and lands '
    'on real Issues [0921]',
    (tester) async {
      final app = await openPanel(tester);
      final store = storeOf(app);

      final root = await writeComment(tester, app, 'A remark from the panel.');
      track(app);

      // Reply — the flat one-level thread D11 §1.2 defines.
      await writeComment(
        tester,
        app,
        'And a reply.',
        from: Key('tom-comment-reply-to-${root.id}'),
      );

      // Edit the root in place.
      await tester.tap(find.byKey(Key('tom-comment-edit-${root.id}')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('tom-comment-draft')),
        'Edited in place.',
      );
      await act(
        tester,
        () => tester.tap(find.byKey(const Key('tom-comment-submit'))),
        until: () =>
            store
                    .annotationsFor(sectionId)
                    .comments
                    .firstWhere((c) => c.id == root.id)
                    .body ==
                'Edited in place.' &&
            !store.hasPendingWrites,
        what: 'the edit on real Issues',
      );

      // Resolve, which D11 §1.2 says collapses and never deletes.
      await act(
        tester,
        () => tester.tap(find.byKey(Key('tom-comment-resolve-${root.id}'))),
        until: () =>
            store
                .annotationsFor(sectionId)
                .comments
                .firstWhere((c) => c.id == root.id)
                .resolved &&
            !store.hasPendingWrites,
        what: 'the resolve on real Issues',
      );

      final second = await clone(tester);
      final theirs = second.annotationsFor(sectionId).comments;
      expect(theirs, hasLength(2), reason: 'both the root and its reply');
      final mirrored = theirs.firstWhere((c) => c.id == root.id);
      expect(mirrored.body, 'Edited in place.');
      expect(
        mirrored.resolved,
        isTrue,
        reason: 'a resolved comment survives the round trip resolved',
      );
      expect(
        theirs.firstWhere((c) => c.id != root.id).replyTo,
        root.id,
        reason:
            'the thread shape is the backend\'s to carry, not the '
            'panel\'s to re-derive',
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  testWidgets(
    'WONEPRPC66-L2: an anchored todo and an appointment go through their '
    'borrowed editors to GitHub [0921]',
    (tester) async {
      final app = await openPanel(tester);
      final store = storeOf(app);

      await act(
        tester,
        () => tester.tap(find.byKey(const Key('tom-annotation-add-todo'))),
        until: () =>
            store.annotationsFor(sectionId).todos.isNotEmpty &&
            !store.hasPendingWrites,
        what: 'the todo on real Issues',
      );
      track(app);
      final todo = store.annotationsFor(sectionId).todos.single;

      // Completed through the D8 §4 control the root registers — the panel
      // borrows it rather than growing a second form (D11 §8.1 rule 3). The
      // production row, not a lookalike: this is where it meets real GitHub.
      expect(find.byType(WebworkAnnotationTodoRow), findsOneWidget);
      await act(
        tester,
        () => tester.tap(find.byKey(Key('todo-done-${todo.id}'))),
        until: () =>
            store.annotationsFor(sectionId).todos.single.item.isDone &&
            !store.hasPendingWrites,
        what: 'the todo marked done on real Issues',
      );

      await act(
        tester,
        () =>
            tester.tap(find.byKey(const Key('tom-annotation-add-appointment'))),
        until: () =>
            store.annotationsFor(sectionId).appointments.isNotEmpty &&
            !store.hasPendingWrites,
        what: 'the appointment on real Issues',
      );

      final second = await clone(tester);
      final bucket = second.annotationsFor(sectionId);
      expect(
        bucket.todos.single.item.isDone,
        isTrue,
        reason:
            'the fenced webwork-collaboration block is what keeps a D8 '
            'status GitHub has no equivalent for',
      );
      expect(bucket.appointments.single.title, 'Edited by the panel');
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  testWidgets(
    'WONEPRPC66-L3: an orphaned anchor comes back orphaned, not tidied away '
    'by either side [0921]',
    (tester) async {
      final app = await openPanel(tester);
      final store = storeOf(app);

      // Anchored on a block this section does not have — what a deleted block
      // leaves behind. D11 §7.2 and D2 §4.2 say the annotation degrades in
      // presentation only; nothing at either end may delete it.
      await tester.runAsync(() async {
        await store.addComment(
          sectionId,
          TomComment(
            id: _uuid.v4(),
            created: _t0,
            author: identity.authorId,
            blockId: 'block-that-is-gone',
            body: 'About a paragraph somebody removed.',
          ),
        );
        await store.flush();
      });
      track(app);

      // The flush is over; what is waited for is the panel showing the comment
      // with its anchor marked orphaned.
      final comment = store.annotationsFor(sectionId).comments.single;
      await tester.pumpUntil(
        find.byKey(Key('tom-anchor-orphaned-${comment.id}')),
        what: 'the comment, with its anchor marked orphaned',
      );

      final second = await clone(tester);
      final mirrored = second.annotationsFor(sectionId).comments.single;
      expect(
        mirrored.blockId,
        'block-that-is-gone',
        reason:
            'the anchor is opaque to the store and must survive the '
            'round trip — a backend that normalised it away would delete a '
            'comment\'s only claim about where it belongs',
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  testWidgets(
    'WONEPRPC66-L4: with the transport down the panel\'s write is journalled '
    'and still shown, and reconnecting delivers it [0921]',
    (tester) async {
      // Opened while the transport is UP, and that is forced rather than
      // convenient: the Issues store's `loadAll` is a paginated list and throws
      // on a dead transport, so a folder cannot be *opened* offline at all
      // (D11 §7.3's tolerance is about `flush` and `loadSection`, not the whole-folder
      // load). The case this covers is the real one — a folder already open when
      // the network goes — and the other is `woneprpd75`.
      final transport = _SwitchableClient();
      addTearDown(transport.close);
      final medium = TomMemoryBundleMedium();
      TomAnnotationJournal journal() => TomMediumAnnotationJournal(
        medium: medium,
        path: TomMediumAnnotationJournal.pathFor(scope),
      );
      final store = TomGitHubIssueAnnotationStore(
        client: GitHubApiClient(
          token: config.token,
          httpClient: transport,
          retryPolicy: GitHubRetryPolicy.none,
          minMutativeInterval: Duration.zero,
        ),
        owner: owner,
        repo: name,
        scope: scope,
        journal: journal(),
      );
      addTearDown(store.dispose);

      await openPanel(
        tester,
        stores: (_, _, _) => TomAnnotationStoreResult(store),
      );

      transport.offline = true;
      await tester.tap(find.byKey(const Key('tom-annotation-add-comment')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('tom-comment-draft')),
        'Written on a train.',
      );
      await act(
        tester,
        () => tester.tap(find.byKey(const Key('tom-comment-submit'))),
        until: () => store.offlineFailures.isNotEmpty,
        what: 'the write journalled as an offline failure',
      );

      // D11 §7.3: the flush **succeeds** because the work is durable in the
      // queue, and the panel still shows what the user wrote. Reporting success
      // on a lost write is the failure this rule exists against.
      expect(store.offlineFailures.keys, [sectionId]);
      expect(find.textContaining('Written on a train.'), findsOneWidget);
      await tester.runAsync(() async {
        expect(await journal().pending(), isNotEmpty);
      });

      // Reconnected. Nothing polls an Issues folder, so the delivery is the one
      // the D11 §7.3 indicator's own affordance performs (`woneprpc61`).
      transport.offline = false;
      await tester.runAsync(() async {
        await store.retryUndelivered();
        expect(await journal().pending(), isEmpty);
        expect(store.offlineFailures, isEmpty);
      });
      final number = store.issueNumberFor(sectionId);
      expect(number, isNotNull);
      opened.add(number!);

      final second = await clone(tester);
      expect(
        second.annotationsFor(sectionId).comments.single.body,
        'Written on a train.',
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

/// An [http.Client] whose reachability the suite controls.
///
/// A refusal and an outage are handled oppositely by D11 §7.3 — GitHub
/// answering "no" propagates, a request that never landed is journalled — so
/// the offline case has to be a *transport* failure and not, say, a 404 from a
/// repository that does not exist.
class _SwitchableClient extends http.BaseClient {
  final http.Client _inner = http.Client();
  bool offline = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (offline) {
      return Future.error(
        http.ClientException('the network is unreachable', request.url),
      );
    }
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}
