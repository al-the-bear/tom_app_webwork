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
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/git.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_github_api/testing.dart';
import 'package:tom_test_support/roots.dart';

void main() {
  late Directory data;

  setUp(() => data = tomWorkspaceZtmp().createTempSync('woneqrc1-tiers-'));
  tearDown(() => data.deleteSync(recursive: true));

  test(
      'WONEQRC1-1: every desktop tier — the local filesystem, GitHub over '
      'the device cache under <data>/cache, and git [1006]', () async {
    final tiers = webworkDesktopStorageTiers(
      tokens: TomInMemoryTokenSource(const []),
      secrets: TomInMemorySecretStore(),
      dataDirectory: data.path,
    );
    expect(tiers.backends, hasLength(3));
    expect(tiers.backends[0], isA<TomLocalFileSystemStorage>(),
        reason: 'the local filesystem resolves first');
    final gitHub = tiers.backends[1];
    expect(gitHub, isA<TomGitHubStorage>());
    expect((gitHub as TomGitHubStorage).cache, same(tiers.cache.cache),
        reason: 'the GitHub tier reads through the device cache');
    expect(tiers.cache.controller.location,
        '${data.path}/${WebworkDeviceCache.directoryName}');
    expect(gitHub.handles('github:acme/handbook/doc.webwork.zip'), isTrue);
    expect(tiers.backends[0].handles('github:acme/handbook/doc.webwork.zip'),
        isFalse);
    // D3 §2.5: git on a server and in a folder, one backend for both.
    final git = tiers.backends[2];
    expect(git, isA<TomGitStorage>());
    expect(git.handles('git:https://git.example.org/r.git::doc.webwork.zip'),
        isTrue);
    expect(git.handles('git:file:///Users/me/notes/::doc.webwork.zip'), isTrue);
    expect(gitHub.handles('git:https://git.example.org/r.git::d.webwork.zip'),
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
      secrets: TomInMemorySecretStore(),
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
