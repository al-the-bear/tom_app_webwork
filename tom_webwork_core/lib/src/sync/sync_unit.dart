/// What the D28 §9 loop actually converges: a **sync unit**, not a document.
///
/// §9 says it in one sentence — *"Each open document (and each collaboration
/// sidecar, D11) is an independent sync unit with its own state and cadence.
/// The collaboration file syncs by the **same loop**"* — and the word doing the
/// work is *same*. A second loop for annotations would have to grow its own
/// state machine, its own offline journal, its own rate-limit handling and its
/// own conflict queue, and every one of those would then be a place the two
/// could drift.
///
/// So the engine is re-pointed at this interface instead. Everything §9 asks
/// for is a consequence: a unit is one container, so it has one head and one
/// compare-and-swap; a unit is independent, so one engine per unit gives each
/// its own state and cadence for free; and a unit's merge is per UUID either
/// way — sections for a document (D1 §8.3), annotation items for a sidecar
/// (D11 §7.2) — so both produce [WebworkSyncConflict]s and share one queue and
/// one merge view.
///
/// The interface is deliberately transport-shaped rather than document-shaped.
/// It names a container, a revision, and the two halves of a cycle. It does not
/// name a `WebworkDocument`, which is precisely why a sidecar can implement it
/// without pretending to be one.
library;

import 'dart:async';
import 'dart:typed_data';

import '../collaboration/annotation_merge.dart';
import '../collaboration/annotation_store.dart';
import '../collaboration/container_codec.dart';
import '../collaboration/sidecar_store.dart';
import '../model/annotation.dart';
import '../model/appointment.dart';
import '../model/change_event.dart';
import '../model/collaboration.dart';
import '../model/comment.dart';
import '../model/conflict.dart';
import '../model/section.dart';
import '../storage/document_store.dart';
import '../storage/storage.dart';
import '../store/merge.dart';

/// One container the loop keeps converged, on its own cadence.
///
/// Implementations own their serialization and their merge; the engine owns
/// the state machine, the journal and the schedule. That split is what keeps
/// D-D28-1 ("no merge in the engine, no serialization in the engine") true now
/// that there are two kinds of thing to merge.
abstract interface class WebworkSyncUnit {
  /// The container this unit converges — the journal key, the status key, and
  /// the key the scheduler batches head reads by.
  String get locator;

  /// The revision [locator] held when we last read or wrote it. Null means the
  /// container does not exist yet.
  ///
  /// Settable because the journal drain commits outside [push] and must record
  /// where it landed; nothing else writes it.
  String? head;

  /// Where [locator] lives.
  WebworkStorage get storage;

  /// Fires once per local change. The payload is deliberately nothing: the
  /// engine pushes the working copy, never an individual edit (D-D28-4), so
  /// what it needs to know is *that* something changed and no more.
  Stream<void> get edits;

  /// Whether local work is waiting for a push that has not happened yet.
  ///
  /// **The one record of it.** The engine reads this live — for
  /// `needsCycle`, for whether a cycle pushes, for the state it shows — and
  /// keeps no copy, because a copy is a second fact that can disagree with the
  /// first. So a [push] must clear exactly what it carried and nothing more: a
  /// unit that stayed dirty after its work had landed would answer "I need a
  /// cycle" on every tick for the rest of the session, and one that cleared an
  /// edit made while the push was in flight would never send it.
  bool get hasLocalChanges;

  /// Converges the working copy with the container as of [remoteHead], which
  /// the caller has already established differs from [head].
  ///
  /// Returns the two-sided divergences of D28 §5. Everything else the merge
  /// settles silently.
  Future<List<WebworkSyncConflict>> pull(String remoteHead);

  /// Publishes the working copy under compare-and-swap.
  ///
  /// Throws [WebworkCasExhaustedException] when the container outran the retry
  /// budget, and [WebworkCommitFailedException] when the commit never reached
  /// the transport — the engine journals the second and waits out the first.
  Future<List<WebworkSyncConflict>> push();

  Future<void> dispose();
}

/// A document (D1) as a sync unit.
///
/// A thin adapter, and thin on purpose: [WebworkDocumentStore.save] already
/// owns the CAS retry, the re-merge between attempts and the `.history/`
/// snapshotting, so this class adds exactly two things the store cannot know —
/// the losers a *pull* produced, which only the following push can snapshot,
/// and the re-subscription that keeps the edit stream attached after a merge
/// replaces [WebworkOpenDocument.document] with a new object.
final class WebworkDocumentSyncUnit implements WebworkSyncUnit {
  final WebworkDocumentStore store;

