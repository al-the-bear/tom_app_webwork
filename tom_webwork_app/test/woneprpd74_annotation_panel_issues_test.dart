/// woneprpd74 — the D11 §8.1 annotation panel over the **Issues store**, with
/// no network.
///
/// The panel was driven over the plaintext sidecar (`WONEPRPC61-09`) and,
/// behind a credential, over real Issues (`woneprpc66`). On a machine with no
/// credential nothing drove it over the Issues store at all, and D11 §5 makes
/// that seam load-bearing: a consumer never learns which backend is active,
/// so a panel behaviour that happens to be sidecar-shaped passes every
/// default-run test and fails in the product.
///
/// The server is `FakeGitHubServer`, from `package:tom_github_api/testing.dart`,
/// beside the client it stands in for, so any suite can reach it.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_github_api/testing.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const slug = 'acme/handbook';
const folder = 'github:$slug/notes';
const locator = '$folder/handbook.webwork.kdbx';
const idRoot = 'd7400000-0000-4000-8000-000000000001';
const idText = 'd7400000-0000-4000-8000-000000000002';

final t0 = DateTime.utc(2026, 9, 30, 9);

final identity = TomIdentity(
  authorId: 'woneprpd74',
  displayName: 'Panel over the fake',
);

WebworkDocument document() {
  final doc = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Handbook',
      type: WebworkBodyKind.container,
      created: t0,
      children: const [WebworkChild(ref: WebworkRef(sectionId: idText))],
    ),
    WebworkSection(
      id: idText,
      headline: 'Chapter 1',
      type: WebworkBodyKind.richtext,
      created: t0,
      content: {
        'blocks': [
          {
            'id': 'blk-1',
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'The first paragraph.'},
              ],
            },
          },
        ],
      },
    ),
  ]);
  return doc;
}

/// A store over [server], as a device that has just started.
TomGitHubIssueAnnotationStore storeOn(FakeGitHubServer server) =>
    TomGitHubIssueAnnotationStore(
      client: GitHubApiClient(
        token: 'test-token',
        httpClient: server.client,
        baseUrl: FakeGitHubServer.baseUrl,
        retryPolicy: GitHubRetryPolicy.none,
        minMutativeInterval: Duration.zero,
      ),
      owner: 'acme',
      repo: 'handbook',
      scope: const TomAnnotationScope(names: webworkCollaborationNames, folder),
      headlineOf: (_) => 'Chapter 1',
      // The window is a real delay, and nothing here is about the index lag.
      listConsistencyWindow: Duration.zero,
    );

WebworkAppState appOver(TomAnnotationStore store) {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    annotations: TomAnnotationController(
      scopeFor: webworkAnnotationScopeFor,
      settings: TomCollaborationSettings(
        backends: {folder: TomAnnotationBackend.githubIssues},
      ),
      identity: identity,
      createStore: (scope, backend, form) => TomAnnotationStoreResult(store),
    ),
  );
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
              sectionId: idText,
            ),
          ),
        ),
      ),
    );

Future<void> writeComment(
  WidgetTester tester,
  String body, {
  Key from = const Key('tom-annotation-add-comment'),
}) async {
  await tester.tap(find.byKey(from));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('tom-comment-draft')), body);
  await tester.tap(find.byKey(const Key('tom-comment-submit')));
  await tester.pumpAndSettle();
}

/// What a second device reads: a fresh store over the same repository.
Future<TomAnchorAnnotations> readBack(
  WidgetTester tester,
  FakeGitHubServer server,
) async {
  final second = storeOn(server);
  addTearDown(second.dispose);
  await tester.runAsync(() async {
    await second.load();
    await second.loadAnchor(idText);
  });
  return second.annotationsFor(idText);
}

void main() {
  testWidgets(
      'WONEPRPD74-1: a comment authored in the panel is on the issue a '
      'second store reads [0930]', (tester) async {
    final server = FakeGitHubServer()..repo(slug);
    final store = storeOn(server);
    final app = appOver(store);
    addTearDown(app.dispose);
    await tester.pumpWidget(host(app));
    await tester.pumpAndSettle();

    await writeComment(tester, 'survives a second device');

    expect(app.annotations!.offlineFailureCount, 0);
    expect(store.hasPendingWrites, isFalse);
    expect(server.repo(slug).issues, hasLength(1));

    final read = await readBack(tester, server);
    final comment = read.comments.single;
    expect(comment.body, 'survives a second device');
    // On this backend the author is the account the token belongs to (D11
    // §1.2): an issue comment is written by whoever is signed in.
    expect(comment.author, 'fake-user');
    expect(comment.id, store.annotationsFor(idText).comments.single.id);
  });

  testWidgets(
      'WONEPRPD74-2: a reply and a resolution made in the panel are read '
      'back as the panel left them [0930]', (tester) async {
    final server = FakeGitHubServer()..repo(slug);
    final store = storeOn(server);
    final app = appOver(store);
    addTearDown(app.dispose);
    await tester.pumpWidget(host(app));
    await tester.pumpAndSettle();

    await writeComment(tester, 'the remark');
    final root = store.annotationsFor(idText).comments.single;
    await writeComment(
      tester,
      'the reply',
      from: Key('tom-comment-reply-to-${root.id}'),
    );
    await tester.tap(find.byKey(Key('tom-comment-resolve-${root.id}')));
    await tester.pumpAndSettle();

    final read = await readBack(tester, server);
    expect(read.comments, hasLength(2));
    final readRoot = read.comments.firstWhere((c) => c.id == root.id);
    final reply = read.comments.firstWhere((c) => c.id != root.id);
    expect(readRoot.resolved, isTrue);
    expect(reply.body, 'the reply');
    expect(reply.replyTo, root.id);
    expect(server.repo(slug).issues, hasLength(1),
        reason: 'one section, one issue, however much is said about it');
  });

  testWidgets(
      'WONEPRPD74-3: the panel over a store that has annotations shows them '
      'before anything is written [0930]', (tester) async {
    final server = FakeGitHubServer()..repo(slug);
    final first = storeOn(server);
    await tester.runAsync(() async {
      await first.addComment(
        idText,
        TomComment(
          id: 'd7400000-0000-4000-8000-0000000000c1',
          created: t0,
          author: 'somebody-else',
          body: 'written on another device',
        ),
      );
      await first.flush();
      await first.dispose();
    });

    final app = appOver(storeOn(server));
    addTearDown(app.dispose);
    await tester.runAsync(() => app.annotations!.retain(locator));
    // The folder is open and the store knows the section has an issue. It
    // has not fetched what is said on it: that is the panel's to ask for.
    expect(
      app.annotationsFor(locator)!.annotationsFor(idText).comments,
      isEmpty,
    );
    await tester.pumpWidget(host(app));
    await tester.pumpAndSettle();

    expect(find.text('written on another device'), findsOneWidget);
    // Attributed to the account that wrote the issue comment.
    expect(find.textContaining('fake-user'), findsWidgets);
  });
}
