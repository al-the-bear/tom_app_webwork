import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:async';
import 'dart:collection';

import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:meta/meta.dart';

import 'asset.dart';
import 'change_event.dart';
import 'dataset.dart';
import 'errors.dart';
import 'mutation.dart';
import 'new_section_content.dart';
import 'password_exclusion.dart';
import 'preferences.dart';
import 'ref.dart';
import 'ref_resolver.dart';
import 'section.dart';

/// The in-memory Webwork document: a set of sections keyed by UUID plus a
/// root pointer. Both serializations (YAML bundle and KDBX container) target
/// this one model.
///
/// **This class is the one write path (seam S8).** Every D2 §2.3 operation
/// lives here; nothing else in the product writes a section map, a child list
/// or a `content` map. That is not a convention — [WebworkSection] hands its
/// state out deeply unmodifiable and marks its apply-hand `@internal`, and
/// `tool/package_seams.dart` names the two files allowed to use it. The reason
/// is §8.2: every consumer specified as reacting to change (the §5 search
/// index, the §6 TOC, `WebworkEventIndex`, `WebworkTodoIndex`, the D26
/// backlink index, the shell's dirty indicator) is a subscriber to [changes],
/// and a second write path would make each of them wrong in a way that only
/// shows up as a stale view.
///
/// Each operation does four things, always together: it applies, it bumps
/// [WebworkSection.modified] when a section's own state changed, it emits the
/// matching §8.2 event, and it contributes a **per-step inverse** (§7). The
/// inverses go to the innermost open group, or to [recorder] when none is
/// open. The document keeps no undo *stack*: §7 assigns that to
/// `tom_forge_core`'s `ForgeUndoManager`, and holding one here would mean two
/// answers to "what is undoable".
class WebworkDocument {
  /// Current format version of the on-disk representation.
  static const currentFormatVersion = '1.0';

  String formatVersion;

  /// Monotonic save counter; bumped by the stores on every save.
  int version;

  /// The `formatVersion` the container declared when it was an **older
  /// major** this document was migrated from on load (format spec §10), or
  /// null. The document itself is in [currentFormatVersion]; its first save is
  /// the migrating write.
  final String? migratedFrom;

  /// UUID of the root section.
  String rootId;

  final Map<String, WebworkSection> _sections;

  /// All sections of this document, keyed by UUID — **read-only**. The write
  /// paths are [createSection], [attachSection], [detachSection] and
  /// [deleteSection]; the stores' load path is [adoptSection].
  late final Map<String, WebworkSection> sections =
      UnmodifiableMapView(_sections);

  /// Document-scoped preferences (format spec §5.7 / §6.7).
  ///
  /// Read-only from outside: the one write path is [updatePreferences], so
  /// that every change to them is a mutation on the change stream rather than
  /// a side channel (S8).
  WebworkPreferences get preferences => _preferences;
  WebworkPreferences _preferences;

  /// The document's embedded graphics (D21 §3): content-addressed bytes the
  /// `webwork_image` blocks of its sections name. Not a section and not on
  /// the change stream — see [TomAssetStore] for why.
  final TomAssetStore assets = TomAssetStore(types: webworkAssetTypes);

  /// Where completed top-level inverses go — the seam the D2 §7 undo stack
  /// occupies. Null means nobody is recording, which is the right state for a
  /// document being loaded, merged or exported.
  WebworkMutationRecorder? recorder;

  final List<WebworkMutationGroup> _openGroups = [];

  /// §8.4 records of conflicts nobody has resolved yet, keyed by section.
  ///
  /// One record per section: a second unresolved conflict on the same section
  /// supersedes the first, because the live section already holds the newer
  /// auto-chosen winner and the older loser is history in its own right.
  final Map<String, TomConflictRecord<WebworkSection>> _conflicts = {};

  final StreamController<WebworkChangeEvent> _changes =
      StreamController<WebworkChangeEvent>.broadcast(sync: true);

  /// Broadcast change stream (spec_core_model §8.2). Events are emitted after
  /// the mutation is applied, synchronously in mutation order.
  Stream<WebworkChangeEvent> get changes => _changes.stream;

  /// Whether the in-memory document differs from the last loaded/saved state.
  bool get dirty => _dirty;
  bool _dirty = false;

  /// What the container this document was read from records about itself:
  /// the sections a plaintext save had to leave out (P7).
  ///
  /// A fact about the **container**, read once at load. Stripping removes the
  /// sections and every reference to them, so the document is consistent and
  /// looks complete; this list is the only place it says that it is not.
  /// Empty for a document that was not read from a container, and for a KDBX
  /// one, which strips nothing.
  final List<String> storedWarnings;

  /// The parts of the container this document was read from that could not
  /// be loaded (D33 §2.5) — absent from [sections], left untouched on disk by
  /// a save back into the same container. Empty for a document that loaded
  /// whole.
  List<WebworkPartLoadError> get partLoadErrors =>
      List.unmodifiable(_partLoadErrors);
  final List<WebworkPartLoadError> _partLoadErrors = [];

  /// Records that a store could not load one part. Load-time only: the stores
  /// call it while building the document, before [markClean]. `@internal`
  /// and confined to the stores by the seam audit (S8).
  @internal
  void adoptPartLoadError(WebworkPartLoadError error) =>
      _partLoadErrors.add(error);

  WebworkDocument({
    required this.rootId,
    Map<String, WebworkSection>? sections,
    WebworkPreferences preferences = WebworkPreferences.empty,
    this.formatVersion = currentFormatVersion,
    this.version = 0,
    List<String> storedWarnings = const [],
    this.migratedFrom,
  })  : storedWarnings = List.unmodifiable(storedWarnings),
        _sections = sections ?? {},
        _preferences = preferences {
    for (final section in _sections.values) {
      section.applyOwner(this);
    }
  }

  /// A document **built** from [sections] — construction, not a write.
  ///
  /// The path a new document, a scratch document and a test fixture take. A
  /// document under construction has no subscriber, no recorder and no
  /// stored state to differ from, so there is nothing for an event, an
  /// inverse or the dirty flag to report; it is the one place sections enter a
  /// document without the mutation API, and the reason [adoptSection] can be
  /// confined to the stores. Once constructed, every change goes through the
  /// §2.3 operations.
  ///
  /// Two sections with one id are an [ArgumentError].
  factory WebworkDocument.of({
    required String rootId,
    required Iterable<WebworkSection> sections,
    WebworkPreferences preferences = WebworkPreferences.empty,
  }) {
    final byId = <String, WebworkSection>{};
    for (final section in sections) {
      if (byId.containsKey(section.id)) {
        throw ArgumentError.value(
            section.id, 'sections', 'Two sections share this id');
      }
      byId[section.id] = section;
    }
    return WebworkDocument(
        rootId: rootId, sections: byId, preferences: preferences);
  }

  WebworkSection get root =>
      _sections[rootId] ??
      (throw StateError('Root section $rootId is missing from the document'));

  /// Records that the in-memory state now matches what is stored. Called by
  /// the stores after a load and after a successful save.
  void markClean() {
    _dirty = false;
    _unsavedSections.clear();
    _saveCount++;
  }

  /// The document is back at the content last brought level with what is
  /// stored — an undo or redo returned to it ([WebworkUndoStack]) — so it is
  /// clean again, as Forge's history contract measures dirty: against the
  /// saved state, not against "something was edited since".
  ///
  /// Not a save: [saveCount] is unchanged, since nothing was written.
  void markAtStoredState() {
    _dirty = false;
    _unsavedSections.clear();
  }

  /// The sections a user or an undo has changed since the document was last
  /// brought level with what is stored — the list D4 §4.5's close prompt
  /// names.
  ///
  /// [dirty] is document-scoped and says only *that* something changed; this
  /// says *where*. It is collected from the §8.2 events this document emits,
  /// so every write path feeds it without knowing it exists, and it is reset
  /// by [markClean] exactly when [dirty] is. `load` and `merge` events are
  /// not user work and are not counted. A preferences change is not a
  /// section, so a document dirty only in its preferences has an empty list.
  ///
  /// Ids, not sections: a removed section is part of the unsaved work and
  /// is no longer in [sections] to be named.
  Set<String> get unsavedSectionIds => Set.unmodifiable(_unsavedSections);
  final Set<String> _unsavedSections = {};