  /// The open document. The engine reassigns [WebworkOpenDocument.document] on
  /// a merge, which is why editors must read sections through the handle rather
  /// than cache the [WebworkDocument] instance.
  final WebworkOpenDocument open;

  /// Losers from a merge the *pull* phase performed. They have to reach
  /// `.history/` (D28 §5), and the only write that can put them there is the
  /// push that follows, so they are held between the two phases.
  final Map<String, WebworkSection> _pendingHistory = {};

  /// Synchronous, because this is a relay and not a queue.
  ///
  /// D2 §8.2 delivers change events synchronously, in mutation order. A relay
  /// that added a microtask would leave the engine's `state` one turn behind
  /// the document's actual content — so a shell that rebuilds in the same turn
  /// as the mutation (which is what a Flutter editor does) paints `clean` over
  /// a document that is already dirty. The engine does no work in the listener
  /// beyond flipping a flag and publishing a status on its own **async**
  /// controller, so nothing here re-enters a mutation.
  final StreamController<void> _edits =
      StreamController<void>.broadcast(sync: true);
  StreamSubscription<WebworkChangeEvent>? _source;
  bool _hasLocalChanges = false;

  WebworkDocumentSyncUnit({required this.store, required this.open}) {
    _bind();
  }

  @override
  String get locator => open.locator;

  @override
  String? get head => open.head;

  @override
  set head(String? value) => open.head = value;

  @override
  WebworkStorage get storage => store.storageFor(open.locator);

  @override
  Stream<void> get edits => _edits.stream;

  /// True once a `user`/`undo` change has arrived — **or** while the document
  /// has never been committed at all.
  ///
  /// The second clause is not a convenience. A document created in memory and
  /// handed to an engine has no revision on the remote it could be equal to, so
  /// every byte of it is work the remote does not have; without this it would
  /// sit `clean`, never satisfy [WebworkSyncEngine.needsCycle], and never
  /// reach the remote — the silent-loss failure the change stream exists to
  /// prevent. It used to be papered over by callers reaching for
  /// `markEdited()` by hand, which is precisely the second write path seam S8
  /// forbids.
  @override
  bool get hasLocalChanges => _hasLocalChanges || open.head == null;

  @override
  Future<List<WebworkSyncConflict>> pull(String remoteHead) async {
    final theirs = await store.codecFor(locator).read(storage, locator);
    final result = mergeDocuments(
      open.document,
      theirs,
      base: open.base,
      locator: open.locator,
    );
    open.document = result.merged;
    open.head = remoteHead;
    // The container holds `theirs`, and the merged document is derived from it
    // — so `theirs` is the ancestor the next merge classifies against.
    open.base = theirs;
    _pendingHistory.addAll(result.losersForHistory);
    // The merge produced a new document object; the edit subscription has to
    // follow it or the unit goes deaf.
    _bind();
    return result.conflicts;
  }

  @override
  Future<List<WebworkSyncConflict>> push() async {
    // Cleared **before** the save serializes, so an edit that lands while the
    // commit is in flight sets it again and is sent by the next cycle; and
    // restored if the save does not land, because then nothing was carried.
    _hasLocalChanges = false;
    final before = open.document;
    try {
      final result = await store.save(open, extraHistory: _pendingHistory);
      _pendingHistory.clear();
      // A save that lost a race merged and handed back a new document object;
      // the edit subscription follows it, as it does after a pull, or every
      // later edit would go unnoticed by the loop.
      if (!identical(before, open.document)) _bind();
      return result.conflicts;
    } catch (_) {
      if (!identical(before, open.document)) _bind();
      _hasLocalChanges = true;
      rethrow;
    }
  }

  /// Subscribes to the document's change stream (D2 §8.2), which is the only
  /// change-propagation channel in the model — so the loop learns about an edit
  /// the same way the search index and the TOC do.
  ///
  /// `merge` and `load` events are excluded: those are the loop's own work
  /// coming back round, and treating them as local edits would make every pull
  /// re-dirty the document and the loop never settle.
  void _bind() {
    unawaited(_source?.cancel());
    _source = open.document.changes.listen((event) {
      if (event.origin == WebworkChangeOrigin.user ||
          event.origin == WebworkChangeOrigin.undo) {
        _hasLocalChanges = true;
        if (!_edits.isClosed) _edits.add(null);
      }
    });
  }

