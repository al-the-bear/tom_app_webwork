/// The D11 §3 `WebworkAnnotationStore` interface and the read-through,
/// write-behind machinery both backends share.
///
/// Consumers (`WebworkTodoIndex`, `WebworkEventIndex`, the annotation panels)
/// depend **only** on the interface and never learn which backend is active
/// (D2 §4.2). That is not politeness — it is the reason a third backend is a
/// new class plus one selection value rather than an edit to every consumer.
library;

import 'dart:async';

import 'package:meta/meta.dart';

import '../model/annotation.dart';
import 'annotation_journal.dart';
import '../model/appointment.dart';
import '../model/collaboration.dart';
import '../model/comment.dart';
import '../storage/backoff_policy.dart';
import '../storage/storage.dart' show WebworkRateLimitKind;

/// The store contract (D11 §3).
///
/// Two additions to the spec's listing, both recorded as amendments in D11 §3:
/// [loadSection], which lets a backend defer per-section detail that a bulk
/// [load] cannot cheaply fetch (the GitHub backend's comment threads are one
/// request per section — eagerly fetching them would make opening a folder
/// with 300 annotated sections cost 300 requests), and [dispose], because a
/// store owns a broadcast [changes] controller and, for the GitHub backend, an
/// HTTP client; neither closes itself.
abstract interface class WebworkAnnotationStore {
  /// The folder / repo scope this store serves.
  WebworkAnnotationScope get scope;

  /// Load (or lazily open) all buckets. Idempotent.
  Future<void> load();

  /// Ensure everything anchored on [sectionId] is present in memory.
  ///
  /// Idempotent, and implies [load]. A backend whose [load] is already
  /// complete implements this as a no-op.
  Future<void> loadSection(String sectionId);

  /// Live snapshot for one section (empty bucket if none). Read-through.
  WebworkSectionAnnotations annotationsFor(String sectionId);

  /// All buckets (for the aggregators). Read-through.
  Iterable<MapEntry<String, WebworkSectionAnnotations>> allSections();

  /// Every section this store knows of, whether or not its annotations have
  /// been fetched yet.
  ///
  /// Deliberately a different question from [allSections], which reports what
  /// is *in memory*. A backend may know a section exists long before it knows
  /// what is on it: the Issues backend learns the whole folder from one
  /// label query but fetches each native comment thread on demand (§6), so a
  /// section whose only annotations are comments is known and absent from
  /// [allSections] at the same time.
  ///
  /// Aggregators want [allSections] — listing a section with nothing to show is
  /// worse than not listing it. The one caller that must not miss a section is
  /// the §5 migration, because the source is retired straight afterwards and a
  /// section it skipped is a section whose annotations are gone.
  Iterable<String> knownSections();

  Future<void> addComment(String sectionId, WebworkComment c);
  Future<void> updateComment(String sectionId, WebworkComment c);
  Future<void> removeComment(String sectionId, String commentId);

  Future<void> addTodo(String sectionId, WebworkAnnotatedTodo t);
  Future<void> updateTodo(String sectionId, WebworkAnnotatedTodo t);
  Future<void> removeTodo(String sectionId, String todoId);

  Future<void> addAppointment(String sectionId, WebworkAppointment a);
  Future<void> updateAppointment(String sectionId, WebworkAppointment a);
  Future<void> removeAppointment(String sectionId, String appointmentId);

  /// Change notification for incremental index/UI rebuild (D2 §8.2 pattern).
  Stream<WebworkAnnotationChange> get changes;

  /// Persist pending mutations to the backend (D11 §7).
  Future<void> flush();

  /// Sections whose last write reached the offline journal instead of the
  /// backend, by section id, with the transport failure that sent it there.
  ///
  /// On the interface rather than on the one backend that populates it, because
  /// D11 §7.3 deliberately lets [flush] **succeed** once a write is journalled —
  /// the work is durable, it simply has not been delivered. That leaves the
  /// status line as the only place a user can find out, and a status line that
  /// had to name a concrete backend class to ask would violate D2 §4.2 and
  /// break the moment a third backend arrived. Empty for backends that write
  /// locally and therefore have no "never landed" failure mode.
  Map<String, Object> get offlineFailures;