  /// How many times this document has been brought level with what is stored.
  ///
  /// A history entry notes the count when it is applied, so "applied since the
  /// last save" is a comparison of two numbers and needs nobody to tell the
  /// history that a save happened. Every save path ends in [markClean], which
  /// is why the count is kept here and not by a caller of one of them.
  int get saveCount => _saveCount;
  int _saveCount = 0;

  /// Every event this document has emitted — what [runProvisionalGroup] reads
  /// to tell whether anything else wrote while it waited.
  int _writes = 0;

  // ── §7 grouping ─────────────────────────────────────────────────────────

  /// Opens a composite group; every inverse produced until the matching
  /// [endGroup] becomes a step of it. Groups nest.
  ///
  /// For a group that opens and closes inside one synchronous call. One that
  /// spans an `await` is [runGroupAsync]'s, which keeps other actors' writes
  /// out.
  WebworkMutationGroup beginGroup(String label) {
    final group = WebworkMutationGroup(label);
    _openGroups.add(group);
    return group;
  }

  /// Closes the innermost group and hands it to its parent, or to [recorder]
  /// when it was the outermost. An empty group is dropped: an undo entry that
  /// undoes nothing is worse than no entry, because the user spends a keypress
  /// discovering it.
  WebworkMutationGroup endGroup() {
    if (_openGroups.isEmpty) {
      throw StateError('endGroup() with no group open');
    }
    final group = _openGroups.removeLast();
    if (group.isNotEmpty) _record(group);
    return group;
  }

  /// Runs [body] as one group (§7), rolling it back **newest-first** and
  /// recording nothing if it throws.
  ///
  /// This is the D32 §3.1 script-run and D35 §3 agent-run contract: a run that
  /// fails, times out or is cancelled leaves the document exactly as it found
  /// it and pushes no undo entry. The rollback is a reverse replay of the
  /// inverses rather than a restored snapshot, because a snapshot per step
  /// would not survive the sequences those runs produce.
  ///
  /// "Exactly as it found it" includes [dirty] and [unsavedSectionIds]: the
  /// rollback is itself a run of mutations, each of which dirties, so a
  /// refused `createSection` on a clean document would otherwise leave it
  /// looking edited. A synchronous group can restore both because nothing
  /// else wrote while it was open; [runGroupAsync] restores them when it can
  /// count that nothing else did.
  T runGroup<T>(String label, T Function() body) {
    final wasDirty = _dirty;
    final unsaved = {..._unsavedSections};
    final group = beginGroup(label);
    try {
      final result = body();
      endGroup();
      return result;
    } catch (_) {
      _rollbackGroup(group);
      _dirty = wasDirty;
      _unsavedSections
        ..clear()
        ..addAll(unsaved);
      rethrow;
    }
  }

  /// The asynchronous form of [runGroup]: one group, rolled back newest-first
  /// and recording nothing if [body] throws.
  ///
  /// It exists because a script run is asynchronous *by construction*: D32 §6.2
  /// puts the interpreter in a worker isolate, so the group that spans the run
  /// has to outlive a synchronous call.
  ///
  /// **It collects the writes made in its own context, and no others.** A
  /// group that spans an `await` is open while other things happen — a second
  /// run, a gesture, a keystroke — and a group that took whatever arrived
  /// would put one actor's writes into another's undo entry. So [body] runs in
  /// a zone of its own, and a write joins this group only when it is made
  /// there. A write made anywhere else goes where it would have gone had this
  /// group not been open. Groups opened inside [body], of either kind, are
  /// part of it.
  ///
  /// A callback registered **outside** [body] — a port listener set up before
  /// the run — fires in the context it was registered in. To write on this
  /// group's behalf it has to be run in the group's zone: capture
  /// `Zone.current` inside [body] and call `zone.run`.
  ///
  /// **A rolled-back group restores [dirty] and [unsavedSectionIds]** (D32
  /// §3.3 rule 2) when every write the document saw while it was open was the
  /// group's own — counted, never assumed, exactly as [runProvisionalGroup]
  /// counts. A failed script run on a clean document is then clean again, and
  /// serializes byte-identically to before it. When something else wrote in
  /// the meantime the flag is left as the rollback set it: that other write is
  /// real and unsaved, and a restored "clean" would hide it.
  Future<T> runGroupAsync<T>(String label, Future<T> Function() body) async {
    final group = WebworkMutationGroup(label);
    final parent = Zone.current[_groupZone] as WebworkMutationGroup?;
    final wasDirty = _dirty;
    final unsaved = {..._unsavedSections};
    final writesBefore = _writes;
    _asyncParents[group] = parent;
    _ownWrites[group] = 0;
    _openGroups.add(group);
    try {
      final result = await runZoned(body, zoneValues: {_groupZone: group});
      _closeAsync(group);
      _ownWrites.remove(group);
      if (group.isNotEmpty) _record(group);
      return result;
    } catch (_) {
      final untouched = _writes - writesBefore == (_ownWrites[group] ?? 0);
      _ownWrites.remove(group);
      _rollbackGroup(group);
      if (untouched) {
        _dirty = wasDirty;
        _unsavedSections
          ..clear()
          ..addAll(unsaved);
      }
      rethrow;
    }
  }

  /// How many events each open asynchronous group's own context has emitted —
  /// writes made in its zone or in the zone of a group opened inside it.
  /// Compared with [_writes] to tell whether anything else wrote while the
  /// group was open.
  final Map<WebworkMutationGroup, int> _ownWrites = {};

  /// Names this document's groups in a zone. Per document, so a run over one
  /// document says nothing about writes to another.
  final Object _groupZone = Object();

  /// The asynchronous groups that are open, each with the asynchronous group
  /// it was opened inside, if any. A group in [_openGroups] and not here is a
  /// synchronous one.
  final Map<WebworkMutationGroup, WebworkMutationGroup?> _asyncParents = {};

  /// Removes [group] and any asynchronous group opened inside it that is
  /// still open. Not a pop: two asynchronous groups need not close in the
  /// order they opened.
  void _closeAsync(WebworkMutationGroup group) {
    final gone = {group};
    for (var grew = true; grew;) {
      grew = false;
      for (final entry in _asyncParents.entries) {
        if (gone.contains(entry.value) && gone.add(entry.key)) grew = true;
      }
    }
    _openGroups.removeWhere(gone.contains);
    _asyncParents.removeWhere((g, _) => gone.contains(g));
  }

  /// Whether the current context may write into the asynchronous [group]:
  /// it is that group's zone, or the zone of a group opened inside it.
  bool _inContextOf(WebworkMutationGroup group) {
    for (var g = Zone.current[_groupZone] as WebworkMutationGroup?;
        g != null;
        g = _asyncParents[g]) {
      if (identical(g, group)) return true;
    }
    return false;
  }

  /// The group a write made here and now belongs to, innermost first, or null
  /// when it belongs to none.
  ///
  /// A synchronous group is opened and closed inside one call, so nothing
  /// else can run while it is open and the innermost one is the writer's. An
  /// asynchronous one is skipped unless this is its context.
  WebworkMutationGroup? _groupForThisWrite() {
    for (final group in _openGroups.reversed) {
      if (!_asyncParents.containsKey(group)) return group;
      if (_inContextOf(group)) return group;
    }
    return null;
  }

  /// Discards [group] and everything it applied, newest-first.
  void _rollbackGroup(WebworkMutationGroup group) {
    if (_asyncParents.containsKey(group)) {
      _closeAsync(group);
      group.undo(this);
      return;
    }
    // Pop *this* group and everything it opened and did not close, so a body
    // that threw mid-group cannot leave the stack unbalanced.
    final index = _openGroups.indexOf(group);
    if (index >= 0) _openGroups.removeRange(index, _openGroups.length);
    // Leaves no entry behind: the replay runs through [WebworkMutation.undo],
    // which suppresses recording. Without that the rollback's own inverses
    // would land on the undo stack — a failed run would push an entry whose
    // undo *re-applies* the run it just discarded.
    group.undo(this);
  }

