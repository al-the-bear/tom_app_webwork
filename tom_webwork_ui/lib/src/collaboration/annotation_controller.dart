/// The shell's D11 collaboration-store registry: one store per **folder**,
/// refcounted by the documents that need it.
///
/// This controller exists because of a single mismatch. D11 §1.1 scopes a
/// collaboration store to a folder — every document beside each other shares
/// one collaboration file, one issue cache, one merge state — while the shell
/// opens and closes *documents*. Nothing else the shell holds has that shape:
/// search, sync, the tree and the key flow are all per document, so the
/// per-document map that serves them would be exactly wrong here. Two documents
/// in one repository holding two stores would each cache half the annotations,
/// and a comment added through one would be invisible in the other.
///
/// It is also the only object in the shell that genuinely needs **disposing**
/// (D11 §3: a broadcast controller, and an HTTP client on the GitHub backend).
/// Refcounting is therefore correctness, not economy — releasing on the first
/// document's close would tear the store out from under the second.
///
/// Like `WebworkSyncController.persistSettings`, the store *construction* is a
/// callback rather than something this class does itself. The three backends
/// take three unrelated transports (a `BundleMedium`, a `WebworkStorage` plus a
/// `WebworkKeyProvider`, a `GitHubApiClient`), and two of them sit behind
/// non-default `tom_webwork_core` entry points (seam S26). A shell that
/// constructed them would drag `kdbx` and an HTTP stack into every build,
/// including the web one that cannot link them — so which backends exist stays
/// a composition-root decision, exactly as `WebworkLifecycleController.backends`
/// does for storage.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// Builds the store for [scope] on [backend].
///
/// May throw [WebworkAnnotationBackendUnavailable] — a composition root that
/// has no GitHub token configured is in exactly the position D11 §5 describes,
/// and must say so rather than hand back a sidecar.
///
/// [FutureOr] because the sidecar backend's §4.2 *form* choice is a storage
/// read: whether the folder already holds an encrypted or a plaintext
/// collaboration file cannot be known without asking. A synchronous signature
/// would force the composition root to guess the form and then discover it was
/// wrong on the first flush — which is a new file beside the real one, not an
/// error message.
typedef WebworkAnnotationStoreFactory
    = FutureOr<WebworkAnnotationStore> Function(
  WebworkAnnotationScope scope,
  WebworkAnnotationBackend backend,
);

/// A folder whose store could not be opened (D11 §5 / §4).
///
/// Held as a list rather than thrown onward because opening a document must not
/// fail just because its folder's annotations are unreachable: the document is
/// readable, the annotations are not, and those are different facts. The shell
/// raises one dialog per entry and [WebworkAnnotationController.dismiss]es it.
@immutable
class WebworkAnnotationError {
  final WebworkAnnotationScope scope;
  final Object error;
  final StackTrace stackTrace;

  const WebworkAnnotationError({
    required this.scope,
    required this.error,
    required this.stackTrace,
  });

  /// True for the D11 §5 case the user can act on by changing the setting.
  bool get isBackendUnavailable => error is WebworkAnnotationBackendUnavailable;

  @override
  String toString() => 'WebworkAnnotationError(${scope.folder}: $error)';
}

/// One [WebworkAnnotationStore] per folder, retained by document locator.
class WebworkAnnotationController extends ChangeNotifier {
  /// The D3 §1.2 `collaboration` group — read for its per-location backend
  /// preference (D11 §5). Replaced wholesale by [adoptSettings]; a controller
  /// never edits it, because the settings container is the shell's, not this
  /// controller's.
  WebworkCollaborationSettings settings;

  final WebworkAnnotationStoreFactory _createStore;

  final Map<WebworkAnnotationScope, _FolderEntry> _folders = {};

  /// Folders whose store is being built right now.
  ///
  /// Separate from [_folders] because a store only enters that map once it has
  /// loaded, and the window between the two is real: the factory may read
  /// storage to choose the §4.2 container form, and the GitHub backend loads
  /// over the network. A second `retain` in that window has to find *something*
  /// to join, or it will build a second store for the same folder.
  final Map<WebworkAnnotationScope, _Opening> _openings = {};

  /// Retain count per **document locator**, so two panes on one document
  /// balance independently (each pane retains, each close releases).
  final Map<String, int> _documents = {};

  final List<WebworkAnnotationError> _errors = [];

  /// Folders whose open already failed, so a later document in the same folder
  /// does not re-attempt it.
  ///
  /// Without this, restoring a workspace with ten documents in one unreachable
  /// repository raises ten identical dialogs — one folder failed, but the shell
  /// would report it once per document. Retrying is a *gesture*, not a side
  /// effect of opening another file: the entry is cleared when the settings
  /// change (the user acted on the cause) and when the last document in the
  /// folder closes (the next open is a fresh attempt).
  final Set<WebworkAnnotationScope> _failed = {};