  /// Try again to deliver what [offlineFailures] reports — §7.3's "on
  /// reconnect they replay".
  ///
  /// On the interface for the same reason [offlineFailures] is: the status
  /// line is where an undelivered write is reported, so the status line is
  /// where a user reaches to retry, and it may not name a backend class to do
  /// it. A backend that never journals implements this as a no-op.
  ///
  /// Succeeds while still offline. The queue is durable and the entries stay
  /// pending, so a failed retry is not an error — it is the same answer as
  /// before, and raising would push the user to retry the retry.
  Future<void> retryUndelivered();

  /// The rate limit this store is waiting out, or null when it is not waiting.
  ///
  /// A refusal that says "slower" is not a delivery failure, and §7.3's
  /// undelivered count used to present it as one — the same words as a dead
  /// network, with a "retry" that met the same refusal a minute later. While a
  /// pause is in force the store sends nothing on its own: its writes go to
  /// the journal, and the D28 loop delivers them once [WebworkAnnotationPause
  /// .until] has passed. [retryUndelivered] — a user asking — asks through a
  /// throttle and not through a quota or a block, the line the D28 §8 "Sync
  /// now" draws.
  ///
  /// Null once the instant has passed, so a reader never shows a wait that is
  /// over. Always null for a backend that writes locally.
  WebworkAnnotationPause? get pause;

  /// How long to wait after a rate limit that stated no instant — the D3 §1.2
  /// `sync` group's backoff, which the loop hands to every backend it drives.
  /// A no-op for a backend that meets no rate limits.
  void adoptBackoff(WebworkBackoffPolicy policy);

  /// Retire this store as the folder's annotation source (D11 §5).
  ///
  /// The second half of a backend migration, and deliberately a separate act
  /// from the copy: §5 requires the report to be read *before* anything is
  /// retired, so the copy cannot perform it.
  ///
  /// The contract is one sentence, and every backend answers it its own way:
  /// **make the durable state undiscoverable as this folder's annotation
  /// source, without destroying it.** A folder that is retired must look, to
  /// §4.1 discovery and to a freshly constructed store, exactly like a folder
  /// that never had annotations — while the content itself survives somewhere
  /// a human can still reach (a `.history/collaboration/` snapshot; an issue
  /// thread that keeps its prose and its comments).
  ///
  /// Destroying is not an option: a migration that deleted the source would
  /// make the report unverifiable in the one direction that matters, and a
  /// mis-targeted migration unrecoverable.
  ///
  /// After this the store is **spent** — it holds no buckets and must not be
  /// written to again. The caller disposes it.
  Future<void> retire();

  /// Release the change stream and any transport the store holds.
  Future<void> dispose();
}

/// Raised when a mutation contradicts the store's in-memory state.
///
/// Deliberately not silently absorbed: [WebworkAnnotationStore.addComment] with
/// an id that already exists means two annotations were minted with one UUID,
/// and an `update` for an id that is gone means state was lost between the read
/// and the write. Both are bugs in the caller, and a store that quietly
/// upserted would turn them into a data-loss report weeks later.
class WebworkAnnotationStateError extends StateError {
  WebworkAnnotationStateError(super.message);
}