  @override
  Future<void> dispose() async {
    unawaited(_source?.cancel());
    _source = null;
    await _edits.close();
  }
}

/// A folder's collaboration sidecar (D11 §2.1) as a sync unit.
///
/// **The unit is the sidecar file, not the folder.** A folder locator would
/// make every document save in that folder move the sidecar's head, so the two
/// units would fight over one compare-and-swap and the sidecar would pull on
/// every unrelated document save. Addressing the file directly gives it the
/// independent revision the woneprp11 §9 amendment already established for
/// documents — a head is the object sha of a *path*, which is exactly what
/// makes many containers on one branch independent units.
///
/// The merge is [mergeAnnotations] — the existing D11 §7.2 per-`(section, kind,
/// id)` three-way, called and not reimplemented, for the same reason the
/// document unit calls [mergeDocuments].
///
/// **No `.history/` write on this path** — normative, D11 §2.1. The
/// medium-backed [WebworkSidecarAnnotationStore.persist] snapshots the replaced
/// file because a plain directory forgets; a synced sidecar is versioned by the
/// backend it syncs to — for the wave-1 GitHub tier the commit *is* the history
/// — and writing a second copy into the same container would put a growing pile
/// of snapshots into every push. The losing version is not dropped: it travels
/// on [WebworkAnnotationConflict.loser] into the same conflict queue the merge
/// view reads, which is a slot at the granularity of the item that lost, where
/// the whole-file snapshot is not.
///
/// **One writer per collaboration file** (D11 §9 criterion 17). A folder's
/// container is owned either by its store's own writer or by this unit, never
/// both: two writers over one file keep two independent merge ancestors, so
/// each would classify the other's writes against a stale base.
///
/// **Either §4.1 form.** The container's serialization is a
/// [WebworkCollaborationContainerCodec], so the plaintext and the encrypted
/// sidecar are the same unit with a different codec rather than two units —
/// which is what puts an encrypted folder on the D28 §4 scheduler at all. Its
/// store's internal compare-and-swap was previously the only thing converging
/// it, and a mechanism the scheduler cannot see never **pulls**: a remote
/// annotation arrived only when this device happened to write.
///
/// The locator is **derived from the codec's form**, never passed alongside it.
/// The two can therefore not disagree, which matters because a mismatch fails
/// late and unhelpfully — a YAML reader handed KDBX bytes reports a parse error
/// about a file the user believes is fine.
final class WebworkCollaborationSyncUnit implements WebworkSyncUnit {
  /// Attempt budget for a contended push — the same three as
  /// [WebworkDocumentStore.maxAttempts], and the same argument: enough that a
  /// genuine two-writer race converges, few enough that a pathologically busy
  /// container surfaces as an error rather than an infinite loop.
  static const maxAttempts = WebworkDocumentStore.maxAttempts;

  final WebworkAnnotationStoreBase annotations;

  /// How this folder's container serializes (D11 §2).
  final WebworkCollaborationContainerCodec container;

  @override
  final String locator;

  @override
  final WebworkStorage storage;

  @override
  String? head;

  /// The content the container held when we last read or wrote it — the merge
  /// ancestor. Without it every item the other side added would look like one
  /// we deleted.
  WebworkCollaboration _base = WebworkCollaboration();

  /// The **bytes** the container held at [_base], or null when it does not
  /// exist yet.
  ///
  /// Kept beside the decoded ancestor, not instead of it, because the two
  /// answer different questions: `_base` is what the merge classifies against,
  /// these are what the next encode writes onto. A form that keeps per-item
  /// history inside the container — the encrypted one does, one KDBX entry per
  /// bucket with its own history — loses all of it if encoded from state alone.
  Uint8List? _currentBytes;

  /// Synchronous for the reason [WebworkDocumentSyncUnit]'s is.
  final StreamController<void> _edits =
      StreamController<void>.broadcast(sync: true);
  StreamSubscription<WebworkAnnotationChange>? _source;