  /// Runs [body] with inverse-recording suppressed — the one thing a mutation
  /// can do that the change stream still reports and the undo history does not.
  ///
  /// There is exactly one caller, [WebworkMutation.undo], and exactly one
  /// reason. A restoration is performed *through* the §2.3 API, so each of its
  /// steps computes an inverse of its own: the inverse of the inverse, which is
  /// the redo. §7 assigns redo to the undo stack, which already holds the
  /// mutation being undone — so recording it here would mean the first undo
  /// deposits an entry whose undo re-applies the edit, and the history becomes
  /// a two-cycle the user cannot get past.
  ///
  /// It is a counter rather than a flag because a group's replay re-enters it
  /// once per step, and the outermost frame is the one that owns the state.
  ///
  /// The suppression stops at recording. Events still fire, `modified` is still
  /// restored, [dirty] is still set: an undo *is* a mutation, and a consumer
  /// that had to know the difference would be a consumer with a second code
  /// path.
  T withoutRecording<T>(T Function() body) {
    _silenced++;
    try {
      return body();
    } finally {
      _silenced--;
    }
  }

  int _silenced = 0;

  /// Collects the inverses [body] produces into a group of their own, instead
  /// of sending them to [recorder] — the operation that turns an undo into a
  /// redo.
  ///
  /// The paragraph above [withoutRecording] explains why a restoration's own
  /// inverses must not reach the undo stack: they would make the history a
  /// two-cycle. But they are exactly the redo, and something has to catch them.
  /// This does — for the one caller that is entitled to, the D2 §7 stack, which
  /// runs `captureInverses(label, () => entry.undo(this))` and keeps the result
  /// as the entry to re-apply.
  ///
  /// The capture deliberately **outranks the silence**: [WebworkMutation.undo]
  /// wraps itself in [withoutRecording], so a capture that respected `_silenced`
  /// would catch nothing at all. A rollback stays silent because it captures
  /// nothing — [runGroup] never opens a capture — so the two are distinguished
  /// by intent at the call site rather than by a flag threaded through the
  /// mutation API.
  ///
  /// Order works out without a reversal step: the steps are collected in the
  /// order they were applied, and [WebworkMutationGroup] replays **newest-
  /// first**, so undoing the captured group re-applies them oldest-first, which
  /// is forward order. Undo and redo are therefore the same call on the same
  /// shape, which is what keeps a redo of a redo honest.
  ///
  /// **A body that throws is rolled back.** An entry's inverse is a group, and
  /// a group whose k-th step fails — a section a merge has since removed, say
  /// — has applied k−1 steps by then. Left as they are, the document is
  /// neither the state before the undo nor the state after it, and the entry
  /// (which the D2 §7 manager keeps) would re-apply those k−1 steps on the
  /// next attempt. So what was captured is replayed newest-first, with the
  /// capture already closed so the rollback's own inverses reach nothing, and
  /// the error propagates: the reversal either happened whole or not at all.
  WebworkMutationGroup captureInverses(String label, void Function() body) {
    final group = WebworkMutationGroup(label);
    final previous = _capture;
    _capture = group;
    try {
      body();
    } catch (_) {
      _capture = previous;
      group.undo(this);
      rethrow;
    } finally {
      _capture = previous;
    }
    return group;
  }

  WebworkMutationGroup? _capture;

  /// Applies [prepare] now, as one group, and keeps it only when [settle]
  /// answers — the shape of an edit that is true only if something outside the
  /// document then happens.
  ///
  /// D4 §4.4's Save as is the case: the document's own relative locators are
  /// rewritten for the place it is going to (D1 §9.1), and that rewrite is
  /// right only once the converted container has landed there. Before then the
  /// document still lives where it was, and a rewritten locator would point
  /// from the wrong directory.
  ///
  /// * [prepare] runs synchronously and its writes are collected, not
  ///   recorded. A [prepare] that throws is rolled back, as [runGroup] does.
  /// * [settle] is awaited. **Null or a throw withdraws** the prepared group:
  ///   it is reversed newest-first and nothing reaches the history. When
  ///   nothing else wrote to the document while [settle] ran, [dirty] and
  ///   [unsavedSectionIds] are put back as they were — so a document that was
  ///   level with its container before a refused Save as is level after it,
  ///   not dirty with an edit nobody made. Something else having written is
  ///   counted, never assumed: the flag is then left as the reversal set it.
  /// * A value **keeps** it. [conclude] runs with that value and its writes
  ///   join the same group, so what the caller does once the outside step has
  ///   happened — dropping what the target could not hold — is one history
  ///   entry with the preparation, undone in one step.
  ///
  /// The group is recorded after [conclude], labelled [label]; an empty one is
  /// dropped, as [endGroup] drops one.
  Future<T?> runProvisionalGroup<T extends Object>(
    String label, {
    required void Function() prepare,
    required Future<T?> Function() settle,
    void Function(T settled)? conclude,
  }) async {
    final wasDirty = _dirty;
    final unsaved = {..._unsavedSections};
    final group = captureInverses(label, prepare);
    final writesBefore = _writes;
    void withdraw() {
      final untouched = _writes == writesBefore;
      group.undo(this);
      if (!untouched) return;
      _dirty = wasDirty;
      _unsavedSections
        ..clear()
        ..addAll(unsaved);
    }

    final T? settled;
    try {
      settled = await settle();
    } catch (_) {
      withdraw();
      rethrow;
    }
    if (settled == null) {
      withdraw();
      return null;
    }
    try {
      if (conclude != null) {
        final previous = _capture;
        _capture = group;
        try {
          conclude(settled);
        } finally {
          _capture = previous;
        }
      }
    } finally {
      // Recorded even when [conclude] threw: what it did before failing
      // happened, and an act with no entry cannot be reversed.
      if (group.isNotEmpty) _record(group);
    }
    return settled;
  }

  void _record(WebworkMutation mutation) {
    final capture = _capture;
    if (capture != null) {
      capture.add(mutation);
      return;
    }
    if (_silenced > 0) return;
    final group = _groupForThisWrite();
    if (group != null) {
      group.add(mutation);
      return;
    }
    recorder?.record(mutation);
  }

  // ── §2.3 structure ──────────────────────────────────────────────────────

  /// Adopts [section] as stored state — the stores' load path and the merge's
  /// assembly of its result document. Not a user mutation, so it leaves
  /// [dirty] alone and produces no inverse: there is no pre-state to return
  /// to, and a load that dirtied the document would make every open look
  /// unsaved.
  ///
  /// **Not a write path, and confined so it cannot become one (S8).** It
  /// records nothing, so a call on a document somebody is editing would be an
  /// edit no undo could reach. `@internal`, and `tool/package_seams.dart`
  /// names the files that may call it: the stores, which build a document
  /// before anybody holds it, and the merge, which builds its result as a
  /// value. Everything else — tests included — builds a document with the
  /// constructor's `sections:` or writes through [attachSection].
  ///
  /// An id the document already holds is refused with a [StateError]: adopting
  /// over a section would replace it with no inverse and no `removed` event.
  @internal
  void adoptSection(
    WebworkSection section, {
    WebworkChangeOrigin origin = WebworkChangeOrigin.load,
  }) {
    if (_sections.containsKey(section.id)) {
      throw StateError(
          'Cannot adopt section ${section.id}: the document already has one.');
    }
    section.applyOwner(this);
    _sections[section.id] = section;
    _emit(WebworkChangeEvent(
      sectionId: section.id,
      kind: WebworkChangeKind.added,
      origin: origin,
    ));
  }

