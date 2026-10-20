/// woneqrc5 — the GitHub backend's client follows the credential.
///
/// A sign-in puts a token into the source after the backend was built; a
/// replacement changes it; a sign-out removes it. The backend used to resolve
/// the credential once and keep the client, so the second and third of those
/// took effect only when the service refused the old token. It now re-reads
/// the source on every request and rebuilds the client only when the secret
/// differs — and a test can say how the client is built, which is what lets
/// the browser root be driven against the testkit's fake server.
library;

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_github_api/testing.dart';

const _locator = 'github:acme/notes/plan.webwork';
const _root = 'c5000000-0000-4000-8000-000000000001';

void main() {
  late FakeGitHubServer server;
  late TomInMemoryTokenSource tokens;
  late List<String> built;
  late WebworkGitHubStorage storage;

  setUp(() async {
    server = FakeGitHubServer();
    tokens = TomInMemoryTokenSource();
    built = [];
    // A document on the fake, written through a backend of its own.
    final seed = WebworkDocumentStore(
      backends: [
        WebworkGitHubStorage.withClient(
          GitHubApiClient(
            token: 'seed',
            httpClient: server.client,
            baseUrl: FakeGitHubServer.baseUrl,
            minMutativeInterval: Duration.zero,
          ),
        ),
      ],
      codecs: const [WebworkBundleDocumentCodec()],
    );
    server.repo('acme/notes');
    await seed.save(WebworkOpenDocument(
      locator: _locator,
      document: WebworkDocument.of(rootId: _root, sections: [
        WebworkSection(
          id: _root,
          headline: 'Plan',
          type: WebworkSectionType.container,
        ),
      ]),
    ));
    storage = WebworkGitHubStorage(
      tokens: tokens,
      clientFactory: (secret) {
        built.add(secret);
        return GitHubApiClient(
          token: secret,
          httpClient: server.client,
          baseUrl: FakeGitHubServer.baseUrl,
          minMutativeInterval: Duration.zero,
        );
      },
    );
  });

  tearDown(() => storage.close());

  test(
      'WONEQRC5-C1: the factory builds the client from the secret the source '
      'holds, and the backend reads through it [1006]', () async {
    await expectLater(
      storage.headOf(_locator),
      throwsA(isA<TomTokenRequiredException>()),
      reason: 'nothing is held yet',
    );
    expect(built, isEmpty);
    tokens.put(const TomToken(host: 'github.com', secret: 'ghp_first'));
    expect(await storage.headOf(_locator), isNotNull);
    expect(built, ['ghp_first']);
  });

  test(
      'WONEQRC5-C2: an unchanged token keeps the client; a replaced one is '
      'carried by the next request [1006]', () async {
    tokens.put(const TomToken(host: 'github.com', secret: 'ghp_first'));
    await storage.headOf(_locator);
    await storage.headOf(_locator);
    expect(built, ['ghp_first'], reason: 'one client for one secret');
    tokens.put(const TomToken(host: 'github.com', secret: 'ghp_second'));
    await storage.headOf(_locator);
    expect(built, ['ghp_first', 'ghp_second']);
  });

  test(
      'WONEQRC5-C3: a removed token — a sign-out — stops the next request, '
      'and a later sign-in builds afresh [1006]', () async {
    tokens.put(const TomToken(host: 'github.com', secret: 'ghp_first'));
    await storage.headOf(_locator);
    tokens.remove('github.com');
    await expectLater(
      storage.headOf(_locator),
      throwsA(isA<TomTokenRequiredException>()),
    );
    tokens.put(const TomToken(host: 'github.com', secret: 'ghp_first'));
    await storage.headOf(_locator);
    expect(built, ['ghp_first', 'ghp_first'],
        reason: 'the dropped client is not kept across a sign-out');
  });
}