  WebworkCollaborationSyncUnit({
    required this.annotations,
    required this.storage,
    required String folder,
    WebworkCollaborationContainerCodec container =
        const WebworkYamlCollaborationContainerCodec(),
    this.head,
    WebworkCollaboration? base,
    Uint8List? baseBytes,
  })  : container = container,
        locator = container.form.locatorIn(folder),
        // A store that replayed mutations at its load read the container
        // first, and what it read is the ancestor of what it then applied.
        _base = base ?? annotations.takeReplayBase() ?? WebworkCollaboration(),
        _currentBytes = baseBytes {
    // No origin filter here, and none is needed: a sidecar change event is
    // *by construction* a human's write. The store emits only from `_touched`,
    // which every mutation goes through and which [pull]'s `adoptMerged`
    // deliberately does not — so the loop's own work never reaches this
    // stream, and the document unit's `merge`/`load` exclusion has no sidecar
    // counterpart to state.
    _source = annotations.changes.listen((_) {
      if (!_edits.isClosed) _edits.add(null);
    });
    // D11 §9 criterion 17: one container, one writer. From here the store
    // keeps its state, its dirty set and its change stream, and stops writing
    // the file — this unit commits it. Claimed by *existing* rather than by a
    // composition root remembering to say so, which is what makes the rule
    // impossible to half-apply.
    annotations.claimContainer(this);
  }

  @override
  Stream<void> get edits => _edits.stream;

  /// Dirty sections are the sidecar's unpushed work — the same signal
  /// [WebworkAnnotationStore.flush] acts on, read rather than acted on.
  @override
  bool get hasLocalChanges => annotations.hasPendingWrites;

  @override
  Future<List<WebworkSyncConflict>> pull(String remoteHead) async {
    final theirs = await _read();
    final result =
        mergeAnnotations(annotations.state, theirs.content, base: _base);
    annotations.adoptMerged(result.merged);
    head = remoteHead;
    // The container holds `theirs`; the merged state is derived from it, so it
    // is the ancestor the next merge classifies against — and its bytes are
    // what the next encode writes onto.
    _base = theirs.content;
    _currentBytes = theirs.bytes;
    return result.conflicts;
  }

