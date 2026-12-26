/// woneqrc5 — the browser build opens a `github:` document after sign-in.
///
/// The root's own tests drive the dialog on the VM (`web_root_test.dart`,
/// WONEQRC5-1/-2) and prove `main.dart`'s wiring: one `TomSignIn` bound as
/// both the Account area's item and the token keeper, over the one in-memory
/// source the backend reads. This is the same parts compiled for Chrome, where
/// `dart:io` does not exist: the shell, the web root's `WebworkRepositoryActions`
/// (its locator dialog, then the shell's open flow), the shipping GitHub
/// backend driven against the testkit's fake server through the backend's
/// client factory, and the session keeper. What it proves is the DONE WHEN: a
/// token pasted into the Account area's "Sign in" is the one the backend's
/// requests carry, the document opens, and the token is in the session's
/// memory and in nothing the browser keeps — `localStorage`, `sessionStorage`,
/// the root's journal medium.
///
/// Not `WebworkWebApp` itself: its import closure carries the D33 script
/// editor and the analyzer, which the test browser does not bring up and
/// whose compile alone spends the browser suite's ten-minute budget. The
/// pieces are the root's — `repository_actions.dart` is imported from it — and the
/// composition is `main.dart`'s, read side by side. (Bringing this closure up
/// at all needed two libraries renamed — see
/// `test/woneqrc5_no_host_dart_libraries_test.dart`.)
@TestOn('browser')
library;

import 'package:tom_credentials_ui/tom_credentials_ui.dart';
import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_github_api/testing.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_web/src/repository_actions.dart';
import 'package:web/web.dart' as web;

const _locator = 'github:acme/notes/plan.webwork';
const _root = 'c5000000-0000-4000-8000-000000000003';
const _secret = 'ghp_browser_session';

/// Records the credential every request carries on its way to the fake.
class _Recording extends http.BaseClient {
  _Recording(this.inner);

  final http.Client inner;
  final List<String?> authorizations = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    authorizations.add(request.headers['authorization']);
    return inner.send(request);
  }
}

GitHubApiClient _client(http.Client over, String secret) => GitHubApiClient(
  token: secret,
  httpClient: over,
  baseUrl: FakeGitHubServer.baseUrl,
  minMutativeInterval: Duration.zero,
);

/// Pumps until [done] or [ticks] frames of 100 ms have passed.
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  int ticks = 200,
}) async {
  for (var i = 0; i < ticks && !done(); i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets(
    'WONEQRC5-B1: signed in from the Account area, the browser build opens a '
    'github: document from the fake server with the pasted token, and the '
    'token is persisted nowhere [1006]',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final server = FakeGitHubServer();
      server.repo('acme/notes');
      // The document, written through a backend of its own.
      await tester.runAsync(
        () =>
            WebworkDocumentStore(
              backends: [
                TomGitHubStorage.withClient(_client(server.client, 'seed')),
              ],
              codecs: const [WebworkBundleDocumentCodec()],
            ).save(
              WebworkOpenDocument(
                locator: _locator,
                document: WebworkDocument.of(
                  rootId: _root,
                  sections: [
                    WebworkSection(
                      id: _root,
                      headline: 'Plan',
                      type: WebworkBodyKind.container,
                    ),
                  ],
                ),
              ),
            ),
      );

      // The web root's composition (`main.dart`), part for part: the session
      // source, the sign-in as the keeper, the GitHub backend over the source
      // through the factory, the plaintext codec, the web actions.
      final recording = _Recording(server.client);
      final tokens = TomInMemoryTokenSource();
      final signIn = TomSignIn(
        host: TomGitHubStorage.host,
        keeper: TomSessionTokenKeeper(tokens),
        sessionNote: 'Kept for this tab only; a reload signs you out.',
      );
      addTearDown(signIn.dispose);
      final keys = WebworkKeyController(
        provider: TomMemoryKeyRegistry(),
        store: TomInMemoryKeyStore(),
      );
      final github = TomGitHubStorage(
        tokens: tokens,
        clientFactory: (secret) => _client(recording, secret),
      );
      final journal = TomMemoryBundleMedium();
      final app = WebworkAppState(
        workspace: WebworkWorkspaceController(),
        lifecycle: WebworkLifecycleController(
          keys: keys,
          backends: const [],
          store: WebworkDocumentStore(
            backends: [github],
            codecs: const [WebworkBundleDocumentCodec()],
          ),
        ),
        keys: keys,
        signIn: signIn,
        sync: WebworkSyncController(
          scheduler: TomSyncScheduler(),
          journal: TomMediumCommitJournal(medium: journal),
          documentStore: WebworkDocumentStore(
            backends: [github],
            codecs: const [WebworkBundleDocumentCodec()],
          ),
          persistSettings: (_) async => false,
        ),
      );
      addTearDown(app.dispose);
      app.actions = WebworkRepositoryActions(app);
      web.window.localStorage.clear();
      web.window.sessionStorage.clear();

      await tester.pumpWidget(
        MaterialApp(
          home: WebworkAppScope(
            state: app,
            child: const Scaffold(body: SafeArea(child: WebworkShell())),
          ),
        ),
      );
      await tester.pump();

      // Sign in from the Account area (D4 §2.1).
      app.areaLayout.showPinned(TomPinnedAreaKind.account);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tom-sign-in')), findsOneWidget);
      // Below the Account tiles: scrolled into view first.
      await tester.ensureVisible(find.byKey(const Key('tom-sign-in')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tom-sign-in')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('tom-token-secret')),
        _secret,
      );
      await tester.tap(find.byKey(const Key('tom-token-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tom-signed-in')), findsOneWidget);
      // The host as a value: the indicator words it through its texts, and
      // the browser suite installs none (test/flutter_test_config.dart).
      expect(signIn.signedIn?.host, 'github.com');

      // Open through the root's own action: the location picker (GitHub or a
      // git server), the locator dialog, then the shell's open flow, then the
      // backend over the fake.
      final context = tester.element(find.byType(WebworkShell));
      final opening = app.actions!.openDocument(context);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tom-storage-elsewhere-gitHub')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('tom-storage-github-locator')),
        _locator,
      );
      await tester.tap(
        find.byKey(const Key('tom-storage-github-locator-confirm')),
      );
      await _pumpUntil(tester, () => app.workspace.documents.isNotEmpty);
      await tester.pumpAndSettle();
      await opening;

      expect(app.workspace.documents.keys, [_locator]);
      expect(
        find.byKey(const Key('tom-token-prompt')),
        findsNothing,
        reason: 'the open did not have to ask: the sign-in had answered',
      );
      expect(find.byKey(const Key('tom-storage-failure')), findsNothing);
      expect(recording.authorizations, isNotEmpty);
      expect(recording.authorizations.toSet(), {
        'Bearer $_secret',
      }, reason: 'every request carried the pasted token');

      // In memory, and nowhere the browser keeps.
      expect(tokens.listings, const [TomTokenListing(host: 'github.com')]);
      expect(web.window.localStorage.length, 0);
      expect(web.window.sessionStorage.length, 0);
      for (final path in await journal.listFiles()) {
        expect(
          String.fromCharCodes(await journal.readBytes(path)),
          isNot(contains(_secret)),
        );
      }
    },
  );
}