  /// The `author` stamped on every annotation this shell writes (D11 §1.2,
  /// §1.3).
  ///
  /// Here rather than in the D3 `collaboration` settings group because it is
  /// not a preference about a *folder* — it is who this installation is, and
  /// the GitHub backend overwrites it with the authenticated login anyway. The
  /// composition root sets it (a desktop build reads the OS user; a web build
  /// cannot), so the default has to be truthful about knowing nothing rather
  /// than guess a plausible name.
  String author;

  WebworkAnnotationController({
    required this.settings,
    required WebworkAnnotationStoreFactory createStore,
    this.author = 'unknown',
  }) : _createStore = createStore;

  /// Folders that could not be opened, newest last. Never auto-cleared: a
  /// dialog the user has not seen must survive the next rebuild.
  List<WebworkAnnotationError> get errors => List.unmodifiable(_errors);

  /// Drops one reported error once its dialog has been acknowledged.
  void dismiss(WebworkAnnotationError error) {
    if (_errors.remove(error)) notifyListeners();
  }

  /// The store serving [documentLocator], or null when the folder has none —
  /// either because nothing retained it or because opening it failed.
  ///
  /// Consumers take the [WebworkAnnotationStore] interface and never learn the
  /// backend behind it (D2 §4.2).
  WebworkAnnotationStore? storeFor(String documentLocator) =>
      _folders[WebworkAnnotationScope.forDocument(documentLocator)]?.store;

  /// The live store for [scope], if one is open.
  WebworkAnnotationStore? storeForScope(WebworkAnnotationScope scope) =>
      _folders[scope]?.store;

  /// Every open store, for the panels that aggregate across folders.
  Iterable<WebworkAnnotationStore> get stores =>
      _folders.values.map((entry) => entry.store);

  /// Opens (or shares) the store for [documentLocator]'s folder.
  ///
  /// Awaits the store's [WebworkAnnotationStore.load], so a caller that awaits
  /// this has annotations to render rather than an empty store that fills in
  /// later. A failure is recorded in [errors] and leaves no store behind — a
  /// store that never loaded would report empty buckets that are indexed as
  /// "this section has no annotations", which is a claim it cannot make.
  Future<void> retain(String documentLocator) async {
    _documents.update(documentLocator, (n) => n + 1, ifAbsent: () => 1);

    final scope = WebworkAnnotationScope.forDocument(documentLocator);
    final existing = _folders[scope];
    if (existing != null) {
      existing.holders++;
      return;
    }

    // A folder that already failed is not retried by opening another document
    // in it. The document still counts in `_documents`, so the release that
    // balances this retain is the one that clears the failure.
    if (_failed.contains(scope)) return;

    // An open in flight for the same folder is *joined*, never duplicated. Two
    // documents in one folder are routinely opened in the same tick — a
    // restored workspace does exactly that — and building a second store would
    // give each half the annotations and two merge ancestors for one file. The
    // holder is counted on the in-flight open rather than after it, so a close
    // that lands mid-open is not lost.
    final opening = _openings[scope];
    if (opening != null) {
      opening.holders++;
      await opening.future;
      return;
    }

    final open = _Opening();
    _openings[scope] = open;
    open.future = _open(scope, open);
    await open.future;
  }

  /// Resolves the backend, builds the store and loads it. Everything that can
  /// fail is in one place, so every failure ends the same way: an entry in
  /// [errors], no store in the map, and nothing left undisposed.
  Future<void> _open(WebworkAnnotationScope scope, _Opening open) async {
    try {
      final backend = resolveAnnotationBackend(
        scope,
        configured: settings.backendFor(scope.folder),
      );
      final store = await _createStore(scope, backend);
      try {
        await store.load();
      } catch (_) {
        // Disposed rather than kept: it holds a broadcast controller and, on
        // the GitHub backend, an HTTP client, and a store that never loaded
        // would report empty buckets — a claim it cannot make.
        await store.dispose();
        rethrow;
      }
      if (open.holders <= 0) {
        // Every document that wanted this folder closed again while it was
        // loading. The store is correct and useless; dropping it here is what
        // keeps "the last document in a folder disposes exactly one store"
        // true even when the last close beats the first load.
        await store.dispose();
        return;
      }
      _folders[scope] = _FolderEntry(store: store, backend: backend)
        ..holders = open.holders
        ..subscription = store.changes.listen((_) => notifyListeners());
    } catch (error, stack) {
      _failed.add(scope);
      _errors.add(
        WebworkAnnotationError(scope: scope, error: error, stackTrace: stack),
      );
    } finally {
      _openings.remove(scope);
      notifyListeners();
    }
  }

