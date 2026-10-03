import '../diagnostics/diagnostics.dart';
import '../model/asset.dart';
import '../model/conflict.dart';
import '../model/document.dart';
import '../model/section.dart';
import '../ops/relocate.dart';
import '../store/bundle_medium.dart';
import '../store/merge.dart';
import 'commit_progress.dart';
import 'document_codec.dart';
import 'document_format.dart';
import 'object_ceiling.dart';
import 'seeded_storage.dart';
import 'storage.dart';
import 'storage_failure.dart';

/// An open document, together with the container revision it was read from.
///
/// [document] is **final**: it is the one model of this container for as long
/// as the handle lives. A lost CAS race and a D28 sync pull both fold the
/// container's changes into it in place, as one undoable group ([webworkMergeInto],
/// D2 §7) — so editors, the undo history and every index stay bound to the
/// object they were given.
class WebworkOpenDocument {
  final String locator;

  final WebworkDocument document;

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

  /// When this handle last committed [document] to its container — a save,
  /// a create, a sync push or the Save as that produced it — or null when it
  /// has not committed since it was opened.
  ///
  /// The D4 §2.3 status line's last-save time. On the handle, and stamped by
  /// the store at the commit, because the commit is the one event every save
  /// path shares: the save flow, Save all, a sync push and a conversion all
  /// reach it, and a time kept by any one of their callers would be wrong
  /// after the others. An open is not a save, so it leaves this null.
  DateTime? savedAt;