  /// The internal child slot that holds [sectionId], or null when none does.
  ///
  /// Answers the one question a caller needs to place a section **beside**
  /// another: which parent holds it, and where in that parent's children. Both
  /// halves are needed together, which is why this returns a record rather than
  /// a parent id — a caller that had only the parent would have to repeat the
  /// scan to find the index.
  ///
  /// **Null is the root's answer and also an orphan's**, and callers have so
  /// far wanted them treated alike: a section nothing references cannot be
  /// given a sibling any more than the root can, and distinguishing them buys a
  /// branch and no behaviour.
  ///
  /// Returns the slot on the **first path in reading order** — a pre-order
  /// walk from the root, children in order — which is the path the D4 §6.2
  /// breadcrumb shows and the first place the Explorer lists the section. A
  /// section reached through several `$ref` children genuinely has several
  /// slots; the shell's tabs carry no path (D4 §2.2, woneprpd108), so the one
  /// answer every "beside" action and the breadcrumb can agree on is this one.
  /// It used to be the first slot in the section map's insertion order, which
  /// could put an insert under a parent the breadcrumb was not naming.
  ///
  /// A section no path from the root reaches still answers, from a scan in
  /// map order: an unreachable parent is a parent, and "no sibling possible"
  /// is the root's and the orphan's answer, not this one's.
  ({String parentId, int index})? slotOf(String sectionId) {
    final seen = <String>{};
    ({String parentId, int index})? walk(String id) {
      if (!seen.add(id)) return null;
      final section = _sections[id];
      if (section == null) return null;
      final children = section.children;
      for (var i = 0; i < children.length; i++) {
        final ref = children[i].ref;
        if (!ref.isInternal) continue;
        if (ref.sectionId == sectionId) return (parentId: id, index: i);
        final below = walk(ref.sectionId);
        if (below != null) return below;
      }
      return null;
    }

    final found = walk(rootId);
    if (found != null) return found;
    for (final section in _sections.values) {
      if (section.id == sectionId) continue;
      for (var i = 0; i < section.children.length; i++) {
        final ref = section.children[i].ref;
        if (ref.isInternal && ref.sectionId == sectionId) {
          return (parentId: section.id, index: i);
        }
      }
    }
    return null;
  }

