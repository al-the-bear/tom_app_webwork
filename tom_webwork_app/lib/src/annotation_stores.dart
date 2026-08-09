/// The D11 annotation-store factory for the standalone desktop app.
///
/// This is the one function that has to know all three backends, and it is in
/// the **composition root** for the reason seam S26 exists: the three take
/// three unrelated transports — a `BundleMedium`, a `WebworkStorage` plus a
/// `WebworkKeyProvider`, a `GitHubApiClient` — and two of them sit behind
/// non-default `tom_webwork_core` entry points. A shell that built them would
/// drag `kdbx` and an HTTP stack into every build, including the web one that
/// cannot link either. So `WebworkAnnotationController` takes a callback and
/// this file supplies it, exactly as `WebworkLifecycleController.backends`
/// takes its storage backends from here rather than defaulting them.
///
/// It never *chooses* a backend — `resolveAnnotationBackend` already did that
/// (D11 §5), inside the controller, from the settings. This only builds what
/// was chosen, and refuses when it cannot: a missing GitHub credential raises
/// [WebworkAnnotationBackendUnavailable], which the controller records and the
/// shell shows as a dialog. It is never a silent fall back to the sidecar —
/// that would write a user's review comments to a file beside the document
/// while they believed they were filing issues.
library;

import 'dart:io';

import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'app_settings.dart';

/// Builds the store the desktop app uses for [scope] on [backend].
///
/// [settings] is read lazily rather than captured because the container is
/// hydrated after the first frame; a captured value would be the defaults for
/// every folder opened from a restored workspace.
WebworkAnnotationStoreFactory webworkAnnotationStores({
  required WebworkKeyProvider keys,
  required WebworkTokenSource tokens,
  required WebworkAppSettings? Function() settings,
  WebworkStorage localStorage = const LocalFileSystemStorage(),
}) =>
    (scope, backend) async {
      switch (backend) {
        case WebworkAnnotationBackend.githubIssues:
          return await _issueStore(scope: scope, tokens: tokens);
        case WebworkAnnotationBackend.sidecar:
          return await _sidecarStore(
            scope: scope,
            keys: keys,
            storage: localStorage,
            configured: settings()?.collaboration.formFor(scope.folder),
          );
      }
    };

/// The D11 §6 issue-backed store for a `github:` folder.
Future<WebworkAnnotationStore> _issueStore({
  required WebworkAnnotationScope scope,
  required WebworkTokenSource tokens,
}) async {
  final repo = gitHubRepoOf(scope);
  if (repo == null) {
    // The controller only asks for this backend when `isGitHubScope` held, so
    // reaching here means the locator parsed as GitHub but named no repository
    // — `github:owner` with nothing after it. Reported rather than asserted:
    // it is a locator the user typed, not an invariant we control.
    throw WebworkAnnotationBackendUnavailable(
      scope: scope,
      requested: WebworkAnnotationBackend.githubIssues,
      reason: 'the locator names no owner/repository',
    );
  }

  final token = await tokens.tokenFor(WebworkGitHubStorage.host);
  if (token == null) {
    throw WebworkAnnotationBackendUnavailable(
      scope: scope,
      requested: WebworkAnnotationBackend.githubIssues,
      reason: 'no GitHub token is configured — add one in settings',
    );
  }

  return WebworkGitHubIssueAnnotationStore(
    client: GitHubApiClient(token: token.secret),
    owner: repo.owner,
    repo: repo.repo,
    scope: scope,
  );
}

/// The D11 §4.2 sidecar store, in whichever container form the folder holds.
///
/// The form is *discovered* before it is chosen: an existing collaboration file
/// always wins, because a folder that already holds an encrypted sidecar and a
/// setting that says plaintext must not produce a second file beside the first.
/// Only when the folder holds neither does the configured value decide, and
/// only when that is absent does the §4.2 fallback ("KDBX if the folder holds a
/// KDBX document") apply.
Future<WebworkAnnotationStore> _sidecarStore({
  required WebworkAnnotationScope scope,
  required WebworkKeyProvider keys,
  required WebworkStorage storage,
  required WebworkCollaborationForm? configured,
}) async {
  final form = await collaborationFormFor(
    storage: storage,
    scope: scope,
    configured: configured,
  );

  return switch (form) {
    WebworkCollaborationForm.kdbx => WebworkKdbxAnnotationStore(
        storage: storage,
        scope: scope,
        keys: keys,
      ),
    // The plaintext sidecar reads and writes one file in the folder, so it
    // takes a medium over that folder rather than the storage backend — the
    // same medium a directory bundle is loaded through.
    WebworkCollaborationForm.yaml => WebworkSidecarAnnotationStore(
        medium: DirectoryBundleMedium(Directory(scope.folder)),
        scope: scope,
      ),
  };
}