  @override
  Future<List<WebworkSyncConflict>> push() async {
    final conflicts = <WebworkAnnotationConflict>[];

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      // Read before the encode: a mutation made while the commit is in
      // flight is not in these bytes, and has to stay journalled.
      final carried = await annotations.journalledKeys();
      // The sections these bytes carry. A section dirtied while the commit is
      // in flight is not among them and stays dirty for the next cycle.
      final pushed = Set.of(annotations.dirtySections);
      final bytes =
          await container.encode(annotations.state, current: _currentBytes);
      try {
        head = await _commit(bytes);
        await annotations.completeJournalled(carried);
        _base = annotations.state.copy();
        // What we just published is what the next encode writes onto.
        _currentBytes = bytes;
        // What was dirty when the bytes were encoded has landed; anything
        // dirtied since has not.
        annotations.dirtySections.removeAll(pushed);
        return List.unmodifiable(conflicts);
      } on WebworkCasConflictException {
        if (attempt == maxAttempts) {
          throw WebworkCasExhaustedException(
            locator,
            conflicts: List.unmodifiable(conflicts),
            attempts: attempt,
          );
        }
        await _converge(conflicts);
      }
    }
    throw StateError('unreachable: the retry loop always returns or throws');
  }

  /// Commits one attempt, separating "the container moved" from "the commit
  /// never arrived" — the same three-way split
  /// [WebworkDocumentStore] makes, and for the same reasons: only a CAS loss is
  /// worth retrying, a quota refusal is reproducible from the working copy and
  /// so must not be journaled, and a dead transport must carry its changeset
  /// out so the engine can journal it.
  Future<String> _commit(Uint8List bytes) async {
    final changeset = WebworkChangeset.singleFile(bytes);
    try {
      return await storage.commit(
        locator,
        changeset,
        expectedHead: head,
        message: 'webwork: save annotations',
      );
    } on WebworkCasConflictException {
      rethrow;
    } on WebworkRateLimitException {
      rethrow;
    } catch (cause) {
      throw WebworkCommitFailedException(
        locator,
        changeset: changeset,
        baseHead: head,
        // The sidecar carries no save counter — it is one file with no
        // manifest — so the journal records the absence rather than inventing
        // a number that nothing reads back.
        version: 0,
        commitMessage: 'webwork: save annotations',
        cause: cause,
      );
    }
  }

  /// Writes the merge view's decision for one annotation item back into the
  /// store, so a sidecar conflict is resolved the same way a section conflict
  /// is: by editing the working copy and letting the next cycle publish it.
  ///
  /// [chosen] is one of [WebworkAnnotationConflict.ours] /
  /// [WebworkAnnotationConflict.theirs] — or null to accept the deletion. It is
  /// the serialized map rather than a typed annotation because that is what the
  /// conflict record carries (the three kinds share no supertype), and decoding
  /// it here keeps the one place that knows which kind maps to which model in
  /// core rather than in the view.
  ///
  /// Applied through the store's ordinary mutations, never by reaching into
  /// `state`: those are what mark the section dirty and emit the change event,
  /// which is in turn what re-dirties this unit and wakes the loop. A resolution
  /// that bypassed them would be a resolution the remote never hears about.
  Future<void> applyResolution(
    WebworkAnnotationConflict conflict,
    Map<String, Object?>? chosen,
  ) async {
    final sectionId = conflict.sectionId;
    final id = conflict.id;
    final bucket = annotations.annotationsFor(sectionId);

    switch (conflict.kind) {
      case WebworkAnnotationKind.comment:
        final present = bucket.comments.any((c) => c.id == id);
        if (chosen == null) {
          if (present) await annotations.removeComment(sectionId, id);
          return;
        }
        final value = WebworkComment.fromMap(chosen);
        await (present
            ? annotations.updateComment(sectionId, value)
            : annotations.addComment(sectionId, value));
      case WebworkAnnotationKind.todo:
        final present = bucket.todos.any((t) => t.id == id);
        if (chosen == null) {
          if (present) await annotations.removeTodo(sectionId, id);
          return;
        }
        final value = WebworkAnnotatedTodo.fromMap(chosen);
        await (present
            ? annotations.updateTodo(sectionId, value)
            : annotations.addTodo(sectionId, value));
      case WebworkAnnotationKind.appointment:
        final present = bucket.appointments.any((a) => a.id == id);
        if (chosen == null) {
          if (present) await annotations.removeAppointment(sectionId, id);
          return;
        }
        final value = WebworkAppointment.fromMap(chosen);
        await (present
            ? annotations.updateAppointment(sectionId, value)
            : annotations.addAppointment(sectionId, value));
    }
  }

  /// Re-reads the container and folds it in per `(section, kind, id)`.
  Future<void> _converge(List<WebworkAnnotationConflict> conflicts) async {
    // Same head-before-content ordering as the document store's converge, and
    // for the same reason: read the other way round, a save landing between the
    // two calls leaves us holding old content stamped with the new revision.
    final remoteHead = await storage.headOf(locator);
    final theirs = await _read();
    final result =
        mergeAnnotations(annotations.state, theirs.content, base: _base);
    annotations.adoptMerged(result.merged);
    head = remoteHead;
    _base = theirs.content;
    _currentBytes = theirs.bytes;
    conflicts.addAll(result.conflicts);
  }

  /// The container's current content **and bytes**, or an empty collaboration
  /// when nothing is there yet — a folder with no collaboration file is the
  /// ordinary starting state, not an error.
  ///
  /// Both, because the caller needs both: the content is what the merge
  /// classifies against and the bytes are what the next encode writes onto. A
  /// null `bytes` therefore means "there is nothing to write onto", which is
  /// exactly what [WebworkCollaborationContainerCodec.encode] documents.
  Future<({WebworkCollaboration content, Uint8List? bytes})> _read() async {
    try {
      final bytes = await storage.readBytes(locator);
      if (bytes.isEmpty) return (content: WebworkCollaboration(), bytes: null);
      return (content: await container.decode(bytes), bytes: bytes);
    } on WebworkContainerNotFoundException {
      return (content: WebworkCollaboration(), bytes: null);
    }
  }

  @override
  Future<void> dispose() async {
    // Released before the stream teardown, so a store handed back to its own
    // persistence is never one whose unit is still half-alive. Conditional on
    // ownership inside the store: `WebworkSyncController.trackUnit` disposes a
    // unit whose locator is already tracked, and that one never claimed
    // anything.
    annotations.releaseContainer(this);
    unawaited(_source?.cancel());
    _source = null;
    await _edits.close();
  }
}
