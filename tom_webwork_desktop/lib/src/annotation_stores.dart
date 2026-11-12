/// The D11 annotation-store factory for the two desktop hosts.
///
/// This is the one function that has to know all three backends, and it lives
/// in the **desktop package** both desktop composition roots bind — the
/// standalone `tom_webwork_app` and the Forge module in `tom_webwork_forge`
/// — for the reason seam S26 exists: the three take three unrelated
/// transports — a `TomBundleMedium`, a `TomStorage` plus a
/// `TomKdbxKeyProvider`, a `GitHubApiClient` — and two of them sit behind
/// non-default `tom_webwork_core` entry points. A shell that built them would
/// drag the KDBX layer and an HTTP stack into every build, including the browser
/// one, which registers neither. So `WebworkAnnotationController` takes a callback and
/// this file supplies it, exactly as `WebworkLifecycleController.backends`
/// takes its storage backends from a root rather than defaulting them. One
/// builder with two callers, rather than a copy in each root: the seam audit
/// (D11-5) names this package beside the roots for exactly this file.
///
/// It never *chooses* a backend — `webworkResolveAnnotationBackend` already did that
/// (D11 §5), inside the controller, from the settings. This only builds what
/// was chosen, and refuses when it cannot: a missing GitHub credential raises
/// [WebworkAnnotationBackendUnavailable], which the controller records and the
/// shell shows as a dialog. It is never a silent fall back to the sidecar —
/// that would write a user's review comments to a file beside the document
/// while they believed they were filing issues.
library;

import 'dart:io';

import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// Builds the store a desktop host uses for [scope] on [backend].
///
/// It reads no settings. The §5 backend and the §4.2 form the settings ask
/// for are both handed over by the controller, which is the one reader of the
/// D3 §1.2 `collaboration` group.
/// [journalMedium] backs the D11 §7.3 offline queue and is **required**, for
/// the same reason the D3 §4 commit journal's directory is: §7.3's contract is
/// that a write made while GitHub is unreachable is *durable*, and an
/// in-memory queue cannot fail that property because it cannot be asked about
/// it. Until this was threaded, every shipped build silently used the memory
/// default and lost a user's offline comments on the next restart.
/// [storageBackends] is the **same set** `WebworkLifecycleController.backends`
/// is given, and it is a set rather than one backend because the sidecar has to
/// be built over the transport that can actually reach the folder (woneprpc76).
/// This took a single `TomLocalFileSystemStorage` and resolved nothing, so a
/// GitHub folder switched to the sidecar backend got a
/// `WebworkSidecarAnnotationStore` over a **local directory named
/// `github:owner/repo/…`** — silently, with no warning, from a shipped UI
/// button, and the §5 pin was then written so the next launch resolved the
/// folder to it. The set is resolved per scope exactly as
/// `WebworkDocumentStore.storageFor` resolves it, and a folder no backend
/// handles is refused rather than served by whichever one happened to be
/// passed.
WebworkAnnotationStoreFactory webworkAnnotationStores({
  required TomKdbxKeyProvider keys,
  required TomTokenSource tokens,
  required TomBundleMedium journalMedium,
  required List<TomStorage> storageBackends,
  TomDiagnostics diagnostics = const TomNullDiagnostics(),
}) =>
    (scope, backend, form) async {
      switch (backend) {
        case WebworkAnnotationBackend.githubIssues:
          // No `container`: the Issues backend keeps no collaboration file, so
          // there is no §4.2 form for a conversion action to move along. Stated
          // as a null rather than as a default form, because "this folder's
          // annotations are not in a file" is a different fact from "they are
          // in the plaintext one".
          return WebworkAnnotationStoreResult(await _issueStore(
            scope: scope,
            tokens: tokens,
            journalMedium: journalMedium,
            diagnostics: diagnostics,
          ));
        case WebworkAnnotationBackend.sidecar:
          return await _sidecarStore(
            scope: scope,
            keys: keys,
            storage: _storageFor(scope, storageBackends),
            configured: form,
            journalMedium: journalMedium,
          );
      }
    };

/// The backend that can reach [scope]'s folder, or a refusal.
///
/// D11 §5 requires the factory to build what was chosen and **refuse** what it
/// cannot; handing the sidecar a backend that answers `handles == false` for
/// the folder is neither — it is building something that addresses a different
/// place.
TomStorage _storageFor(
  WebworkAnnotationScope scope,
  List<TomStorage> backends,
) {
  for (final backend in backends) {
    if (backend.handles(scope.folder)) return backend;
  }
  throw WebworkAnnotationBackendUnavailable(
    scope: scope,
    requested: WebworkAnnotationBackend.sidecar,
    reason: 'no storage backend in this build can reach ${scope.folder}',
  );
}

