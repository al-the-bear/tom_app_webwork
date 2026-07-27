import '../model/document.dart';
import '../model/section.dart';
import '../store/merge.dart';
import 'document_codec.dart';
import 'document_format.dart';
import 'storage.dart';

/// An open document, together with the container revision it was read from.
///
/// [document] is reassignable because a merge produces a **new**
/// [WebworkDocument] rather than mutating either input — so after a lost CAS
/// race the handle points at the converged document and the caller's editors
/// re-bind to it.
class WebworkOpenDocument {
  final String locator;

  WebworkDocument document;

  /// The container revision [document] was read from, and the revision the
  /// next save compares against. Null means "this container does not exist
  /// yet", which is how a new document is created.
  String? head;

  /// The container's content as we last saw it — the common ancestor a merge
  /// classifies changes against.
  ///
  /// Held separately from [document] because editors mutate [document] in
  /// place: without an untouched snapshot, a merge cannot tell a section *we*
  /// edited from one *they* edited, and would report both as conflicts. It
  /// advances on every successful save and on every convergence, always to
  /// whatever the container holds at that moment.
  ///
  /// Empty for a document that does not exist yet — nothing is shared, so
  /// every section is an addition.
  WebworkDocument base;

  WebworkOpenDocument({
    required this.locator,
    required this.document,
    this.head,
    WebworkDocument? base,
  }) : base = base ?? WebworkDocument(rootId: document.rootId);

  WebworkDocumentFormat get format =>
      WebworkDocumentFormat.fromLocator(locator);
}

/// Outcome of a successful save.
class WebworkSaveResult {
  final int version;

  /// The new container revision.
  final String head;

  /// Listed serialization warnings (e.g. stripped password sections, P7).
  final List<String> warnings;

  /// Conflicts settled while converging with concurrent saves, in the order
  /// they were found. Empty on an uncontended save.
  final List<WebworkMergeConflict> conflicts;

  /// How many commit attempts it took. 1 on an uncontended save.
  final int attempts;

  const WebworkSaveResult({
    required this.version,
    required this.head,
    required this.warnings,
    required this.conflicts,
    required this.attempts,
  });

  bool get hadConflicts => conflicts.isNotEmpty;
}

/// The container kept moving faster than we could merge and re-commit.
///
/// The converged [document] is carried out with the exception: everything the
/// user typed is in it, plus every concurrent change we managed to merge, so
/// the caller can offer "save as" or simply retry without losing work.
class WebworkCasExhaustedException extends WebworkStorageException {
  final WebworkDocument document;
  final List<WebworkMergeConflict> conflicts;
  final int attempts;

  WebworkCasExhaustedException(
    String locator, {
    required this.document,
    required this.conflicts,
    required this.attempts,
  }) : super(
          locator,
          'The container moved on every one of $attempts commit attempts; '
          'the merged document is intact in memory',
        );
}

/// Opens and saves documents over any [WebworkStorage] in any serialization.
///
/// This is where requirements (3) and (4) live: a save is **one changeset,
/// committed under compare-and-swap**, and a lost race is resolved by
/// re-reading, merging **per section UUID** with [mergeDocuments] — the
/// existing D1 §8.3 merge, called and not reimplemented — and retrying, up to
/// [maxAttempts] times. The merge is given
/// [WebworkOpenDocument.base] as the ancestor, which is what keeps an ordinary
/// two-writer race conflict-*free* when the two writers touched different
/// sections.
///
/// Re-serializing on every attempt (rather than resending the rejected bytes)
/// is what makes the retry correct: the version counter and the `.history/`
/// snapshots are recomputed against whatever the container now holds.
class WebworkDocumentStore {
  /// Attempt budget for a contended save. Three is enough that a genuine
  /// two-writer race converges and few enough that a pathologically busy
  /// container surfaces as an error instead of an infinite loop.
  static const maxAttempts = 3;

  final List<WebworkStorage> backends;
  final List<WebworkDocumentCodec> codecs;

  WebworkDocumentStore({
    required this.backends,
    List<WebworkDocumentCodec> codecs = const [],
  }) : codecs = codecs.isEmpty
            ? const [WebworkBundleDocumentCodec()]
            : List.unmodifiable(codecs);

  WebworkStorage storageFor(String locator) => backends.firstWhere(
        (backend) => backend.handles(locator),
        orElse: () => throw WebworkStorageException(
          locator,
          'No storage backend handles this locator',
        ),
      );