/// The in-memory half of every backend: state, change events, dirty tracking.
///
/// Subclasses supply only the transport — [loadAll] and [persist]. Everything
/// the nine mutations have in common (validate, apply, mark dirty, emit) lives
/// here once, so the sidecar and the GitHub backend cannot drift on, say,
/// whether a removal prunes an emptied bucket.
abstract base class WebworkAnnotationStoreBase
    implements WebworkAnnotationStore {
  /// The read-through state. Subclasses populate it in [loadAll] and read it
  /// in [persist]; they never hand it out — [annotationsFor] returns an
  /// unmodifiable view so a consumer cannot mutate past the change event.
  final WebworkCollaboration state = WebworkCollaboration();

  /// **Synchronous, as D2 §8.2's document stream is.**
  ///
  /// A shell rebuilds in the turn a write lands in, so a relay that cost a
  /// microtask paints `clean` over a sidecar that is already dirty — the D28
  /// §8 indicator and the separate D11 §7.3 one could disagree for a frame
  /// about whether the user's work has left the machine, which is the single
  /// question that surface exists to answer.
  ///
  /// Safe because every subscriber was audited rather than assumed, and each
  /// does one of exactly two things.
  /// `WebworkCollaborationSyncUnit` publishes on its own already-synchronous
  /// edits controller, which reaches `WebworkSyncEngine` — that flips two
  /// flags and publishes a status on an **async** controller, so the chain
  /// ends there. The three `WebworkAnnotationController` subscriptions call
  /// `notifyListeners`, whose own listeners either defer to a post-frame
  /// callback or re-mirror the open set, which an annotation write does not
  /// change. **Nothing re-enters a store mutation**, which is the property a
  /// synchronous broadcast needs. A listener here runs *inside* somebody's
  /// write — and cannot interleave with it, because every mutator awaits
  /// `loadSection` before emitting, so a write started from a listener is
  /// deferred and lands as its own mutation. That await is load-bearing: a
  /// synchronous mutator would make re-entrancy reachable for the first
  /// time.
  final StreamController<WebworkAnnotationChange> _changes =
      StreamController<WebworkAnnotationChange>.broadcast(sync: true);

  /// Sections mutated since the last successful [flush].
  final Set<String> dirtySections = {};

  /// See [WebworkAnnotationStore.offlineFailures]. Stays empty unless a
  /// subclass journals; a subclass that does records here and clears the entry
  /// when the replay lands.
  @override
  final Map<String, Object> offlineFailures = {};

  /// Where a mutation is kept while a sync unit owns the container and has
  /// not yet pushed it (D11 §7.4), or null for a store that keeps none.
  ///
  /// A store that persists its own container needs no queue: `flush` has
  /// written the file by the time it returns. While a unit owns the container
  /// the store writes nothing, and a mutation is in memory until the unit's
  /// next push. This is the durable copy for that interval. It holds
  /// **operations**, as the §7.3 queue does and for its reason: replayed, an
  /// operation goes through what somebody else wrote meanwhile and not over
  /// it.
  ///
  /// Not the §7.3 queue of the Issues backend, which is that store's own and
  /// holds requests that never landed.
  final WebworkAnnotationJournal? pendingJournal;

  WebworkAnnotationStoreBase({this.pendingJournal});

  /// The state as [loadAll] read it, when [load] then replayed mutations
  /// onto it; null when nothing was replayed.
  ///
  /// The ancestor the unit's first merge classifies against. Without it a
  /// replayed removal has no ancestor that held the item, and the merge reads
  /// the container's copy as somebody else's addition and puts it back.
  WebworkCollaboration? _replayBase;

  /// Hands over [_replayBase], once.
  @internal
  WebworkCollaboration? takeReplayBase() {
    final base = _replayBase;
    _replayBase = null;
    return base;
  }

  bool _loaded = false;

  /// Whether [load] has completed.
  bool get isLoaded => _loaded;

  /// Whether anything is waiting for [flush].
  bool get hasPendingWrites => dirtySections.isNotEmpty;

  /// Whether a D28 sync unit owns this store's container (D11 §9 criterion 17).
  ///
  /// A folder's collaboration file has exactly **one** writer: a medium-backed
  /// store that persists it, or the sync unit that commits it. Never both —
  /// two writers keep two independent merge ancestors, so each would classify
  /// the other's writes against a stale base, and the history question is a
  /// detail beside that.
  ///
  /// Owned by the *unit's existence* rather than by a composition root's
  /// branch: `WebworkCollaborationSyncUnit` claims the store in its
  /// constructor and releases it on dispose. A root that forgot a branch would
  /// produce the two-writer state silently; a rule tied to the object cannot
  /// be forgotten, and `trackUnit` disposing a redundant unit releases it
  /// again for free.
  @visibleForTesting
  bool get containerIsSynced => _syncOwner != null;

  Object? _syncOwner;

  /// Claims this store's container for [owner] — the D28 unit that will commit
  /// it. Called by [WebworkCollaborationSyncUnit]'s constructor.
  ///
  /// A second claim by a *different* owner is a bug loud enough to raise: it
  /// means two units address one container, which is the two-writer state one
  /// level up from the one this flag prevents.
  @internal
  void claimContainer(Object owner) {
    final held = _syncOwner;
    if (held != null && !identical(held, owner)) {
      throw StateError(
        'A second sync unit claimed ${scope.folder}\'s collaboration '
        'container. One container has one writer (D11 §9 criterion 17).',
      );
    }
    _syncOwner = owner;
  }

  /// Releases the claim, if [owner] holds it.
  ///
  /// Conditional because `WebworkSyncController.trackUnit` **disposes** a unit
  /// whose locator is already tracked: an unconditional release there would
  /// hand the container back to the store while the tracked unit was still
  /// committing it.
  @internal
  void releaseContainer(Object owner) {
    if (identical(_syncOwner, owner)) _syncOwner = null;
  }

  /// Fetch every bucket into [state]. Called once, by [load].
  ///
  /// **A transport hook, not an entry point.** It is `@protected` because a
  /// caller reaching it directly gets a store that is fully populated and not
  /// marked loaded, so the very next mutation walks the whole scope again —
  /// and the walk is the expensive thing this class exists to do once
  /// (§6.1.1: two paginated walks, one of them a search). That is not a
  /// hypothetical: the first run of the woneprpb20 scale suite primed its
  /// store this way and reported a cold store and a warm store costing the
  /// same. The measurement was telling the truth about a setup that was
  /// wrong, and a performance claim a caller cannot reproduce is worse than
  /// no claim.
  ///
  /// [load] is the one way to load a whole scope.
  @protected
  Future<void> loadAll();

  /// Write the buckets named by [sections] through to the backend.
  ///
  /// A section in [sections] with no bucket in [state] was emptied and must be
  /// cleared remotely. Throwing leaves the sections dirty, which is what makes
  /// a failed flush retryable.
  ///
  /// `@protected` on the same rule as [loadAll]: [flush] is the entry, and it
  /// owns the bookkeeping — the §9 container claim, the dirty set, and the
  /// clearing of it only for what was actually written. A caller reaching
  /// here writes the sections and leaves them dirty for ever.
  @protected
  Future<void> persist(Set<String> sections);

  /// Make the durable state undiscoverable as this folder's annotation source,
  /// **without destroying it** — see [WebworkAnnotationStore.retire].
  ///
  /// Abstract rather than a no-op default. A default here would be inherited
  /// silently by the next backend somebody adds, and the failure mode of an
  /// inherited "retirement" that retires nothing is a folder that still
  /// answers §4.1 discovery after a migration — two live sources, which §5
  /// exists to forbid. Every backend states its answer, including the answer
  /// "nothing, I have no durable source".
  ///
  /// `@protected` on the same rule as [loadAll]: [retire] is the entry.
  @protected
  Future<void> retireSource();

  @override
  Stream<WebworkAnnotationChange> get changes => _changes.stream;

  /// The walk currently in flight, so concurrent callers share one.
  Future<void>? _loading;

  @override
  Future<void> load() {
    if (_loaded) return Future<void>.value();
    // Shared rather than re-entered. `_loaded` is set *after* the walk, so two
    // callers arriving while it is in flight both saw false and both walked —
    // measured at three concurrent `load()`s costing three whole scopes. It is
    // reachable without anyone writing concurrent code: every mutator goes
    // through `loadSection`, which implies this, so two writes issued in one
    // turn without awaiting the first are two walks.
    //
    // Cleared on completion either way: a walk that threw must be retryable,
    // and leaving a failed future here would make the failure permanent.
    return _loading ??= loadAll().then((_) => _replayPending()).then((_) {
      _loaded = true;
      _loading = null;
    }, onError: (Object error, StackTrace stack) {
      _loading = null;
      Error.throwWithStackTrace(error, stack);
    });
  }

  @override
  Future<void> loadSection(String sectionId) => load();

  @override
  WebworkSectionAnnotations annotationsFor(String sectionId) =>
      (state.sections[sectionId] ?? WebworkSectionAnnotations()).readOnly;

  @override
  Iterable<MapEntry<String, WebworkSectionAnnotations>> allSections() =>
      state.sections.entries.map((e) => MapEntry(e.key, e.value.readOnly));

  /// The loaded buckets — correct for every backend that loads a folder in one
  /// act, which is all of them except the Issues one.
  @override
  Iterable<String> knownSections() => state.sections.keys;

  @override
  Future<void> addComment(String sectionId, WebworkComment c) async {
    await loadSection(sectionId);
    final list = state.bucketFor(sectionId).comments;
    _requireAbsent(list.map((e) => e.id), c.id, 'comment', sectionId);
    list.add(c);
    final journalled = _journalledOrNot(_touched(sectionId, WebworkAnnotationKind.comment,
        WebworkAnnotationChangeKind.added, c.id));
    if (journalled != null) await journalled;
  }

  @override
  Future<void> updateComment(String sectionId, WebworkComment c) async {
    await loadSection(sectionId);
    final list = state.bucketFor(sectionId).comments;
    list[_requireIndex(list.map((e) => e.id), c.id, 'comment', sectionId)] = c;
    final journalled = _journalledOrNot(_touched(sectionId, WebworkAnnotationKind.comment,
        WebworkAnnotationChangeKind.updated, c.id));
    if (journalled != null) await journalled;
  }

  @override
  Future<void> removeComment(String sectionId, String commentId) async {
    await loadSection(sectionId);
    final list = state.bucketFor(sectionId).comments;
    list.removeAt(
        _requireIndex(list.map((e) => e.id), commentId, 'comment', sectionId));
    final journalled = _journalledOrNot(_touched(sectionId, WebworkAnnotationKind.comment,
        WebworkAnnotationChangeKind.removed, commentId));
    if (journalled != null) await journalled;
  }

  @override
  Future<void> addTodo(String sectionId, WebworkAnnotatedTodo t) async {
    await loadSection(sectionId);
    final list = state.bucketFor(sectionId).todos;
    _requireAbsent(list.map((e) => e.id), t.id, 'todo', sectionId);
    list.add(t);
    final journalled = _journalledOrNot(_touched(sectionId, WebworkAnnotationKind.todo,
        WebworkAnnotationChangeKind.added, t.id));
    if (journalled != null) await journalled;
  }

  @override
  Future<void> updateTodo(String sectionId, WebworkAnnotatedTodo t) async {
    await loadSection(sectionId);
    final list = state.bucketFor(sectionId).todos;
    list[_requireIndex(list.map((e) => e.id), t.id, 'todo', sectionId)] = t;
    final journalled = _journalledOrNot(_touched(sectionId, WebworkAnnotationKind.todo,
        WebworkAnnotationChangeKind.updated, t.id));
    if (journalled != null) await journalled;
  }

  @override
  Future<void> removeTodo(String sectionId, String todoId) async {
    await loadSection(sectionId);
    final list = state.bucketFor(sectionId).todos;
    list.removeAt(
        _requireIndex(list.map((e) => e.id), todoId, 'todo', sectionId));
    final journalled = _journalledOrNot(_touched(sectionId, WebworkAnnotationKind.todo,
        WebworkAnnotationChangeKind.removed, todoId));
    if (journalled != null) await journalled;
  }

  @override
  Future<void> addAppointment(String sectionId, WebworkAppointment a) async {
    await loadSection(sectionId);
    final list = state.bucketFor(sectionId).appointments;
    _requireAbsent(list.map((e) => e.id), a.id, 'appointment', sectionId);
    list.add(a);
    final journalled = _journalledOrNot(_touched(sectionId, WebworkAnnotationKind.appointment,
        WebworkAnnotationChangeKind.added, a.id));
    if (journalled != null) await journalled;
  }

  @override
  Future<void> updateAppointment(String sectionId, WebworkAppointment a) async {
    await loadSection(sectionId);
    final list = state.bucketFor(sectionId).appointments;
    list[_requireIndex(list.map((e) => e.id), a.id, 'appointment', sectionId)] =
        a;
    final journalled = _journalledOrNot(_touched(sectionId, WebworkAnnotationKind.appointment,
        WebworkAnnotationChangeKind.updated, a.id));
    if (journalled != null) await journalled;
  }

  @override
  Future<void> removeAppointment(String sectionId, String appointmentId) async {
    await loadSection(sectionId);
    final list = state.bucketFor(sectionId).appointments;
    list.removeAt(_requireIndex(
        list.map((e) => e.id), appointmentId, 'appointment', sectionId));
    final journalled = _journalledOrNot(_touched(sectionId, WebworkAnnotationKind.appointment,
        WebworkAnnotationChangeKind.removed, appointmentId));
    if (journalled != null) await journalled;
  }

  /// The flush in flight, so a second caller waits for it rather than
  /// writing beside it.
  Future<void>? _flushing;

  /// **Serialised, not shared** — the opposite of [load]'s fix (woneprpc71),
  /// and for a reason that is the same measurement read the other way. Two
  /// callers arriving while a flush was in flight both snapshotted the same
  /// dirty set and both called [persist] on it: for the sidecar a wasted
  /// re-encode, for the Issues backend two concurrent reconciles of one issue
  /// sharing one in-memory ancestor, whose cheapest bad outcome is a
  /// duplicated comment. Sharing the first future would be wrong in the other
  /// direction: a second flush is not asking for the same work, since a
  /// section may have been dirtied after the first one snapshotted, and a
  /// waiter that took the first result would silently drop it — the loss §7.3
  /// forbids. So a waiter waits for the flush in flight and then flushes what
  /// is dirty *then*: nothing is written twice, nothing is dropped.
  ///
  /// A waiter behind a flush that **failed** tries at once. The failure left
  /// its sections dirty (that is what makes a failed flush retryable), so the
  /// waiter inherits them; and a caller asking for a write deserves its own
  /// verdict rather than the earlier caller's — if the backend is still down,
  /// the waiter's own attempt says so to the waiter.
  @override
  Future<void> flush() {
    final previous = _flushing;
    final mine = _flushAfter(previous);
    _flushing = mine;
    return mine.whenComplete(() {
      if (identical(_flushing, mine)) _flushing = null;
    });
  }

  Future<void> _flushAfter(Future<void>? previous) async {
    if (previous != null) {
      try {
        await previous;
      } catch (_) {
        // Reported to its own caller; this caller gets its own answer.
      }
    }
    await _flushOnce();
  }

  Future<void> _flushOnce() async {
    // The unit owns the container while one exists (§9 criterion 17), so this
    // writes nothing and — just as important — clears nothing: the work stays
    // in `dirtySections`, which is what `hasLocalChanges` reads and what the
    // unit's push clears once the bytes have actually landed. Returning early
    // rather than refusing, because every caller of `flush` is right to call
    // it; what changes is who performs the write, not whether one is wanted.
    if (containerIsSynced) return;
    if (dirtySections.isEmpty) return;
    final pending = Set.of(dirtySections);
    final replayed = await journalledKeys();
    await persist(pending);
    dirtySections.removeAll(pending);
    // What was replayed at load is in the file now.
    await completeJournalled(replayed);
  }

  /// The keys [pendingJournal] holds now: what a push that is about to
  /// encode the state will carry.
  Future<List<String>> journalledKeys() async => [
        for (final entry in await pendingJournal?.pending() ?? const [])
          entry.key,
      ];

  /// Drops [keys] from [pendingJournal]: the bytes that carried them have
  /// landed. A mutation made after [journalledKeys] was read has a later key
  /// and stays.
  Future<void> completeJournalled(Iterable<String> keys) async {
    final journal = pendingJournal;
    if (journal == null) return;
    for (final key in keys) {
      await journal.complete(key);
    }
  }

  /// Keeps [change] where it outlives the process, while a unit owns the
  /// container.
  ///
  /// Awaited only when there is something to append. A mutator that yielded
  /// after its emit for nothing would let a write a listener started land
  /// before the mutator returned, which is not what WONEPRPC118-7 pins.
  Future<void>? _journalledOrNot(WebworkAnnotationChange change) {
    final journal = pendingJournal;
    if (journal == null || !containerIsSynced) return null;
    return _journalled(journal, change);
  }

  Future<void> _journalled(
    WebworkAnnotationJournal journal,
    WebworkAnnotationChange change,
  ) async {
    await journal.append(
      sectionId: change.sectionId,
      kind: change.kind,
      change: change.change,
      id: change.id,
      payload: change.change == WebworkAnnotationChangeKind.removed
          ? null
          : payloadOf(change),
    );
  }

  /// Applies what [pendingJournal] holds onto the state [loadAll] read, and
  /// marks those sections as waiting for a write.
  ///
  /// The entries are left in the journal. They are completed when the state
  /// that carries them has been written: by the unit's push, or by [flush]
  /// for a store that writes its own container.
  Future<void> _replayPending() async {
    final entries = await pendingJournal?.pending() ?? const [];
    if (entries.isEmpty) return;
    _replayBase = state.copy();
    for (final entry in entries) {
      applyJournalEntry(entry);
      dirtySections.add(entry.sectionId);
    }
  }

  /// The annotation [change] names, as it is stored, or null when the state
  /// no longer holds it.
  Map<String, Object?>? payloadOf(WebworkAnnotationChange change) {
    final bucket = state.sections[change.sectionId];
    if (bucket == null) return null;
    return switch (change.kind) {
      WebworkAnnotationKind.comment => bucket.comments
          .where((c) => c.id == change.id)
          .map((c) => c.toMap())
          .firstOrNull,
      WebworkAnnotationKind.todo => bucket.todos
          .where((t) => t.id == change.id)
          .map((t) => t.toMap())
          .firstOrNull,
      WebworkAnnotationKind.appointment => bucket.appointments
          .where((a) => a.id == change.id)
          .map((a) => a.toMap())
          .firstOrNull,
    };
  }

  /// Applies one journal entry into memory.
  ///
  /// Upserting rather than validating, unlike the mutation API: a replay is
  /// not a caller, and an entry whose target a load already restored must be
  /// idempotent rather than an error.
  void applyJournalEntry(WebworkAnnotationJournalEntry entry) {
    final bucket = state.bucketFor(entry.sectionId);
    final payload = entry.payload;
    switch (entry.kind) {
      case WebworkAnnotationKind.comment:
        bucket.comments.removeWhere((c) => c.id == entry.id);
        if (payload != null) bucket.comments.add(WebworkComment.fromMap(payload));
      case WebworkAnnotationKind.todo:
        bucket.todos.removeWhere((t) => t.id == entry.id);
        if (payload != null) {
          bucket.todos.add(WebworkAnnotatedTodo.fromMap(payload));
        }
      case WebworkAnnotationKind.appointment:
        bucket.appointments.removeWhere((a) => a.id == entry.id);
        if (payload != null) {
          bucket.appointments.add(WebworkAppointment.fromMap(payload));
        }
    }
    state.pruneEmpty();
  }

  /// Nothing to redeliver: a backend that writes locally cannot be offline.
  ///
  /// Concrete rather than abstract because two of the three backends are in
  /// exactly this position, and a base that forced each to write an empty
  /// method would be asking them to repeat a fact the interface already states.
  @override
  Future<void> retryUndelivered() async {}

  /// Never waiting: a backend that writes locally meets no rate limit.
  @override
  WebworkAnnotationPause? get pause => null;

  @override
  void adoptBackoff(WebworkBackoffPolicy policy) {}

  @override
  Future<void> retire() async {
    await retireSource();
    // Dropping the in-memory state here, once, rather than in each backend: a
    // retired store that still held its buckets would resurrect them the next
    // time anything called [flush], and "anything" includes the panel's
    // flush-on-every-mutation. Clearing the dirty set is the same guard from
    // the other side — a pending write must not outlive the source it was
    // written against.
    state.sections.clear();
    dirtySections.clear();
    // And what was journalled was written against the source that is gone.
    await pendingJournal?.clear();
  }

  @override
  Future<void> dispose() async {
    await _changes.close();
  }

  /// Replaces [sectionId]'s bucket wholesale — how a backend applies a merge
  /// result or a remote refresh without emitting nine change events.
  ///
  /// Does **not** mark the section dirty: the caller is reconciling *from* the
  /// backend, so writing the result straight back would be a no-op round trip
  /// that can only lose a concurrent edit.
  void adoptBucket(String sectionId, WebworkSectionAnnotations bucket) {
    if (bucket.isEmpty) {
      state.sections.remove(sectionId);
    } else {
      state.sections[sectionId] = bucket;
    }
  }

  /// Replaces **every** bucket — how a backend adopts the result of a whole-
  /// store merge (D11 §7.2), as the D28 §9 sidecar sync unit does on each pull.
  ///
  /// Distinct from [adoptBucket] because the two answer different questions: a
  /// bucket adoption reconciles one section and leaves the rest alone, while a
  /// merge result *is* the new state and a section absent from it was deleted
  /// on the winning side. Adopting a merge one bucket at a time would therefore
  /// resurrect exactly the sections the merge removed.
  ///
  /// Like [adoptBucket] it does **not** mark anything dirty: the caller is
  /// reconciling *from* the backend.
  void adoptMerged(WebworkCollaboration merged) {
    state.sections
      ..clear()
      ..addAll(merged.sections);
  }

  /// Called synchronously after a mutation has been applied to [state] and
  /// **before** the corresponding [changes] event is emitted. No-op by
  /// default.
  ///
  /// A backend that needs to record a mutation at the moment it happens hooks
  /// here rather than subscribing to [changes], and the reason is **ordering
  /// and shape**, not timing: [changes] is synchronous too, so both now see
  /// the event before the state can move on. What this gives that a
  /// subscription does not is that it runs before *any* external listener —
  /// so the GitHub backend's offline journal has recorded the mutation before
  /// a sync unit or the shell reacts to it — and that a subclass overrides a
  /// method instead of opening a subscription to its own stream in its
  /// constructor and remembering to cancel it.
  ///
  /// The ordering is therefore load-bearing rather than incidental, which is
  /// why [_touched] states it at the call site.
  void onMutation(WebworkAnnotationChange change) {}

  WebworkAnnotationChange _touched(String sectionId, WebworkAnnotationKind kind,
      WebworkAnnotationChangeKind change, String id) {
    state.pruneEmpty();
    dirtySections.add(sectionId);
    final event = WebworkAnnotationChange(
      sectionId: sectionId,
      kind: kind,
      change: change,
      id: id,
    );
    // The backend's hook first, then the public stream — and the order is
    // observable now that [changes] is synchronous. A backend must have
    // recorded the mutation before a listener can act on it, because a
    // listener may read the store and a half-recorded write is a worse answer
    // than a late one.
    onMutation(event);
    // A listener here runs *inside* this write, and cannot interleave with it:
    // every mutator awaits `loadSection` before reaching this point, so a
    // write started from a listener is necessarily deferred and lands as its
    // own mutation once this one has finished emitting. That await is what
    // makes a synchronous broadcast safe, and it is the property to preserve
    // if a synchronous mutator is ever added — one would make re-entrancy
    // reachable for the first time.
    if (!_changes.isClosed) _changes.add(event);
    return event;
  }

  void _requireAbsent(
      Iterable<String> ids, String id, String kind, String sectionId) {
    if (ids.contains(id)) {
      throw WebworkAnnotationStateError(
          'A $kind with id "$id" is already anchored on section "$sectionId"');
    }
  }

  int _requireIndex(
      Iterable<String> ids, String id, String kind, String sectionId) {
    final index = ids.toList().indexOf(id);
    if (index < 0) {
      throw WebworkAnnotationStateError(
          'No $kind with id "$id" is anchored on section "$sectionId"');
    }
    return index;
  }
}

/// A rate limit an annotation store is waiting out (D11 §7.3).
///
/// The kind travels with the instant for the reason it does on the D28 §8 line:
/// a quota reset is a time the backend stated, while a throttle's and a
/// block's are chosen here, and the three are said differently.
final class WebworkAnnotationPause {
  const WebworkAnnotationPause({required this.kind, required this.until});

  final WebworkRateLimitKind kind;

  /// When the store will send again on its own.
  final DateTime until;

  @override
  bool operator ==(Object other) =>
      other is WebworkAnnotationPause &&
      other.kind == kind &&
      other.until == until;

  @override
  int get hashCode => Object.hash(kind, until);

  @override
  String toString() => 'WebworkAnnotationPause(${kind.name} until $until)';
}
