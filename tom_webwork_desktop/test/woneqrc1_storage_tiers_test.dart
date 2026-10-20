/// woneqrc1 — D3 §5: the wave-1 storage tiers of a desktop host are built
/// once, here, for both desktop hosts.
///
/// The standalone root registered both tiers and the Forge module the local
/// filesystem alone, so a `github:` document was an unrecognised address in
/// Forge. `webworkDesktopStorageTiers` is the one builder both now call; what
/// is pinned here is what it builds — the two tiers in resolution order, the
/// GitHub tier over the device cache under `<data>/cache/`, a memory cache
/// for a host with no data directory, and a client a test hands it being the
/// client it uses.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_github_api/testing.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';

void main() {
  late Directory data;

  setUp(() => data = workspaceZtmp().createTempSync('woneqrc1-tiers-'));
  tearDown(() => data.deleteSync(recursive: true));

  test(
      'WONEQRC1-1: both wave-1 tiers, the GitHub one over the device cache '
      'under <data>/cache [1006]', () async {
    final tiers = webworkDesktopStorageTiers(
      tokens: TomInMemoryTokenSource(const []),
      secrets: WebworkInMemorySecretStore(),
      dataDirectory: data.path,
    );
    expect(tiers.backends, hasLength(2));
    expect(tiers.backends[0], isA<TomLocalFileSystemStorage>(),
        reason: 'the local filesystem resolves first');
    final gitHub = tiers.backends[1];
    expect(gitHub, isA<WebworkGitHubStorage>());
    expect((gitHub as WebworkGitHubStorage).cache, same(tiers.cache.cache),
        reason: 'the GitHub tier reads through the device cache');
    expect(tiers.cache.controller.location,
        '${data.path}/${WebworkDeviceCache.directoryName}');
    expect(gitHub.handles('github:acme/handbook/doc.webwork.zip'), isTrue);
    expect(tiers.backends[0].handles('github:acme/handbook/doc.webwork.zip'),
        isFalse);

    // Without a token the tier is registered all the same, and says so: a
    // `github:` locator is a document that needs a token, not an unknown
    // address.
    await expectLater(
      gitHub.headOf('github:acme/handbook/notes/doc.webwork.zip'),
      throwsA(isA<TomTokenRequiredException>()),
    );
  });

  test('WONEQRC1-2: no data directory keeps the cache in memory, and a '
      'client handed in is the client the tier uses [1006]', () async {
    final server = FakeGitHubServer()..repo('acme/handbook');
    final tiers = webworkDesktopStorageTiers(
      tokens: TomInMemoryTokenSource(const []),
      secrets: WebworkInMemorySecretStore(),
      gitHubClient: GitHubApiClient(
        token: 'test-token',
        httpClient: server.client,
        baseUrl: FakeGitHubServer.baseUrl,
        minMutativeInterval: Duration.zero,
      ),
    );
    expect(tiers.cache.controller.location, isNull,
        reason: 'nowhere durable to put it, and the section says so');
    await tiers.cache.adopt(null);
    final gitHub = tiers.backends[1];
    expect(
      await gitHub.headOf('github:acme/handbook/notes/doc.webwork.zip'),
      isNull,
      reason: 'answered by the fake server, with no token asked for',
    );
    expect(server.requestLog, isNotEmpty);
  });
}
