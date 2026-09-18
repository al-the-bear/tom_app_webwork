/// The D11 annotation-store factory for the web root.
///
/// One backend, not three. The desktop factory builds whichever of the three
/// `resolveAnnotationBackend` chose; a browser can build exactly one of them:
///
/// * **GitHub Issues (§6)** — plain HTTPS, so it works.
/// * **The plaintext sidecar (§4.2)** — needs a `BundleMedium` over the
///   *folder*, which off a filesystem there is nothing to make. A GitHub folder
///   is a repository path, not a directory one can open.
/// * **The KDBX sidecar** — `package:kdbx` cannot run under dart2js at all
///   (see the README).
///
/// So the other two are **refused**, with the reason, through the same
/// `WebworkAnnotationBackendUnavailable` the desktop factory raises for a
/// missing credential. Refusing rather than silently substituting is the rule
/// D11 §5 sets and the desktop factory states: falling back would write a
/// user's review comments somewhere other than where they believed they were
/// going.
library;

import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// Builds the store the web root uses for [scope] on [backend].
WebworkAnnotationStoreFactory webworkWebAnnotationStores({
  required WebworkTokenSource tokens,
}) =>
    (scope, backend) async {
      switch (backend) {
        case WebworkAnnotationBackend.githubIssues:
          // No §4.1 warnings here: discovery is about which of the two *local*
          // container forms a folder holds, and this root can build neither.
          return WebworkAnnotationStoreResult(
              await _issueStore(scope: scope, tokens: tokens));
        case WebworkAnnotationBackend.sidecar:
          throw WebworkAnnotationBackendUnavailable(
            scope: scope,
            requested: backend,
            reason: 'the browser build has no filesystem to keep a '
                'collaboration sidecar in — annotations on web are backed by '
                'GitHub Issues',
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
      reason: 'no GitHub token for this session — sign in and reopen',
    );
  }

  return WebworkGitHubIssueAnnotationStore(
    client: GitHubApiClient(token: token.secret),
    owner: repo.owner,
    repo: repo.repo,
    scope: scope,
  );
}