  WebworkOpenDocument({
    required this.locator,
    required this.document,
    this.head,
    WebworkDocument? base,
    this.savedAt,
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
/// **Nothing is lost.** Every attempt merged before it retried, so the working
/// copy the caller already holds — the open document, or the annotation store —
/// contains everything the user did plus every concurrent change we folded in.
/// The caller can retry, or offer "save as", with no further recovery step.
///
/// The converged state is deliberately *not* carried on the exception. It is
/// the caller's own object, reached the same way it always is; a second
/// reference here would only invite a caller to use the stale one. What the
/// exception does carry is the part the caller cannot otherwise see: the
/// conflicts the abandoned attempts settled.
///
/// [conflicts] is typed on [WebworkSyncConflict] rather than on section
/// conflicts because a D28 §9 sync unit may be a document (D1 §8.3) or a
/// collaboration sidecar (D11 §7.2), and both exhaust their retries the same
/// way.
class WebworkCasExhaustedException extends WebworkStorageException {
  final List<WebworkSyncConflict> conflicts;
  final int attempts;

  WebworkCasExhaustedException(
    String locator, {
    required this.conflicts,
    required this.attempts,
  }) : super(
          locator,
          'The container moved on every one of $attempts commit attempts; '
          'the merged document is intact in memory',
        );
}

/// The commit could not be *attempted* — the transport failed, the container
/// did not move.
///
/// This is the offline case, and it is worth its own type because the caller's
/// response is the opposite of a CAS loss: there is nothing to re-merge and
/// nothing to retry, so the right move is to journal the work and try again
/// when the network returns. It carries [changeset] and [baseHead] because
/// those two values *are* the D3 §4 pending-commit record, and the store is
/// the only layer that holds both — re-deriving the changeset later is not an
/// option, since serializing bumps the version counter.
class WebworkCommitFailedException extends WebworkStorageException {
  /// Exactly the write that did not land.
  final WebworkChangeset changeset;

  /// The head [changeset] was built against.
  final String? baseHead;

  /// The save counter [changeset] writes.
  final int version;

  final String? commitMessage;

  WebworkCommitFailedException(
    String locator, {
    required this.changeset,
    required this.baseHead,
    required this.version,
    required this.commitMessage,
    required Object cause,
  }) : super(
          locator,
          'The commit could not be delivered; the changeset is intact and can '
          'be journaled',
          cause: cause,
        );
}

/// Opens and saves documents over any [WebworkStorage] in any serialization.
///
/// This is where requirements (3) and (4) live: a save is **one changeset,
/// committed under compare-and-swap**, and a lost race is resolved by
/// re-reading, merging **per section UUID** with [webworkMergeDocuments] — the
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

  /// Where an open, a save and a P8 key requirement are recorded (D3 §7.1).
  ///
  /// Here rather than in each caller because this is the one place every open
  /// and every save passes through — the shell's commands, the Forge adapter
  /// and the D28 sync unit's push alike — and the one place that holds the
  /// locator and the outcome together. A **refusal** is not logged here: what
  /// it means depends on who asked (the shell reports a storage failure to a
  /// person, the sync engine journals the same exception and retries), so it is
  /// logged where that decision is made.
  final WebworkDiagnostics diagnostics;

  WebworkDocumentStore({
    required this.backends,
    List<WebworkDocumentCodec> codecs = const [],
    this.diagnostics = const WebworkNullDiagnostics(),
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

  /// The per-object ceiling in force for [locator]'s **own** backend
  /// (D21 §3.4).
  ///
  /// Resolved from the locator rather than from a globally configured backend,
  /// because that is what makes "the same document moved from local storage to
  /// a GitHub repository tightens" true by construction instead of by a
  /// caller's discipline. Two documents open side by side legitimately have
  /// different ceilings.
  WebworkObjectCeiling objectCeilingFor(
    String locator, {
    int? configured = webworkDefaultAssetCeilingBytes,
  }) =>
      WebworkObjectCeiling.of(storageFor(locator), configured: configured);

  /// **D21 §4.3 step 2** — refuse an oversized asset at ingest.
  ///
  /// The whole value of this call is *when* it happens. The same bytes are
  /// refused at save time anyway (every backend enforces its own ceiling in
  /// [WebworkStorage.commit]), but by then the paste was accepted, the block
  /// inserted and the editing done. Asked here, the refusal costs the user
  /// nothing — which is why D21 §3.4 states the ordering as a MUST rather than
  /// as a preference.
  ///
  /// Throws [WebworkObjectTooLargeException]; returns normally when the asset
  /// fits.
  void guardAssetIngest(
    String locator,
    int byteCount, {
    int? configured = webworkDefaultAssetCeilingBytes,
    String what = 'This asset',
  }) =>
      objectCeilingFor(locator, configured: configured)
          .enforce(byteCount, locator: locator, what: what);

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
    final document = await _keyed(
      WebworkStorageStep.open,
      locator,
      () => codecFor(locator).read(storage, locator),
    );
    diagnostics.log(WebworkDiagnosticEvent(
      operation: 'document.open',
      fields: {
        'locator': locator,
        'format': WebworkDocumentFormat.fromLocator(locator).name,
        'head': head,
        'sections': document.sections.length,
      },
    ));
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
        step: WebworkStorageStep.create,
      );

  /// Saves [open] as one atomic commit, converging with concurrent saves.
  ///
  /// On success [open] is advanced to the new revision, so the same handle can
  /// be saved again.
  Future<WebworkSaveResult> save(
    WebworkOpenDocument open, {
    DateTime? now,
    String? message,
    Map<String, WebworkSection> extraHistory = const {},
    WebworkCommitProgressSink? onProgress,
    WebworkStorageStep step = WebworkStorageStep.save,
  }) async {
    assert(step != WebworkStorageStep.open, 'a save is a save or a create');
    final storage = storageFor(open.locator);
    final codec = codecFor(open.locator);

    // Merge losers accumulate across attempts: a version that lost in round
    // one never reached the container, so it still has to be snapshotted by
    // the attempt that finally lands. Seeded from [extraHistory] because a
    // caller that merged *before* calling us — the sync engine's pull phase
    // (D28 §4) — holds losers this save is the first chance to snapshot.
    final pendingHistory = Map.of(extraHistory);
    final conflicts = <WebworkMergeConflict>[];

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      final change = await _keyed(
        step,
        open.locator,
        () => codec.serialize(
          storage,
          open.locator,
          open.document,
          extraHistory: pendingHistory,
          now: now,
        ),
      );
      final text = message ?? commitMessage(open.document, change.version);
      try {
        final head = await _commit(storage, open, change, text, onProgress);
        open.head = head;
        open.savedAt = DateTime.now();
        // What we just committed is what the container now holds, so it is
        // the ancestor the *next* save merges against.
        open.base = open.document.clone();
        diagnostics.log(WebworkDiagnosticEvent(
          operation: 'document.${step.id}',
          // A save that had to settle conflicts is one somebody should look
          // at: D1 §8.4 recorded them, and the merge view is waiting.
          level: conflicts.isEmpty
              ? WebworkDiagnosticLevel.info
              : WebworkDiagnosticLevel.warn,
          fields: {
            'locator': open.locator,
            'version': change.version,
            'head': head,
            'attempts': attempt,
            'warnings': change.warnings.length,
            'conflicts': conflicts.length,
            if (conflicts.isNotEmpty)
              'conflictSections': [for (final c in conflicts) c.sectionId],
          },
        ));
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
            conflicts: List.unmodifiable(conflicts),
            attempts: attempt,
          );
        }
        await _converge(storage, codec, open, pendingHistory, conflicts);
      }
    }
    throw StateError('unreachable: the retry loop always returns or throws');
  }