  WebworkDocumentCodec codecFor(String locator) {
    final format = WebworkDocumentFormat.fromLocator(locator);
    return codecs.firstWhere(
      (codec) => codec.handles(format),
      orElse: () => throw WebworkStorageException(
        locator,
        'No document codec handles ${format.extension} containers',
      ),
    );
  }

  /// Reads the document at [locator] and pins the revision it came from.
  ///
  /// The head is read **before** the content on purpose. Read the other way
  /// round, a concurrent save landing between the two calls would leave us
  /// holding old content stamped with the new revision — and the next save
  /// would silently clobber it. This order can only ever be pessimistic: we
  /// may claim an older revision than we hold, which costs a needless merge,
  /// never a lost write.
  Future<WebworkOpenDocument> open(String locator) async {
    final storage = storageFor(locator);
    final head = await storage.headOf(locator);
    final document = await codecFor(locator).read(storage, locator);
    return WebworkOpenDocument(
      locator: locator,
      document: document,
      head: head,
      // A clone, because editors mutate `document` in place and the ancestor
      // has to stay as the container had it.
      base: document.clone(),
    );
  }

  /// Creates [document] at [locator], failing if something is already there.
  Future<WebworkSaveResult> create(
    String locator,
    WebworkDocument document, {
    DateTime? now,
  }) =>
      save(
        WebworkOpenDocument(locator: locator, document: document),
        now: now,
      );

  /// Saves [open] as one atomic commit, converging with concurrent saves.
  ///
  /// On success [open] is advanced to the new revision, so the same handle can
  /// be saved again.
  Future<WebworkSaveResult> save(
    WebworkOpenDocument open,
    {DateTime? now,
    String? message}) async {
    final storage = storageFor(open.locator);
    final codec = codecFor(open.locator);

    // Merge losers accumulate across attempts: a version that lost in round
    // one never reached the container, so it still has to be snapshotted by
    // the attempt that finally lands.
    final extraHistory = <String, WebworkSection>{};
    final conflicts = <WebworkMergeConflict>[];

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      final change = await codec.serialize(
        storage,
        open.locator,
        open.document,
        extraHistory: extraHistory,
        now: now,
      );
      try {
        final head = await storage.commit(
          open.locator,
          change.changeset,
          expectedHead: open.head,
          message: message ?? commitMessage(open.document, change.version),
        );
        open.head = head;
        // What we just committed is what the container now holds, so it is
        // the ancestor the *next* save merges against.
        open.base = open.document.clone();
        return WebworkSaveResult(
          version: change.version,
          head: head,
          warnings: change.warnings,
          conflicts: List.unmodifiable(conflicts),
          attempts: attempt,
        );
      } on WebworkCasConflictException {
        if (attempt == maxAttempts) {
          throw WebworkCasExhaustedException(
            open.locator,
            document: open.document,
            conflicts: List.unmodifiable(conflicts),
            attempts: attempt,
          );
        }
        await _converge(storage, codec, open, extraHistory, conflicts);
      }
    }
    throw StateError('unreachable: the retry loop always returns or throws');
  }

  /// Re-reads the container and folds it into [open] per section UUID.
  Future<void> _converge(
    WebworkStorage storage,
    WebworkDocumentCodec codec,
    WebworkOpenDocument open,
    Map<String, WebworkSection> extraHistory,
    List<WebworkMergeConflict> conflicts,
  ) async {
    // Same head-before-content ordering as `open`, and for the same reason.
    final head = await storage.headOf(open.locator);
    final theirs = await codec.read(storage, open.locator);
    final result = mergeDocuments(open.document, theirs, base: open.base);
    open.document = result.merged;
    open.head = head;
    // The container now holds `theirs`, and the merged document is derived
    // from it — so it is the ancestor for a second lost race. Not cloned: it
    // was read for this call and nothing else holds it.
    open.base = theirs;
    conflicts.addAll(result.conflicts);
    extraHistory.addAll(result.losersForHistory);
  }

  /// `webwork: save <document name> (v<version>)` — the commit message backends
  /// that have commits use. Backends that do not simply ignore it.
  static String commitMessage(WebworkDocument document, int version) {
    final headline = document.sections[document.rootId]?.headline ?? '';
    final name = headline.isEmpty ? 'document' : headline;
    return 'webwork: save $name (v$version)';
  }

  void close() {
    for (final backend in backends) {
      backend.close();
    }
  }
}
