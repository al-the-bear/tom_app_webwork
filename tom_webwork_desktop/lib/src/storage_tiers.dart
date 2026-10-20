/// The D3 §5 wave-1 storage tiers of a desktop host — the local filesystem
/// and GitHub over the D3 §3 cache — built once here for both desktop hosts.
///
/// D3 §5 gives every desktop both tiers, and D12 hosts the same document
/// capabilities as the standalone app. The standalone root registered both
/// and the Forge module registered the local filesystem alone, so a `github:`
/// document opened in the app and was an unrecognised address in Forge
/// (woneqrc1). The set is built here, by one function with two callers, for
/// the reason the D11 builders are: a tier that exists in one desktop host's
/// list and not the other's is a difference neither root stated.
///
/// Each root still *states* that it registers both — it calls this and hands
/// the result to its lifecycle controller and its annotation factory. What
/// this package decides is only what both have already decided: that the
/// GitHub tier reads through the device cache, that the cache is
/// `<data>/cache/` under the host's data directory and sealed under the
/// platform keychain when the device asks, and that a local file gets no
/// cache because a local file is already where a cached copy of it would be.
library;

import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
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

  /// The local filesystem, then GitHub.
  final List<TomStorage> backends;

  /// The D3 §3 cache the GitHub tier is given. Inert until the host has told
  /// it what the device chose ([WebworkDeviceCache.adopt]).
  final WebworkDeviceCache cache;
}

/// Both wave-1 tiers for a desktop host (D3 §5): the local filesystem and
/// GitHub, the latter over the D3 §3 cache under [dataDirectory].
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
  return WebworkDesktopStorageTiers(
    backends: [const TomLocalFileSystemStorage(), gitHub],
    cache: cache,
  );
}