  /// Runs [read] and records a P8 key requirement before passing it on.
  ///
  /// The requirement is not a failure — the shell answers it with the W11
  /// prompt and tries again — but it is the commonest reason a KDBX document
  /// "would not open", and a log that showed only the eventual open would not
  /// say that a prompt came first. The exception's reason is a sentence for
  /// the prompt and stays out of the log, which keeps to locators (§7.1).
  Future<T> _keyed<T>(
    WebworkStorageStep step,
    String locator,
    Future<T> Function() read,
  ) async {
    try {
      return await read();
    } on WebworkKeyRequiredException {
      diagnostics.log(WebworkDiagnosticEvent(
        operation: 'document.key.required',
        fields: {'locator': locator, 'step': step.id},
      ));
      rethrow;
    }
  }

  /// Commits one attempt, separating "the container moved" from "the commit
  /// never arrived".
  ///
  /// Only the first is worth retrying. Retrying a dead transport three times
  /// just delays the journal entry by three round-trip timeouts, so a
  /// non-CAS failure is re-thrown immediately — carrying the changeset out,
  /// which is the whole reason this is a separate method.
  ///
  /// A quota refusal is the third case and passes straight through unwrapped.
  /// It is not a delivery failure: the changeset was never accepted *and* is
  /// reproducible from the working copy, so journaling it would queue a
  /// duplicate of what the next cycle rebuilds anyway. The caller waits out the
  /// stated reset instead — the same subsumption argument the journal drain
  /// makes (D-D28-6).
  Future<String> _commit(
    WebworkStorage storage,
    WebworkOpenDocument open,
    WebworkSerializedChange change,
    String message,
    WebworkCommitProgressSink? onProgress,
  ) async {
    try {
      return await storage.commit(
        open.locator,
        change.changeset,
        expectedHead: open.head,
        message: message,
        onProgress: onProgress,
      );
    } on WebworkCasConflictException {
      rethrow;
    } on WebworkRateLimitException {
      rethrow;
    } catch (cause) {
      throw WebworkCommitFailedException(
        open.locator,
        changeset: change.changeset,
        baseHead: open.head,
        version: change.version,
        commitMessage: message,
        cause: cause,
      );
    }
  }