/// Whether a **synchronous** [TomBundleMedium] can address [folder].
///
/// The plaintext sidecar is the one store that takes a medium rather than a
/// `TomStorage`, and `TomBundleMedium` is synchronous throughout —
/// `readBytes`/`writeBytes` return and take bytes, not futures. `TomStorage`
/// is async, so **no medium over it can exist** without changing that API;
/// that is not an omission to be filled in later, it is why the plaintext form
/// cannot serve a remote folder at all.
///
/// The predicate is therefore "the folder is a local path", which is exactly
/// what `TomLocalFileSystemStorage.handles` answers — anything without a
/// `<scheme>:` prefix.
bool _syncMediumCanReach(String folder) =>
    const TomLocalFileSystemStorage().handles(folder);

/// The D11 §6 issue-backed store for a `github:` folder.
Future<WebworkAnnotationStore> _issueStore({
  required WebworkAnnotationScope scope,
  required TomTokenSource tokens,
  required TomBundleMedium journalMedium,
  required TomDiagnostics diagnostics,
}) async {
  final repo = webworkGitHubRepoOf(scope);
  if (repo == null) {
    // The controller only asks for this backend when `webworkIsGitHubScope` held, so
    // reaching here means the locator parsed as GitHub but named no repository
    // — `github:owner` with nothing after it. Reported rather than asserted:
    // it is a locator the user typed, not an invariant we control.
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
      reason: 'no GitHub token is configured — add one in settings',
    );
  }

  return WebworkGitHubIssueAnnotationStore(
    client: GitHubApiClient(token: token.secret),
    owner: repo.owner,
    repo: repo.repo,
    scope: scope,
    // One queue per folder: a journal entry names a section and nothing else,
    // so two folders sharing a file would replay each other's annotations into
    // the wrong repository.
    journal: WebworkMediumAnnotationJournal(
      medium: journalMedium,
      path: WebworkMediumAnnotationJournal.pathFor(scope),
    ),
    // The D3 §7 sink: a marker enumeration that could not complete is the one
    // fact the store holds that an operator wants before a bulk import.
    diagnostics: diagnostics,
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
/// The §4.1 **both-present** warning travels back with the store rather than
/// being recomputed or dropped: discovery already knows, and this is the only
/// place that runs it.
///
/// **The two local backends keep their two transports, and that is a decision
/// rather than an omission** (`woneprpc13` asked for it to be settled either
/// way). The KDBX store takes a `TomStorage` because it needs
/// compare-and-swap on whole bytes: a KDBX file's bytes change on every save,
/// so a lost update cannot be detected any other way (D-WONEPRPB5-3). The
/// plaintext sidecar takes a `TomBundleMedium` over the folder — the same medium a
/// directory bundle is loaded through — and does not need CAS from the
/// transport, because D28's sync unit gives the synced case a head-based CAS of
/// its own and the unsynced case has one writer. Moving the sidecar onto
/// `TomStorage` would buy a uniformity nothing consumes and cost the
/// `.history/` snapshot `persist` writes through the medium. So the factory
/// holds both, explicitly, and no adapter hides which is in play.
Future<WebworkAnnotationStoreResult> _sidecarStore({
  required WebworkAnnotationScope scope,
  required TomKdbxKeyProvider keys,
  required TomStorage storage,
  required WebworkCollaborationForm? configured,
  required TomBundleMedium journalMedium,
}) async {
  // D11 §7.4: where a mutation is kept while the sync loop owns the
  // container and has not pushed it. On the device, beside the §7.3 queue
  // and under a name of its own.
  final pending = WebworkMediumAnnotationJournal(
    medium: journalMedium,
    path: WebworkMediumAnnotationJournal.pathFor(
      scope,
      queue: WebworkAnnotationQueue.unpushed,
    ),
  );
  final reachable = _syncMediumCanReach(scope.folder);
  final choice = await webworkCollaborationFormFor(
    storage: storage,
    scope: scope,
    // §4.2's fallback picks plaintext for a folder holding no KDBX document.
    // On a remote folder that form cannot exist at all, so the fallback is
    // told which of the two is actually available rather than being
    // second-guessed afterwards: one possible form is not a choice, and
    // refusing here would leave the sidecar backend unusable on a GitHub
    // folder that simply has not been configured yet.
    configured: configured ??
        (reachable ? null : WebworkCollaborationForm.kdbx),
  );

  // A form the user **asked for** and this folder cannot hold is refused, not
  // overridden. The distinction is D11 §5's: selection never silently
  // substitutes, and a plaintext preference quietly served as an encrypted
  // container is the same class of surprise as a sidecar served where Issues
  // were asked for.
  if (choice.form == WebworkCollaborationForm.yaml && !reachable) {
    throw WebworkAnnotationBackendUnavailable(
      scope: scope,
      requested: WebworkAnnotationBackend.sidecar,
      reason: 'a plaintext collaboration file needs a synchronous file medium '
          'and ${scope.folder} is not a local folder — set the encrypted form '
          'for this location, or keep its annotations in GitHub Issues',
    );
  }

  return WebworkAnnotationStoreResult(
    switch (choice.form) {
      WebworkCollaborationForm.kdbx => WebworkKdbxAnnotationStore(
          storage: storage,
          scope: scope,
          keys: keys,
          pendingJournal: pending,
        ),
      WebworkCollaborationForm.yaml => WebworkSidecarAnnotationStore(
          medium: TomDirectoryBundleMedium(Directory(scope.folder)),
          scope: scope,
          pendingJournal: pending,
        ),
    },
    container: choice,
    warnings: choice.warnings,
  );
}

/// The D11 §4.2 container-form conversion, for the desktop hosts.
///
/// Here rather than in the shell for exactly the reason the store factory is:
/// `webworkConvertCollaborationContainer` is implemented over the KDBX layer (`tom_kdbx_store`) and sits
/// behind `tom_webwork_core/tom_webwork_kdbx.dart`, which seam S26 forbids
/// `tom_webwork_ui` to import. A build that has no KDBX supplies no converter
/// and the action is simply absent there.
///
/// [storage] is the same backend the sidecar factory reads through, so the
/// conversion sees the folder the store saw. It is passed rather than defaulted
/// alongside for the same reason: a test drives both through one fake.
WebworkCollaborationConverter webworkCollaborationConverter({
  required TomKdbxKeyProvider keys,
  TomStorage storage = const TomLocalFileSystemStorage(),
}) =>
    (scope, target) => webworkConvertCollaborationContainer(
          storage: storage,
          scope: scope,
          target: target,
          keys: keys,
        );

/// The D28 §9 sync unit for a folder's collaboration container (woneprpc65).
///
/// A composition-root decision for the same S26 reason the store factory above
/// is. Two of the three things a unit needs are this root's to answer and
/// nobody else's: the **encrypted codec** lives behind `tom_webwork_kdbx.dart`,
/// which `tom_webwork_ui` may not name, and the **storage backend set** is
/// registered here. The third, the store, the shell already holds.
///
/// The codec is chosen from the form the D11 store factory *already* decided,
/// never re-derived: §4.1 discovery has one answer, and a second reader of the
/// folder would be a second answer. `WebworkCollaborationSyncUnit` then derives
/// its own locator from the codec's form, so the file the unit commits and the
/// file the codec reads cannot disagree.
///
/// Returns null for a folder no registered backend handles. That is not a
/// failure: a store can exist over a `TomBundleMedium` the storage port knows
/// nothing about, and a unit over a backend that cannot address the container
/// would fail on its first cycle rather than at composition.
WebworkCollaborationSyncUnitFactory webworkCollaborationSyncUnits({
  required WebworkDocumentStore documents,
  required TomKdbxKeyProvider keys,
}) =>
    (scope, store, form) {
      // Only a store that carries the dirty set and the change stream can be a
      // unit — those are what the loop reads. Every backend in this build is
      // one; the type test is what keeps that a fact rather than an assumption.
      if (store is! WebworkAnnotationStoreBase) return null;
      final WebworkCollaborationContainerCodec codec = switch (form) {
        WebworkCollaborationForm.yaml =>
          const WebworkYamlCollaborationContainerCodec(),
        WebworkCollaborationForm.kdbx =>
          WebworkKdbxCollaborationContainerCodec.forFolder(
            keys: keys,
            folder: scope.folder,
          ),
      };
      final TomStorage storage;
      try {
        storage = documents.storageFor(form.locatorIn(scope.folder));
      } on TomStorageException {
        return null;
      }
      return WebworkCollaborationSyncUnit(
        annotations: store,
        storage: storage,
        folder: scope.folder,
        container: codec,
      );
    };