  /// Releases one retain of [documentLocator], disposing the folder's store
  /// when the last document in that folder closes.
  Future<void> release(String documentLocator) async {
    final held = _documents[documentLocator];
    if (held == null) return; // Never retained — a close before an open.
    if (held > 1) {
      _documents[documentLocator] = held - 1;
    } else {
      _documents.remove(documentLocator);
    }

    final scope = WebworkAnnotationScope.forDocument(documentLocator);

    // A close that lands while the store is still loading decrements the
    // *opening*, not the folder — there is no folder entry yet. `_open` reads
    // the count when it finishes and disposes a store nobody is waiting for
    // any more, which is what keeps "the last close disposes exactly one
    // store" true even when the close beats the load.
    final opening = _openings[scope];
    if (opening != null) {
      opening.holders--;
      return;
    }

    // A failed folder has no entry to decrement, so its retry gate is cleared
    // by the *documents*: once the last one in the folder closes, the next open
    // is a fresh attempt rather than a repeat of a failure nobody re-triggered.
    if (_failed.contains(scope) && !_holdsFolder(scope)) {
      _failed.remove(scope);
    }

    final entry = _folders[scope];
    if (entry == null) return;
    entry.holders--;
    if (entry.holders > 0) return;

    _folders.remove(scope);
    await entry.close();
    notifyListeners();
  }

  /// Replaces the settings this controller selects with.
  ///
  /// Deliberately does **not** re-open the open folders: a backend change is a
  /// D11 §5 migration, which copies annotations and is reported, never a silent
  /// swap under a document that is already showing the other backend's data.
  void adoptSettings(WebworkCollaborationSettings next) {
    settings = next;
    // The user changed the thing the open failed on, so the next document in a
    // failed folder tries again. Clearing rather than re-opening keeps the §5
    // rule intact: a folder that is already serving a store is left alone.
    _failed.clear();
    notifyListeners();
  }

  /// True while any open document still lives in [scope].
  bool _holdsFolder(WebworkAnnotationScope scope) => _documents.keys
      .any((locator) => WebworkAnnotationScope.forDocument(locator) == scope);

  // ── D11 §7.3 offline surfacing ──────────────────────────────────────────

  /// Journalled-but-undelivered writes per folder.
  ///
  /// Aggregated here because §7.3 lets `flush()` **succeed** once a write is
  /// journalled — the work is durable, it simply has not been delivered — so the
  /// status line is the only place the user can find out.
  Map<WebworkAnnotationScope, Map<String, Object>> get offlineFailures => {
        for (final entry in _folders.entries)
          if (entry.value.store.offlineFailures.isNotEmpty)
            entry.key: Map.unmodifiable(entry.value.store.offlineFailures),
      };

  /// Total undelivered sections across every open folder.
  int get offlineFailureCount => _folders.values
      .fold(0, (sum, entry) => sum + entry.store.offlineFailures.length);

  /// Re-reads the stores and repaints.
  ///
  /// `offlineFailures` is a plain map on the store rather than a stream — it is
  /// written on the flush path, which the shell drives — so the one caller that
  /// knows a flush just happened tells us, instead of every reader polling.
  void refresh() => notifyListeners();

  @override
  void dispose() {
    final entries = _folders.values.toList();
    _folders.clear();
    _documents.clear();
    // Fire-and-forget: `ChangeNotifier.dispose` is synchronous and the shell
    // has nothing left to await on. Each `close` still runs to completion.
    for (final entry in entries) {
      entry.close();
    }
    super.dispose();
  }
}

/// A store being built, and the holders waiting on it.
///
/// Holders are counted here rather than on the finished entry so that a retain
/// and a release that both land during the open still balance: the count this
/// carries is what `_open` reads to decide whether anyone still wants the
/// store it just finished loading.
class _Opening {
  int holders = 1;

  /// Assigned immediately after construction — `_open` needs the [_Opening] to
  /// count holders on, so the future cannot be a constructor argument.
  late Future<void> future;
}

/// One folder's store plus the bookkeeping that keeps it alive.
class _FolderEntry {
  final WebworkAnnotationStore store;
  final WebworkAnnotationBackend backend;

  /// How many open documents in this folder are using [store].
  int holders = 1;

  StreamSubscription<WebworkAnnotationChange>? subscription;

  _FolderEntry({required this.store, required this.backend});

  Future<void> close() async {
    final sub = subscription;
    subscription = null;
    await sub?.cancel();
    await store.dispose();
  }
}