  /// Re-reads the container and folds it into [open] per section UUID.
  ///
  /// **When there is no container, there is nothing to fold.** A lost race
  /// does not imply that *this document* moved: on a backend whose
  /// compare-and-swap is on something wider — a git branch — a stranger saving
  /// a different document loses it for us too. So the container may not exist,
  /// either because ours is a first save or because it was deleted remotely
  /// since we read it. Theirs is then empty, the working copy is already the
  /// whole truth, and the retry is a create.
  ///
  /// That is decided from the head, **before** any read, and never by catching
  /// the read's failure: a container that is there and cannot be read — a
  /// corrupt bundle, a KDBX whose key this device does not hold — is a
  /// different fact, and a retry that wrote over it would destroy the
  /// evidence.
  Future<void> _converge(
    WebworkStorage storage,
    WebworkDocumentCodec codec,
    WebworkOpenDocument open,
    Map<String, WebworkSection> extraHistory,
    List<WebworkMergeConflict> conflicts,
  ) async {
    // Same head-before-content ordering as `open`, and for the same reason.
    final head = await storage.headOf(open.locator);
    if (head == null) {
      open.head = null;
      // Nothing is shared with a container that is not there, so every
      // section is an addition — the state a handle is created in.
      open.base = WebworkDocument(rootId: open.document.rootId);
      return;
    }
    final theirs = await codec.read(storage, open.locator);
    final result = webworkMergeInto(
      open.document,
      theirs,
      base: open.base,
      locator: open.locator,
    );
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
  static String commitMessage(WebworkDocument document, int version) =>
      'webwork: save ${_nameOf(document)} (v$version)';

  /// `webwork: save as <document name> (v<version>)` — a [convert]'s commit.
  static String conversionMessage(WebworkDocument document, int version) =>
      'webwork: save as ${_nameOf(document)} (v$version)';

  static String _nameOf(WebworkDocument document) {
    final headline = document.sections[document.rootId]?.headline ?? '';
    return headline.isEmpty ? 'document' : headline;
  }

  // ── Conversion (D1 §9, D4 §4.4) ───────────────────────────────────────────

  /// Writes [source]'s document, **as it is in memory**, to a new container
  /// at [target] in [target]'s format — the write half of Save as.
  ///
  /// Nothing about [source] changes: not its container, not its handle, not
  /// its model. What is written is a **copy** of the model, so a refused write
  /// leaves the open document exactly as it was; the caller brings the model
  /// level with the new container once this has returned
  /// ([webworkConcludeConversion]).
  ///
  /// Every section keeps its UUID: the copy is the same section set, written
  /// by the target's own codec. References are written as the model holds
  /// them — internal ones are never rewritten (D1 §9.1), and the caller has
  /// already re-relativized the document's own locators for [target].
  ///
  /// **Directory ↔ ZIP starts from the stored bytes.** When both forms are
  /// plaintext and the source container is still at the revision [source] was
  /// read from, the target is seeded with a byte-for-byte copy of it —
  /// fragments, manifest and `.history/` alike ([webworkRepackageBundle],
  /// D1 §9.2). Then:
  ///
  /// - a model with no unsaved changes is written as that copy and nothing
  ///   else: the repackaging, with `version` not bumped;
  /// - a model with unsaved changes is saved over that copy, as an ordinary
  ///   save would save over the source — only changed sections are written,
  ///   each displaced version goes to `.history/`, and `version` advances
  ///   (D1 §9.5 "conversion is a save in the target mode").
  ///
  /// Otherwise — KDBX on either side, or a source that has moved on since it
  /// was read — the copy is serialized into an empty target. The target's
  /// history then starts at the conversion: KDBX entry history and `.history/`
  /// have no common form, and a source that moved on holds history for
  /// versions this model never saw. The source keeps its own history untouched.
  ///
  /// Refused, before anything is written, when [target] is [source]'s own
  /// locator, when its format has no registered codec, and when something is
  /// already stored at [target] — Save as writes a new document and never
  /// replaces one.
  Future<WebworkConversionResult> convert(
    WebworkOpenDocument source,
    String target, {
    DateTime? now,
    WebworkCommitProgressSink? onProgress,
  }) async {
    if (target == source.locator) {
      throw WebworkStorageException(
        target,
        'Save as needs a place or a format the document does not already have',
      );
    }
    final targetFormat = WebworkDocumentFormat.fromLocator(target);
    final codec = codecFor(target);
    final storage = storageFor(target);
    if (await storage.headOf(target) != null) {
      throw WebworkStorageException(
        target,
        'Something is already stored here. Save as writes a new document and '
        'does not replace one; choose another name or place',
      );
    }

    final document = source.document;
    final plaintext = !source.format.isEncrypted && !targetFormat.isEncrypted;
    final seed = plaintext ? await _storedCopy(source) : null;
    final copy = document.clone();

    final WebworkChangeset changeset;
    final int version;
    final List<String> warnings;
    final WebworkDocument base;
    final bool repackaged = seed != null && !document.dirty;
    if (seed != null && repackaged) {
      changeset = _wholeContainer(seed, WebworkChangeset(), targetFormat);
      version = document.version;
      warnings = const [];
      base = source.base.clone();
    } else {
      final view =
          seed == null ? storage : WebworkSeededStorage(storage, target, seed);
      final change = await _keyed(
        WebworkStorageStep.convert,
        target,
        () => codec.serialize(view, target, copy, now: now),
      );
      changeset = seed == null
          ? change.changeset
          : _wholeContainer(seed, change.changeset, targetFormat);
      version = change.version;
      warnings = change.warnings;
      base = targetFormat.isEncrypted
          ? copy
          : webworkStripPasswordSections(copy).document;
    }

    final String head;
    try {
      head = await storage.commit(
        target,
        changeset,
        expectedHead: null,
        message: conversionMessage(document, version),
        onProgress: onProgress,
      );
    } on WebworkCasConflictException {
      throw WebworkStorageException(
        target,
        'A document appeared here while this one was being written. Nothing '
        'was replaced; choose another name or place',
      );
    }
    diagnostics.log(WebworkDiagnosticEvent(
      operation: 'document.convert',
      fields: {
        'locator': source.locator,
        'target': target,
        'format': targetFormat.name,
        'repackaged': repackaged,
        'version': version,
        'head': head,
        'warnings': warnings.length,
      },
    ));
    return WebworkConversionResult(
      handle: WebworkOpenDocument(
        locator: target,
        document: document,
        head: head,
        base: base,
        savedAt: DateTime.now(),
      ),
      source: source.locator,
      version: version,
      formatVersion: copy.formatVersion,
      assetHistory: copy.assets.history,
      warnings: warnings,
      repackaged: repackaged,
    );
  }

  /// A memory copy of [source]'s stored bundle, byte for byte, or null when the
  /// container is not the one [source] was read from — never saved, or moved
  /// on since.
  Future<WebworkMemoryBundleMedium?> _storedCopy(
    WebworkOpenDocument source,
  ) async {
    final head = source.head;
    if (head == null) return null;
    final storage = storageFor(source.locator);
    if (await storage.headOf(source.locator) != head) return null;
    final stored = source.format == WebworkDocumentFormat.zipBundle
        ? WebworkMemoryBundleMedium.fromZip(
            await storage.readBytes(source.locator))
        : await storage.readBundle(source.locator);
    final copy = WebworkMemoryBundleMedium();
    await webworkRepackageBundle(stored, copy);
    return copy;
  }

  /// The whole container [seed] becomes once [change] is applied to it, as a
  /// changeset into an empty [format] target.
  static WebworkChangeset _wholeContainer(
    WebworkMemoryBundleMedium seed,
    WebworkChangeset change,
    WebworkDocumentFormat format,
  ) {
    if (change.isSingleFile) return change;
    final files = {
      for (final entry in seed.files.entries)
        if (!change.deletes.contains(entry.key)) entry.key: entry.value,
      ...change.writes,
    };
    return format == WebworkDocumentFormat.zipBundle
        ? WebworkChangeset.singleFile(WebworkMemoryBundleMedium(files).toZip())
        : WebworkChangeset(writes: files);
  }

  void close() {
    for (final backend in backends) {
      backend.close();
    }
  }
}

/// What [WebworkDocumentStore.convert] wrote.
class WebworkConversionResult {
  /// The open document's handle at its new place: the **same model** as the
  /// source's, the target's revision, and the target's content as the
  /// ancestor of the next merge. The source's handle is not touched.
  final WebworkOpenDocument handle;