  /// Creates a section, optionally inserting an internal child slot for it at
  /// `(parentId, index)` — §2.3 `createSection`.
  ///
  /// Returns the new section. `created`/`modified` are now (UTC). With no
  /// [content] the section gets [webworkNewSectionContent] for its type — a
  /// board its three status columns (D8 §6), every other type an empty body.
  ///
  /// **One group, whole or not at all.** The section and its slot are two
  /// steps; a parent that does not exist fails the second, and the group then
  /// rolls the first back, so a refused creation leaves no orphan, no dirty
  /// flag and no undo entry. An id the document already holds is an
  /// [ArgumentError], refused before anything is applied.
  WebworkSection createSection({
    required String id,
    required WebworkSectionType type,
    String headline = '',
    List<String>? categories,
    Map<String, Object?>? content,
    String? parentId,
    int? index,
    bool embedded = false,
    String? alias,
    String label = 'Create section',
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) {
    if (_sections.containsKey(id)) {
      throw ArgumentError.value(
          id, 'id', 'Cannot create section: the document already has one');
    }
    if (type == WebworkSectionType.unknown) {
      throw ArgumentError.value(type, 'type',
          'An opaque section is loaded, never made (D6 §1)');
    }
    final section = WebworkSection(
      id: id,
      headline: headline,
      type: type,
      categories: categories,
      content: content ?? webworkNewSectionContent(type),
    );
    runGroup(label, () {
      attachSection(section, label: label, origin: origin);
      if (parentId == null) return;
      insertChild(
        parentId,
        index,
        WebworkRef(sectionId: id),
        embedded: embedded,
        alias: alias,
        label: label,
        origin: origin,
      );
    });
    return section;
  }

  /// Adds a detached [section] to this document — §2.3's other creation path,
  /// used by integrate (§3.5), by merge, and by the undo of a deletion.
  ///
  /// Does **not** create a child slot: whether the new section is reachable is
  /// the caller's structural decision, and a slot invented here would be a
  /// slot no inverse accounted for.
  ///
  /// An id the document already holds is an [ArgumentError]. Attaching over a
  /// section used to replace it silently — no `removed` event, and an inverse
  /// whose undo deleted both — which is how an integrate of a section the host
  /// already had lost the host's copy.
  void attachSection(
    WebworkSection section, {
    String label = 'Add section',
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) {
    if (_sections.containsKey(section.id)) {
      throw ArgumentError.value(section.id, 'section',
          'Cannot attach section: the document already has one with this id');
    }
    section.applyOwner(this);
    _sections[section.id] = section;
    _dirty = true;
    _record(WebworkSectionAdded(sectionId: section.id, label: label));
    _emit(WebworkChangeEvent(
      sectionId: section.id,
      kind: WebworkChangeKind.added,
      origin: origin,
    ));
  }

  /// Removes [id] from the section map and detaches it, leaving child slots
  /// that reference it untouched — the exact inverse of [attachSection].
  ///
  /// [deleteSection] is the operation users invoke; this is its structural
  /// half, and the one an undo of a creation needs.
  WebworkSection? detachSection(
    String id, {
    String label = 'Remove section',
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) {
    _refuseRoot(id, 'remove');
    final section = _sections.remove(id);
    if (section == null) return null;
    section.applyOwner(null);
    _dirty = true;
    _record(WebworkSectionRemoved(section: section, label: label));
    _emit(WebworkChangeEvent(
      sectionId: id,
      kind: WebworkChangeKind.removed,
      origin: origin,
    ));
    return section;
  }

  /// §2.3 `deleteSection`: removes the section **and every internal child slot
  /// referencing it**. External documents' refs to it become broken — they are
  /// theirs to keep (format spec §4.3).
  ///
  /// One group, so undo restores the section and every slot that pointed at it
  /// in a single step — and a step that throws rolls the others back.
  ///
  /// The root is refused with an [ArgumentError]: a document without one does
  /// not serialize (§2.3's "every mutation leaves a valid container"). An id
  /// the document does not hold is a no-op, as it always was — a delete of
  /// something already gone has nothing to do.
  void deleteSection(
    String id, {
    String label = 'Delete section',
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) {
    _refuseRoot(id, 'delete');
    if (!_sections.containsKey(id)) return;
    runGroup(label, () {
      for (final parent in _sections.values.toList()) {
        if (parent.id == id) continue;
        if (!parent.children
            .any((c) => c.ref.isInternal && c.ref.sectionId == id)) {
          continue;
        }
        setChildren(
          parent.id,
          [
            for (final child in parent.children)
              if (!(child.ref.isInternal && child.ref.sectionId == id)) child,
          ],
          label: label,
          origin: origin,
        );
      }
      detachSection(id, label: label, origin: origin);
    });
  }

  /// The §2.3 refusal of an operation that would leave the document rootless.
  void _refuseRoot(String id, String verb) {
    if (id == rootId) {
      throw ArgumentError.value(
          id, 'id', 'Cannot $verb the root section of a document');
    }
  }

  /// §2.3 `insertChild`. A null [index] appends; an index past the end is
  /// clamped to the end rather than throwing, because "insert at the position
  /// I dropped on" is routinely one past a list that shrank under the gesture.
  void insertChild(
    String parentId,
    int? index,
    WebworkRef ref, {
    bool embedded = false,
    String? alias,
    String label = 'Insert child',
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) {
    final parent = _requireSection(parentId);
    final next = [...parent.children];
    final at = index == null || index > next.length
        ? next.length
        : (index < 0 ? 0 : index);
    next.insert(at, WebworkChild(ref: ref, embedded: embedded, alias: alias));
    setChildren(parentId, next, label: label, origin: origin);
  }

  /// §2.3 `removeChild`.
  void removeChild(
    String parentId,
    int index, {
    String label = 'Remove child',
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) {
    final parent = _requireSection(parentId);
    if (index < 0 || index >= parent.children.length) {
      throw RangeError.index(index, parent.children, 'index');
    }
    final next = [...parent.children]..removeAt(index);
    setChildren(parentId, next, label: label, origin: origin);
  }

  /// §2.3 `moveChild`. Within one parent this is one edit; across two it is a
  /// group, so undo puts the slot back in one step rather than two, and a
  /// failing second step rolls the first back rather than leaving the slot
  /// removed from both parents.
  void moveChild(
    String fromParentId,
    int fromIndex,
    String toParentId,
    int toIndex, {
    String label = 'Move child',
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) {
    final from = _requireSection(fromParentId);
    if (fromIndex < 0 || fromIndex >= from.children.length) {
      throw RangeError.index(fromIndex, from.children, 'fromIndex');
    }
    if (fromParentId == toParentId) {
      final next = [...from.children];
      final moved = next.removeAt(fromIndex);
      next.insert(toIndex.clamp(0, next.length), moved);
      setChildren(fromParentId, next, label: label, origin: origin);
      return;
    }
    _requireSection(toParentId);
    runGroup(label, () {
      final moved = from.children[fromIndex];
      removeChild(fromParentId, fromIndex, label: label, origin: origin);
      final to = _requireSection(toParentId);
      final next = [...to.children]
        ..insert(toIndex.clamp(0, to.children.length), moved);
      setChildren(toParentId, next, label: label, origin: origin);
    });
  }

  /// Replaces a parent's whole child-slot list — the primitive the three
  /// positional operations above are expressed in, and the shape integrate
  /// (§3.5) and the merge need directly since both rewrite a list rather than
  /// edit a position.
  void setChildren(
    String parentId,
    List<WebworkChild> children, {
    String label = 'Edit children',
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) {
    final parent = _requireSection(parentId);
    if (_sameChildren(parent.children, children)) return;
    _refuseOpaque(parent);
    final inverse = WebworkChildrenEdit.capture(parent: parent, label: label);
    parent.applyChildren = children;
    parent.applyModified = DateTime.now();
    _dirty = true;
    _record(inverse);
    _emit(WebworkChangeEvent(
      sectionId: parentId,
      kind: WebworkChangeKind.childrenChanged,
      origin: origin,
    ));
  }

  // ── §2.3 field mutations ────────────────────────────────────────────────

  /// §2.3 `updateContent`. Returns the inverse it recorded, or null when the
  /// body was already what it is being set to — the caller has nothing to
  /// report and the document has nothing to undo.
  WebworkSectionEdit? updateContent(
    String id,
    Map<String, Object?> content, {
    String label = 'Edit content',
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) =>
      _updateFields(
        id,
        label,
        origin,
        WebworkChangeKind.contentChanged,
        (section) => section.applyContent = content,
      );

  /// §2.3 `updateHeadline`.
  WebworkSectionEdit? updateHeadline(
    String id,
    String headline, {
    String label = 'Rename section',
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) =>
      _updateFields(
        id,
        label,
        origin,
        WebworkChangeKind.metaChanged,
        (section) => section.applyHeadline = headline,
      );

  /// §2.3 `updateCategories` (§3 syntax is the caller's; this stores the list
  /// as written, prefixes and all).
  WebworkSectionEdit? updateCategories(
    String id,
    List<String> categories, {
    String label = 'Edit categories',
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) =>
      _updateFields(
        id,
        label,
        origin,
        WebworkChangeKind.metaChanged,
        (section) => section.applyCategories = categories,
      );

  /// Changes a section's content type — the mutation §2.3
  /// `extractToSection`'s "MAY change type" and the merge both need.
  WebworkSectionEdit? updateType(
    String id,
    WebworkSectionType type, {
    String label = 'Change section type',
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) =>
      _updateFields(
        id,
        label,
        origin,
        WebworkChangeKind.metaChanged,
        (section) => section.applyType = type,
      );

  /// Sets §3.1 field 9 (D22 slide/deck metadata). Null clears it.
  WebworkSectionEdit? updatePresentation(
    String id,
    WebworkPresentation? presentation, {
    String label = 'Edit presentation',
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) =>
      _updateFields(
        id,
        label,
        origin,
        WebworkChangeKind.metaChanged,
        (section) => section.applyPresentation = presentation,
      );

  /// Sets §3.1 field 10 (D27 template flag).
  WebworkSectionEdit? updateTemplate(
    String id,
    bool template, {
    String label = 'Edit template flag',
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) =>
      _updateFields(
        id,
        label,
        origin,
        WebworkChangeKind.metaChanged,
        (section) => section.applyTemplate = template,
      );

  /// Sets §3.1 field 11 (arc S18, D17 §4.3): the section's external anchor.
  /// Null clears it.
  ///
  /// The connector's path — an import stamps it, and a re-anchoring (D17
  /// §4.3, a `UIDVALIDITY` reset rewriting the `<uid>`) rewrites it — and an
  /// ordinary undoable edit like any other field. Refused on a section whose
  /// type withholds its content (a password section): the field MUST NOT
  /// appear there, and a write the codec would then silently drop is a write
  /// that did not happen.
  WebworkSectionEdit? updateSource(
    String id,
    String? source, {
    String label = 'Edit source anchor',
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) {
    webworkCheckSectionSource(source);
    final section = _requireSection(id);
    if (source != null && webworkTypeWithholdsContent(section.type)) {
      throw ArgumentError.value(
        id,
        'id',
        'names a section whose type withholds its content; it carries no '
        'source anchor',
      );
    }
    return _updateFields(
      id,
      label,
      origin,
      WebworkChangeKind.metaChanged,
      (section) => section.applySource = source,
    );
  }

  /// Restores a captured field state — the body of [WebworkSectionEdit.undo].
  ///
  /// Restores the *stamp* too: a body put back under a fresh `modified` is a
  /// section that still looks edited, and the next merge would believe it.
  ///
  /// It produces an inverse of its own, exactly as [_updateFields] does, and
  /// for the same reason the inverse of an inverse exists at all: that value
  /// *is* the redo, and [captureInverses] is what collects it. Which of the
  /// three destinations it reaches — a capture, nowhere (an ordinary
  /// [WebworkMutation.undo]), or the recorder (a restoration performed as a
  /// user act, e.g. from the §5 merge view) — is [_record]'s decision, not
  /// this method's.
  ///
  /// It emits the kinds the fields it changed belong to (§8.2): `metaChanged`
  /// when a §3 field moved, `contentChanged` when the body did, both when both
  /// did. An undo of a rename is a rename, and an index that listens for
  /// `metaChanged` must hear it.
  ///
  /// `@internal`: it is the body of an inverse, reached through
  /// [WebworkMutation.undo], and the seam audit keeps it there (S8).
  @internal
  WebworkSectionEdit? restoreSectionFields(
    WebworkSectionEdit edit, {
    WebworkChangeOrigin origin = WebworkChangeOrigin.undo,
  }) {
    final section = _requireSection(edit.sectionId);
    final inverse =
        WebworkSectionEdit.capture(section: section, label: edit.label);
    _applySectionFields(section, edit);
    if (inverse.matches(section)) return null;
    _dirty = true;
    _record(inverse);
    _emitFieldKinds(section, inverse, origin);
    return inverse;
  }

  /// The §8.2 events for a field write whose previous state is [before]:
  /// `metaChanged` when a §3 field differs, `contentChanged` when the body
  /// does.
  void _emitFieldKinds(
    WebworkSection section,
    WebworkSectionEdit before,
    WebworkChangeOrigin origin,
  ) {
    if (!before.metaMatches(section)) {
      _emit(WebworkChangeEvent(
        sectionId: section.id,
        kind: WebworkChangeKind.metaChanged,
        origin: origin,
      ));
    }
    if (!before.contentMatches(section)) {
      _emit(WebworkChangeEvent(
        sectionId: section.id,
        kind: WebworkChangeKind.contentChanged,
        origin: origin,
      ));
    }
  }

  /// Restores a captured child-slot list — the body of
  /// [WebworkChildrenEdit.undo]. Produces its own inverse, per
  /// [restoreSectionFields]; `@internal` for the same reason.
  @internal
  WebworkChildrenEdit? restoreChildren(
    WebworkChildrenEdit edit, {
    WebworkChangeOrigin origin = WebworkChangeOrigin.undo,
  }) {
    final parent = _requireSection(edit.parentId);
    final inverse =
        WebworkChildrenEdit.capture(parent: parent, label: edit.label);
    parent.applyChildren = edit.previousChildren;
    parent.applyModified = edit.previousModified;
    if (inverse.matches(parent)) return null;
    _dirty = true;
    _record(inverse);
    _emit(WebworkChangeEvent(
      sectionId: parent.id,
      kind: WebworkChangeKind.childrenChanged,
      origin: origin,
    ));
    return inverse;
  }

  WebworkSectionEdit? _updateFields(
    String id,
    String label,
    WebworkChangeOrigin origin,
    WebworkChangeKind kind,
    void Function(WebworkSection section) apply,
  ) {
    final section = _requireSection(id);
    _refuseOpaque(section);
    final inverse = WebworkSectionEdit.capture(section: section, label: label);
    apply(section);
    if (inverse.matches(section)) return null;
    if (section.isOpaque) {
      // A write that made a section opaque — `updateType` to the member that
      // names no type — is refused: an opaque section is loaded, never made.
      _applySectionFields(section, inverse);
      throw StateError(
        'Section ${section.id} cannot become opaque: a section of a type this '
        'build does not know is loaded, never made (D6 §1).',
      );
    }
    section.applyModified = DateTime.now();
    _dirty = true;
    _record(inverse);
    _emit(WebworkChangeEvent(sectionId: id, kind: kind, origin: origin));
    return inverse;
  }

  /// The D6 §1 refusal of a write to an opaque section.
  ///
  /// An opaque section is held as the fragment it was read from and written
  /// back byte-for-byte; this build does not know what its fields mean, so it
  /// cannot change one and still write a fragment the type's own build would
  /// accept. It can be shown, moved (the slots that reference it belong to
  /// other sections), deleted and saved — never edited. A program error, as
  /// misuse of the mutation API is (D2 §8.3).
  void _refuseOpaque(WebworkSection section) {
    if (!section.isOpaque) return;
    throw StateError(
      'Section ${section.id} is of the type "${section.typeName}", which this '
      'build does not know. It is kept as it was read and cannot be edited '
      '(D6 §1).',
    );
  }

  /// The section [id] names, or the [ArgumentError] a call naming a section
  /// this document does not hold gets (D2 §8.3: misuse of the mutation API is
  /// a program error, not a format one).
  WebworkSection _requireSection(String id) =>
      _sections[id] ??
      (throw ArgumentError.value(id, 'id', 'No section with this id'));

  // ── preferences ─────────────────────────────────────────────────────────

  /// Replaces one group of [preferences] wholesale — the D2 §2.3 mutation, and
  /// the **only** write path to document preferences.
  ///
  /// Whole-group rather than key-by-key because a half-authored permission set
  /// is a set nobody authored. Passing null for [mapping] removes the group.
  ///
  /// Only groups this build knows ([WebworkPreferences.knownGroups]) may be
  /// written or removed: an unknown group is preserved verbatim on rewrite
  /// (§5.7), and a build that cannot validate a group must not be able to
  /// destroy it either.
  ///
  /// Emits a [WebworkChangeKind.preferencesChanged] event with a **null**
  /// `sectionId` and does not touch any section's `modified`.
  ///
  /// An unknown [group] is an [ArgumentError] (D2 §8.3).
  WebworkPreferencesEdit? updatePreferences(
    String group,
    Map<String, Object?>? mapping, {
    String label = 'Edit preferences',
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) {
    if (!WebworkPreferences.knownGroups.contains(group)) {
      throw ArgumentError.value(
        group,
        'group',
        'Preference group is not known to this build. Unknown groups are '
            'preserved verbatim and cannot be written or removed through '
            'updatePreferences',
      );
    }
    return _setPreferenceGroup(group, mapping, label, origin);
  }

  /// Puts one group back as it was — the body of
  /// [WebworkPreferencesEdit.undo], and the merge's write of a group.
  ///
  /// Unlike [updatePreferences] it takes a group this build does not know:
  /// the group it restores or merges is one the document already held, whole,
  /// and §5.7's rule is to keep such a group, not to refuse to put it back.
  /// `@internal` for that reason (S8).
  @internal
  WebworkPreferencesEdit? restorePreferenceGroup(
    String group,
    Map<String, Object?>? mapping, {
    String label = 'Edit preferences',
    WebworkChangeOrigin origin = WebworkChangeOrigin.undo,
  }) =>
      _setPreferenceGroup(group, mapping, label, origin);

  WebworkPreferencesEdit? _setPreferenceGroup(
    String group,
    Map<String, Object?>? mapping,
    String label,
    WebworkChangeOrigin origin,
  ) {
    final next = _preferences.withGroup(group, mapping);
    if (next == _preferences) return null;
    final inverse = WebworkPreferencesEdit(
      group: group,
      label: label,
      previousMapping: _preferences[group],
    );
    _preferences = next;
    _dirty = true;
    _record(inverse);
    _emit(WebworkChangeEvent(
      kind: WebworkChangeKind.preferencesChanged,
      origin: origin,
      group: group,
    ));
    return inverse;
  }

  // ── §8.4 conflict records ───────────────────────────────────────────────

  /// The unresolved conflicts this document carries, in the order they were
  /// recorded. Read-only: the write paths are [recordConflict],
  /// [resolveConflict] and [adoptConflicts], so that the queue cannot diverge
  /// from the change stream (S8).
  List<TomConflictRecord<WebworkSection>> get conflicts =>
      List.unmodifiable(_conflicts.values);

  bool get hasConflicts => _conflicts.isNotEmpty;

  TomConflictRecord<WebworkSection>? conflictFor(String sectionId) =>
      _conflicts[sectionId];

  /// Records that [sectionId] was settled automatically and still needs a
  /// person — §8.4. Called by the merge, which is the only thing that can know
  /// it; [retained] is the losing state, which the next save stores and names.
  ///
  /// Returns the inverse — the record this one superseded, or its absence —
  /// like every other §2.3 write, so a record that arrives inside a group (an
  /// undo re-recording it, a merge applied as one group) is undone with the
  /// group. The merge's own call lands on the freshly built merged document,
  /// which has no recorder; what reaches a user's history is the merge's
  /// application to the open document, one group ([applyMerged]).
  ///
  /// A record equal to the one already held changes nothing, and so returns
  /// null and emits nothing (§8.2).
  WebworkConflictEdit? recordConflict(
    TomConflictRecord<WebworkSection> record, {
    String label = 'Record conflict',
    WebworkChangeOrigin origin = WebworkChangeOrigin.merge,
  }) {
    final held = _conflicts[record.key];
    if (held != null && _sameRecord(held, record)) return null;
    final inverse = WebworkConflictEdit(
      sectionId: record.key,
      label: label,
      previousRecord: _conflicts[record.key],
    );
    _conflicts[record.key] = record;
    _dirty = true;
    _record(inverse);
    _emit(WebworkChangeEvent(
      sectionId: record.key,
      kind: WebworkChangeKind.conflictsChanged,
      origin: origin,
    ));
    return inverse;
  }

  /// Removes the record for [sectionId] — §8.4's "resolving a conflict removes
  /// its record; the superseded states remain in history".
  ///
  /// Deliberately does **not** touch history or the live section: accepting a
  /// side is an ordinary section mutation the caller makes first, and this
  /// records only that nobody has to look at it again. Returns the inverse —
  /// which re-records the conflict — or `null` when there was nothing to
  /// resolve. D5 §5's confirm runs both the section swap and this call in
  /// **one** group, so undo restores the section *and* the document's memory
  /// that it is unsettled; a resolution undone one half at a time would be a
  /// document unsettled in content and settled in its record.
  WebworkConflictEdit? resolveConflict(
    String sectionId, {
    String label = webworkResolveConflictLabel,
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) {
    final removed = _conflicts.remove(sectionId);
    if (removed == null) return null;
    final inverse = WebworkConflictEdit(
      sectionId: sectionId,
      label: label,
      previousRecord: removed,
    );
    _dirty = true;
    _record(inverse);
    _emit(WebworkChangeEvent(
      sectionId: sectionId,
      kind: WebworkChangeKind.conflictsChanged,
      origin: origin,
    ));
    return inverse;
  }

  /// Adopts [records] as the stored set — the stores' load path, which is not
  /// a user mutation and so leaves [dirty] alone. `@internal`, confined to the
  /// stores (S8).
  @internal
  void adoptConflicts(
    Iterable<TomConflictRecord<WebworkSection>> records, {
    WebworkChangeOrigin origin = WebworkChangeOrigin.load,
  }) {
    _conflicts
      ..clear()
      ..addEntries(records.map((r) => MapEntry(r.key, r)));
    for (final record in _conflicts.values) {
      _emit(WebworkChangeEvent(
        sectionId: record.key,
        kind: WebworkChangeKind.conflictsChanged,
        origin: origin,
      ));
    }
  }

  /// Adopts [preferences] as the stored state — the stores' load path, which
  /// is not a user mutation. Emits a `load` event per group so incremental
  /// consumers still see the transition. `@internal`, confined to the stores
  /// (S8); a merge writes groups through [restorePreferenceGroup] instead, so
  /// that its undo can put them back.
  @internal
  void adoptPreferences(
    WebworkPreferences preferences, {
    WebworkChangeOrigin origin = WebworkChangeOrigin.load,
  }) {
    _preferences = preferences;
    for (final group in preferences.groupNames) {
      _emit(WebworkChangeEvent(
        kind: WebworkChangeKind.preferencesChanged,
        origin: origin,
        group: group,
      ));
    }
  }

  // ── §7 / §8.2 applying a merge ──────────────────────────────────────────

  /// Brings this document to [merged]'s state **in place**, as one composite
  /// group whose every event has origin `merge` — D2 §7's "applying a merge
  /// result is one composite group".
  ///
  /// The merge (`webworkMergeDocuments`) computes its result as a value; this is how
  /// the result reaches the document somebody has open. It used to *replace*
  /// that document, which cost the shell its undo history and every index its
  /// subscription, and put a transition on no change stream at all. Applied
  /// here, a merge is a mutation like any other: each index hears what changed,
  /// the history keeps everything before it, and one undo restores the
  /// pre-merge document.
  ///
  /// [merged] must be a merge result for this document — the same root — and
  /// is read, not adopted: what lands here are clones. The steps, in an order
  /// in which no slot ever names a section that is not there:
  ///
  /// 1. sections only [merged] has are attached;
  /// 2. sections both have take [merged]'s fields, stamp and slots;
  /// 3. sections only this document has are detached;
  /// 4. preference groups and §8.4 records are brought level, group by group
  ///    and record by record.
  ///
  /// The save counter ([version]) and the asset store follow [merged] too;
  /// neither is on the change stream (the counter is the stores', the assets
  /// are content-addressed and only ever gain), so neither is undone.
  ///
  /// `@internal`: the merge calls it (`webworkMergeInto`), and a caller that wanted
  /// to make one document look like another would be asking for a second
  /// write path with a merge's name.
  @internal
  void applyMerged(
    WebworkDocument merged, {
    String label = webworkMergeLabel,
  }) {
    if (merged.rootId != rootId) {
      throw ArgumentError.value(merged.rootId, 'merged',
          'A merge result for root $rootId has a different root');
    }
    const origin = WebworkChangeOrigin.merge;
    runGroup(label, () {
      final before = _sections.keys.toSet();
      for (final section in merged._sections.values) {
        if (!before.contains(section.id)) {
          attachSection(section.clone(), label: label, origin: origin);
        }
      }
      for (final section in merged._sections.values) {
        if (before.contains(section.id)) {
          _mergeSectionState(_sections[section.id]!, section, label);
        }
      }
      for (final id in before) {
        if (!merged._sections.containsKey(id)) {
          detachSection(id, label: label, origin: origin);
        }
      }
      final groups = {
        ..._preferences.groupNames,
        ...merged._preferences.groupNames,
      };
      for (final group in groups) {
        _setPreferenceGroup(group, merged._preferences[group], label, origin);
      }
      for (final id in _conflicts.keys.toList()) {
        if (!merged._conflicts.containsKey(id)) {
          resolveConflict(id, label: label, origin: origin);
        }
      }
      for (final record in merged._conflicts.values) {
        recordConflict(record.copyWith((s) => s.clone()), label: label, origin: origin);
      }
    });
    version = merged.version;
    assets.adoptAll(merged.assets);
  }

  /// Puts [theirs]'s fields, stamp and slots onto [mine], recording the
  /// inverse of each half that differed.
  ///
  /// The stamp is part of the state a merge settles — the next merge reads it
  /// to pick a winner — so a section whose fields agree and whose stamp does
  /// not still records its inverse, and an undo puts the old stamp back. It
  /// emits nothing for a stamp alone: no field a consumer reads changed.
  void _mergeSectionState(
    WebworkSection mine,
    WebworkSection theirs,
    String label,
  ) {
    const origin = WebworkChangeOrigin.merge;
    final fields = WebworkSectionEdit.capture(section: mine, label: label);
    if (!fields.matches(theirs) || mine.modified != theirs.modified) {
      _applySectionFields(
        mine,
        WebworkSectionEdit.capture(section: theirs, label: label),
      );
      _dirty = true;
      _record(fields);
      _emitFieldKinds(mine, fields, origin);
    }
    final slots = WebworkChildrenEdit.capture(parent: mine, label: label);
    if (!slots.matches(theirs)) {
      mine.applyChildren = theirs.children;
      _dirty = true;
      _record(slots);
      _emit(WebworkChangeEvent(
        sectionId: mine.id,
        kind: WebworkChangeKind.childrenChanged,
        origin: origin,
      ));
    }
  }

  void _emit(WebworkChangeEvent event) {
    _writes++;
    if (_ownWrites.isNotEmpty) {
      for (var g = Zone.current[_groupZone] as WebworkMutationGroup?;
          g != null;
          g = _asyncParents[g]) {
        final count = _ownWrites[g];
        if (count != null) _ownWrites[g] = count + 1;
      }
    }
    final id = event.sectionId;
    if (id != null &&
        event.isSectionScoped &&
        (event.origin == WebworkChangeOrigin.user ||
            event.origin == WebworkChangeOrigin.undo)) {
      _unsavedSections.add(id);
    }
    if (!_changes.isClosed) _changes.add(event);
  }

  /// Releases the change stream. A document that is closed emits nothing more.
  Future<void> dispose() => _changes.close();

  /// Resolves a `$ref` held by this document: internal refs against this
  /// document, external refs through [resolver] **relative to this document's
  /// own locator** there (format spec §4.1 — `../handbook.webwork` means the
  /// file beside this one's folder, not a workspace-wide key). Returns `null`
  /// when the target is unknown.
  WebworkSection? resolveRef(
    WebworkRef ref, {
    WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  }) {
    if (ref.isInternal) return _sections[ref.sectionId];
    return resolver
        .documentFrom(this, ref.documentLocator!)
        ?._sections[ref.sectionId];
  }

  /// Resolves a `$ref` naming a dataset **record** (D25 §2.2) to the dataset
  /// section storing it and the record — the record counterpart of
  /// [resolveRef], resolved against the same document [resolveRef] would pick.
  ///
  /// Null when the target document is not loaded, when the id names a section
  /// (that is [resolveRef]'s answer), or when no stored record has it. The two
  /// are separate entry points on purpose: [resolveRef] is the section path
  /// every walk, embed and render takes, and widening its answer would hand
  /// each of them a record none of them can place.
  WebworkRecordRef? resolveRecordRef(
    WebworkRef ref, {
    WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  }) {
    final target = ref.isInternal
        ? this
        : resolver.documentFrom(this, ref.documentLocator!);
    if (target == null || target._sections.containsKey(ref.sectionId)) {
      return null;
    }
    return webworkFindRecord(target._sections.values, ref);
  }

  /// Deep copy of the whole document. The copy owns its own sections and has
  /// no recorder — a clone is a value, not a session.
  WebworkDocument clone() {
    final copy = WebworkDocument(
      rootId: rootId,
      formatVersion: formatVersion,
      version: version,
      preferences: _preferences.clone(),
      sections: {
        for (final e in _sections.entries) e.key: e.value.clone(),
      },
    );
    // Copied silently rather than through [adoptConflicts]: a clone has no
    // listeners yet, and a copy is not a transition anyone observed.
    for (final record in _conflicts.values) {
      copy._conflicts[record.key] = record.copyWith((s) => s.clone());
    }
    copy._partLoadErrors.addAll(_partLoadErrors);
    // Shared, not duplicated: an asset is immutable bytes under its own hash,
    // so the copy can name the same objects without either side seeing the
    // other change.
    copy.assets.adoptAll(assets);
    return copy;
  }
}

// ── the draft path ────────────────────────────────────────────────────────
//
// Three free functions, one per field a content codec or an editor writes.
// Each routes to the owning document's §2.3 operation when the section has an
// owner, and writes the section directly when it does not.
//
// **The second branch is the seam's boundary, not a hole in it.** A section
// with no owner is a *draft*: no index holds it, no view renders it, no undo
// stack can reach it, and there is no stream on which an event could be
// missed. Building a section and then filling its body through the type's own
// codec is the normal construction idiom — `WebworkSection(...)` followed by
// `codec.storeListInSection(...)` — and forcing those callers to attach first
// would mean publishing a half-built section to every subscriber, which is the
// opposite of what seam S8 exists for.
//
// Keeping the choice **here** is the point. It is one decision in one place
// rather than a rule that each of the nine content codecs, the two AI
// appliers and the iCalendar importer re-derives — and it is what lets
// `tool/package_seams.dart` keep the apply-hand's allow-list at two files.

/// Writes [content] into [section]'s body (§2.3 `updateContent`).
///
/// Returns the inverse, or null when the body was already what it is being set
/// to. See the note above for the owner/draft split.
WebworkSectionEdit? webworkWriteContent(
  WebworkSection section,
  Map<String, Object?> content, {
  String label = 'Edit content',
  WebworkChangeOrigin origin = WebworkChangeOrigin.user,
}) {
  final document = section.document;
  if (document != null) {
    return document.updateContent(
      section.id,
      content,
      label: label,
      origin: origin,
    );
  }
  return _writeDraftFields(
    section,
    label,
    (draft) => draft.applyContent = content,
  );
}

/// Writes [categories] onto [section] (§2.3 `updateCategories`).
WebworkSectionEdit? webworkWriteCategories(
  WebworkSection section,
  List<String> categories, {
  String label = 'Edit categories',
  WebworkChangeOrigin origin = WebworkChangeOrigin.user,
}) {
  final document = section.document;
  if (document != null) {
    return document.updateCategories(
      section.id,
      categories,
      label: label,
      origin: origin,
    );
  }
  return _writeDraftFields(
    section,
    label,
    (draft) => draft.applyCategories = categories,
  );
}

/// Replaces [section]'s child-slot list (§2.3 `setChildren`).
///
/// Returns the inverse, or null when the list was already equal. Unlike the
/// two field writers this yields a [WebworkChildrenEdit], because structure
/// and fields have separate inverses (see [WebworkMutation]).
WebworkChildrenEdit? webworkWriteChildren(
  WebworkSection section,
  List<WebworkChild> children, {
  String label = 'Edit children',
  WebworkChangeOrigin origin = WebworkChangeOrigin.user,
}) {
  if (_sameChildren(section.children, children)) return null;
  final inverse = WebworkChildrenEdit.capture(parent: section, label: label);
  final document = section.document;
  if (document != null) {
    document.setChildren(section.id, children, label: label, origin: origin);
    return inverse;
  }
  section.applyChildren = children;
  section.applyModified = DateTime.now();
  return inverse;
}

/// Restores a captured field state onto [section] — the read of the two field
/// writers above, and the one undo path a holder of a bare section can use.
///
/// The owner/draft split is the same one the writers make, and for the same
/// reason: a draft's inverse has no document to be restored *into*, and
/// [WebworkSectionEdit.undo] resolves its target by id.
void webworkUndoSectionEdit(WebworkSection section, WebworkSectionEdit edit) {
  final document = section.document;
  if (document != null) {
    edit.undo(document);
    return;
  }
  _applySectionFields(section, edit);
}

WebworkSectionEdit? _writeDraftFields(
  WebworkSection section,
  String label,
  void Function(WebworkSection section) apply,
) {
  final inverse = WebworkSectionEdit.capture(section: section, label: label);
  apply(section);
  if (inverse.matches(section)) return null;
  section.applyModified = DateTime.now();
  return inverse;
}

/// Puts a captured field state back onto [section], stamp included.
///
/// Unconditional, even when the fields already match: a stamp bump with no
/// field change is exactly what an aborted write leaves behind, and the caller
/// restoring a captured state is entitled to the stamp back too.
void _applySectionFields(WebworkSection section, WebworkSectionEdit edit) {
  section.applyHeadline = edit.previousHeadline;
  section.applyType = edit.previousType;
  section.applyCategories = edit.previousCategories;
  section.applyContent = edit.previousContent;
  section.applyPresentation = edit.previousPresentation;
  section.applyTemplate = edit.previousTemplate;
  section.applySource = edit.previousSource;
  section.applyModified = edit.previousModified;
}

/// Result of stripping password sections for a plaintext (YAML) save.
class WebworkPasswordStripResult {
  final WebworkDocument document;

  /// One human-readable warning per stripped password section; the bundle
  /// store lists these in the manifest (`warnings:`).
  final List<String> warnings;

  const WebworkPasswordStripResult({required this.document, required this.warnings});
}

/// Removes all [WebworkSectionType.password] sections (P7: passwords are
/// KDBX-only) and every child reference to them, returning the cleaned
/// document plus one listed warning per stripped section.
///
/// Built by construction rather than by mutation: the result is an export
/// artefact nobody edits, and running it through the §2.3 API would produce a
/// stream of events and inverses for a document that has no consumers and no
/// undo stack.
/// The headline a strip warning names, or null for a warning of another kind.
///
/// The warning is the manifest's own sentence and is kept whole. This reads
/// the one part a notice repeats.
String? webworkStrippedHeadline(String warning) =>
    RegExp(r'^Password section \S+ \("(.*)"\) was stripped').firstMatch(warning)?[1];

WebworkPasswordStripResult webworkStripPasswordSections(WebworkDocument doc) {
  final removedIds = {
    for (final section in doc.sections.values)
      if (webworkWithholdsPasswordContent(section)) section.id,
  };
  final kept = <String, WebworkSection>{};
  for (final section in doc.sections.values) {
    if (removedIds.contains(section.id)) continue;
    final copy = section.clone();
    final survivors = [
      for (final child in copy.children)
        if (!(child.ref.isInternal && removedIds.contains(child.ref.sectionId)))
          child,
    ];
    kept[copy.id] = survivors.length == copy.children.length
        ? copy
        : WebworkSection(
            id: copy.id,
            headline: copy.headline,
            type: copy.type,
            categories: copy.categories,
            content: copy.content,
            children: survivors,
            created: copy.created,
            modified: copy.modified,
            presentation: copy.presentation,
            template: copy.template,
            source: copy.source,
          );
  }
  final stripped = WebworkDocument(
    rootId: doc.rootId,
    formatVersion: doc.formatVersion,
    version: doc.version,
    preferences: doc.preferences.clone(),
    sections: kept,
  )..assets.adoptAll(doc.assets);
  final warnings = [
    for (final id in removedIds)
      'Password section $id ("${doc.sections[id]!.headline}") was stripped: '
          'password sections are KDBX-only and cannot be stored in a '
          'plaintext YAML bundle.',
  ];
  return WebworkPasswordStripResult(document: stripped, warnings: warnings);
}

/// Whether two §8.4 records say the same thing: one section, one stored
/// loser, and the same retained state (fields, slots and stamp).
bool _sameRecord(TomConflictRecord<WebworkSection> a, TomConflictRecord<WebworkSection> b) {
  if (a.key != b.key || a.loser != b.loser) return false;
  final x = a.retained;
  final y = b.retained;
  if (x == null || y == null) return x == null && y == null;
  return x.id == y.id &&
      x.modified == y.modified &&
      _sameChildren(x.children, y.children) &&
      WebworkSectionEdit.capture(section: x, label: '').matches(y);
}

bool _sameChildren(List<WebworkChild> a, List<WebworkChild> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
