/// The D11 annotation-store factory for the web root.
///
/// One backend, not three. The desktop factory builds whichever of the three
/// `webworkResolveAnnotationBackend` chose; a browser can build exactly one of them:
///
/// * **GitHub Issues (§6)** — plain HTTPS, so it works.
/// * **The plaintext sidecar (§4.2)** — needs a `TomBundleMedium` over the
///   *folder*, which off a filesystem there is nothing to make. A GitHub folder
///   is a repository path, not a directory one can open.
/// * **The KDBX sidecar** — this root registers no KDBX codec (see the
///   README; whether it should is the webwork quest's kpass2).
///
/// So the other two are **refused**, with the reason, through the same
/// `WebworkAnnotationBackendUnavailable` the desktop factory raises for a
/// missing credential. Refusing rather than silently substituting is the rule
/// D11 §5 sets and the desktop factory states: falling back would write a
/// user's review comments somewhere other than where they believed they were
/// going.
library;

import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// Builds the store the web root uses for [scope] on [backend].
/// [journalMedium] backs the D11 §7.3 offline queue. Required here for the
/// same reason it is on the desktop — §7.3 promises durability — and it is the
/// one thing this root persists at all: everything else a browser build holds
/// is in-session (see the README on KDBX in this root), so an
/// offline comment is the only user work that has somewhere to survive to.
WebworkAnnotationStoreFactory webworkWebAnnotationStores({
  TomDiagnostics diagnostics = const TomNullDiagnostics(),
  required TomTokenSource tokens,
  required TomBundleMedium journalMedium,
}) =>
    (scope, backend, form) async {
      switch (backend) {
        case WebworkAnnotationBackend.githubIssues:
          // No §4.1 warnings here: discovery is about which of the two *local*
          // container forms a folder holds, and this root can build neither.
          return WebworkAnnotationStoreResult(await _issueStore(
            scope: scope,
            tokens: tokens,
            journalMedium: journalMedium,
            diagnostics: diagnostics,
          ));
        case WebworkAnnotationBackend.sidecar:
          throw WebworkAnnotationBackendUnavailable(
            scope: scope,
            requested: backend,
            reason: 'the browser build cannot keep a collaboration file — '
                'its plaintext form needs a filesystem and its encrypted form '
                'a KDBX codec — so annotations on web are backed by GitHub '
                'Issues, which a git repository outside GitHub does not have',
          );
      }
    };

/// The D11 §6 issue-backed store for a `github:` folder.
Future<WebworkAnnotationStore> _issueStore({
  required WebworkAnnotationScope scope,
  required TomTokenSource tokens,
  required TomBundleMedium journalMedium,
  required TomDiagnostics diagnostics,
}) async {
  final repo = webworkGitHubRepoOf(scope);
  if (repo == null) {
    throw WebworkAnnotationBackendUnavailable(
      scope: scope,
      requested: WebworkAnnotationBackend.githubIssues,
      reason: 'the locator names no owner/repository',
    );
  }

  final token = await tokens.tokenFor(TomGitHubStorage.host);
  if (token == null) {
    throw WebworkAnnotationBackendUnavailable(
      scope: scope,
      requested: WebworkAnnotationBackend.githubIssues,
      reason: 'no GitHub token for this session — use "Sign in" on the '
          'status line, then reopen the folder',
    );
  }

  return WebworkGitHubIssueAnnotationStore(
    client: GitHubApiClient(token: token.secret),
    owner: repo.owner,
    repo: repo.repo,
    scope: scope,
    // One queue per folder — see `pathFor`: a journal entry names a section
    // and nothing else, so a shared file replays into the wrong repository.
    journal: WebworkMediumAnnotationJournal(
      medium: journalMedium,
      path: WebworkMediumAnnotationJournal.pathFor(scope),
    ),
    diagnostics: diagnostics,
  );
}