  /// The locator the document was converted from, which still holds it.
  final String source;

  /// The target's save counter — the source's own when [repackaged].
  final int version;

  final String formatVersion;

  /// The target's history area for retired assets (D21 §3.3).
  final WebworkAssetHistory? assetHistory;

  /// What the target's serializer reported — the stripped password sections
  /// of a plaintext target (D1 §9.3), among others.
  final List<String> warnings;

  /// Whether the target is a byte-for-byte copy of the stored source (D1 §9.2).
  final bool repackaged;

  const WebworkConversionResult({
    required this.handle,
    required this.source,
    required this.version,
    required this.formatVersion,
    required this.assetHistory,
    required this.warnings,
    required this.repackaged,
  });

  String get target => handle.locator;
}

/// Brings the open model level with the container [result] wrote: a
/// plaintext target holds no password section, so the model drops them
/// (D1 §9.3, through [webworkDropPasswordSections]); then the target's
/// counters and history area are the model's, and the model is clean.
///
/// Run inside the provisional group the Save as opened
/// ([WebworkDocument.runProvisionalGroup]), so the drop is part of the one
/// history entry the conversion made, and an Undo brings the sections back as
/// unsaved work.
void webworkConcludeConversion(WebworkConversionResult result) {
  final document = result.handle.document;
  if (!result.handle.format.isEncrypted) webworkDropPasswordSections(document);
  document
    ..version = result.version
    ..formatVersion = result.formatVersion
    ..assets.history = result.assetHistory
    ..markClean();
}
