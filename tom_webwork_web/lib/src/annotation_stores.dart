/// The D11 annotation-store factory for the web root.
///
/// Two backends of the three. The desktop factory builds whichever of the
/// three `webworkResolveAnnotationBackend` chose; a browser builds:
///
/// * **GitHub Issues (§6)** — plain HTTPS.
/// * **The encrypted sidecar (§4.2)** — `collaboration.webwork.kdbx` in the
///   folder's repository, through the same storage backends the documents go
///   through (kpass2).
///
/// and refuses the third, **the plaintext sidecar**, which needs a
/// `TomBundleMedium` over the *folder* — off a file system there is nothing
/// to make one over. The refusal goes through the same
/// `WebworkAnnotationBackendUnavailable` the desktop factory raises for a
/// missing credential: D11 §5 forbids substituting a form the user asked for,
/// since that would write their review comments somewhere other than where
/// they believed they were going. A folder that has stated no form gets the
/// encrypted one, the only one a remote folder can hold.
library;

import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// Builds the store the web root uses for [scope] on [backend].
/// [journalMedium] backs the D11 §7.3 offline queue. Required here for the
/// same reason it is on the desktop — §7.3 promises durability — and it is the
/// one thing this root persists at all: everything else a browser build holds
/// and its §7.4 unpushed queue beside it.
/// [storageBackends] are the root's document backends, which reach the
/// folder an encrypted sidecar is kept in; [keys] open it.
WebworkAnnotationStoreFactory webworkWebAnnotationStores({
  TomDiagnostics diagnostics = const TomNullDiagnostics(),
  required TomKdbxKeyProvider keys,
  required TomTokenSource tokens,
  required TomBundleMedium journalMedium,
  required List<TomStorage> storageBackends,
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
          return _encryptedSidecar(
            scope: scope,
            keys: keys,
            configured: form,
            journalMedium: journalMedium,
            storageBackends: storageBackends,
          );
      }
    };

/// The encrypted sidecar for [scope], or a refusal of the plaintext form.
Future<WebworkAnnotationStoreResult> _encryptedSidecar({
  required WebworkAnnotationScope scope,
  required TomKdbxKeyProvider keys,
  required WebworkCollaborationForm? configured,
  required TomBundleMedium journalMedium,
  required List<TomStorage> storageBackends,
}) async {
  TomStorage? storage;
  for (final backend in storageBackends) {
    if (backend.handles(scope.folder)) {
      storage = backend;
      break;
    }
  }
  if (storage == null) {
    throw WebworkAnnotationBackendUnavailable(
      scope: scope,
      requested: WebworkAnnotationBackend.sidecar,
      reason: 'no storage backend in the browser build can reach '
          '${scope.folder}',
    );
  }
  final choice = await webworkCollaborationFormFor(
    storage: storage,
    scope: scope,
    configured: configured ?? WebworkCollaborationForm.kdbx,
  );
  if (choice.form == WebworkCollaborationForm.yaml) {
    throw WebworkAnnotationBackendUnavailable(
      scope: scope,
      requested: WebworkAnnotationBackend.sidecar,
      reason: 'a plaintext collaboration file needs a folder on a file '
          'system, which the browser build does not have — set the encrypted '
          'form for this location, or keep its annotations in GitHub Issues',
    );
  }
  return WebworkAnnotationStoreResult(
    WebworkKdbxAnnotationStore(
      storage: storage,
      scope: scope,
      keys: keys,
      // D11 §7.4: where a mutation is kept while the sync loop owns the
      // container and has not pushed it — in IndexedDB beside the §7.3 queue.
      pendingJournal: WebworkMediumAnnotationJournal(
        medium: journalMedium,
        path: WebworkMediumAnnotationJournal.pathFor(
          scope,
          queue: WebworkAnnotationQueue.unpushed,
        ),
      ),
    ),
    container: choice,
    warnings: choice.warnings,
  );
}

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
