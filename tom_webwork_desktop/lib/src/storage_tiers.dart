/// The D3 §5 wave-1 storage tiers of a desktop host — the local filesystem,
/// GitHub over the D3 §3 cache, and git (D3 §2.5) — built once here for both
/// desktop hosts.
///
/// D3 §5 gives every desktop every tier, and D12 hosts the same document
/// capabilities as the standalone app. The standalone root once registered
/// two tiers and the Forge module the local filesystem alone, so a `github:`
/// document opened in the app and was an unrecognised address in Forge
/// (woneqrc1). The set is built here, by one function with two callers, for
/// the reason the D11 builders are: a tier that exists in one desktop host's
/// list and not the other's is a difference neither root stated.
///
/// Each root still *states* that it registers them — it calls this and hands
/// the result to its lifecycle controller and its annotation factory. What
/// this package decides is only what both have already decided: that the
/// GitHub tier reads through the device cache, that the cache is
/// `<data>/cache/` under the host's data directory and sealed under the
/// platform keychain when the device asks, and that a local file gets no
/// cache because a local file is already where a cached copy of it would be.
library;

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/git.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'device_cache.dart';

/// What [webworkDesktopStorageTiers] built: the backends, in resolution
/// order, and the cache the GitHub tier reads through.
///
/// **One set**, resolved by locator, for the documents and for the D11
/// collaboration sidecar alike: the sidecar has to be built over the
/// transport that can reach its folder, and two lists is how it came to be
/// built over one that could not (woneprpc76).
class WebworkDesktopStorageTiers {
  const WebworkDesktopStorageTiers({
    required this.backends,
    required this.cache,
  });

  /// The local filesystem, then GitHub, then git.
  final List<TomStorage> backends;

  /// The D3 §3 cache the GitHub tier is given. Inert until the host has told
  /// it what the device chose ([WebworkDeviceCache.adopt]).
  final WebworkDeviceCache cache;
}

/// Every tier a desktop host reaches (D3 §5): the local filesystem, GitHub
/// over the D3 §3 cache under [dataDirectory], and git (D3 §2.5).
///
/// **Git** reaches a repository on any server over smart HTTP — GitHub's
/// included, which the user may choose per location over the GitHub tier —
/// through a clone under `<data>/git/`, and a repository in a folder on this
/// computer in place. Its credentials are the same [tokens], by host, so a
/// `github.com` token serves both tiers. Its commits are authored as
/// [committer] — the D3 §1.2 identity, read when each commit is made because
/// the identity is hydrated after this is built.
///
/// GitHub is registered whether or not a token is configured yet: the
/// backend authenticates lazily through [tokens] and raises
/// `TomTokenRequiredException` when it cannot, which is the accurate
/// answer and what the shell's token prompt is for. Left unregistered, a
/// `github:` locator would instead look like an unrecognised address.
///
/// [dataDirectory] null keeps the cache in memory for the process
/// ([WebworkDeviceCache.inMemory]) — a host that names no directory has
/// nowhere durable to put it, and says so rather than inventing one.
/// [secrets] holds the cache's key when the device asks for a sealed cache.
///
/// [gitClient] is the HTTP client git servers are reached through — a test's
/// in-memory git server; production hosts pass none.
///
/// [gitHubClient] is a backend over an already-authenticated client
/// ([TomGitHubStorage.withClient]) — a test's fake server; production
/// hosts pass none and the backend builds its own from the token it is
/// given.
WebworkDesktopStorageTiers webworkDesktopStorageTiers({
  required TomTokenSource tokens,
  required TomSecretStore secrets,
  String? dataDirectory,
  TomDiagnostics diagnostics = const TomNullDiagnostics(),
  GitHubApiClient? gitHubClient,
  TomIdentity? Function()? committer,
  http.Client? gitClient,
}) {
  final cache = dataDirectory == null
      ? WebworkDeviceCache.inMemory(secrets: secrets, diagnostics: diagnostics)
      : WebworkDeviceCache(
          dataDirectory: dataDirectory,
          secrets: secrets,
          diagnostics: diagnostics,
        );
  final gitHub = gitHubClient == null
      ? TomGitHubStorage(
          tokens: tokens,
          diagnostics: diagnostics,
          cache: cache.cache,
          commitMessagePrefix: webworkCommitMessagePrefix,
        )
      : TomGitHubStorage.withClient(
          gitHubClient,
          diagnostics: diagnostics,
          cache: cache.cache,
          commitMessagePrefix: webworkCommitMessagePrefix,
        );
  final git = TomGitStorage(
    openClone: dataDirectory == null
        ? tomGitMemoryClones()
        : tomGitDirectoryClones(p.join(dataDirectory, 'git')),
    openLocal: tomGitLocalRepositories(),
    tokens: tokens,
    client: gitClient,
    committer: () => webworkGitCommitter(committer?.call()),
    commitMessagePrefix: webworkCommitMessagePrefix,
  );
  return WebworkDesktopStorageTiers(
    backends: [const TomLocalFileSystemStorage(), gitHub, git],
    cache: cache,
  );
}
