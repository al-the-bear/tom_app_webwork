import '../collaboration/annotation_edit.dart';
import '../collaboration/annotation_store.dart';
import '../ical/icalendar.dart';
import '../query/index_contract.dart';
import 'annotation.dart';
import 'board.dart';
import 'collaboration.dart';
import 'change_event.dart';
import 'document.dart';
import 'mutation.dart';
import 'section.dart';
import 'section_index_target.dart';
import 'todo.dart';
import 'todo_list.dart';

/// The inverse of one write through [WebworkTodoIndex] (D8 §3.3).
///
/// Two origins mean two inverses, and there is no honest way to collapse them
/// into one. A section item's inverse is a **section body** — the existing
/// [WebworkSectionEdit], which is the single encoding every in-place editor
/// already emits — while a collaboration todo has no body at all: its inverse
/// is the previous annotation, restored through the store. So this is a union
/// *over* the existing encoding rather than a replacement for it, and
/// [contentEdit] hands the section variant's [WebworkSectionEdit] straight
/// back, for the one caller that needs to know whether a write reached a
/// *body* — the document's recorder already holds it either way.
sealed class WebworkTodoEdit {
  /// A short, user-facing label — one per undo group.
  final String label;

  /// The todo that was written.
  final String todoId;

  /// The section the todo lives in (C3 body) or is anchored on (sidecar).
  final String sectionId;

  const WebworkTodoEdit({
    required this.label,
    required this.todoId,
    required this.sectionId,
  });

  WebworkIndexSource get source;

  /// The section-body inverse, or null when the write touched no body.
  WebworkSectionEdit? get contentEdit => null;

  /// Restores the todo to its pre-write value **in its own origin store**.
  ///
  /// Deliberately not "restore the index": the index is derived, so undoing a
  /// write means undoing it where the write landed and rebuilding from there.
  Future<void> undo();

  @override
  String toString() => 'WebworkTodoEdit($label on ${source.name} $todoId)';
}

/// The inverse of a write to a C3 section body.
final class WebworkSectionTodoEdit extends WebworkTodoEdit {
  /// The section that was written — held because [WebworkSectionEdit.undo]
  /// restores *into* a section and the index's own entries are snapshots.
  final WebworkSection section;

  @override
  final WebworkSectionEdit contentEdit;

  WebworkSectionTodoEdit({
    required this.section,
    required this.contentEdit,
    required super.todoId,
  }) : super(label: contentEdit.label, sectionId: section.id);

  @override
  WebworkIndexSource get source => WebworkIndexSource.section;

  @override
  Future<void> undo() async => webworkUndoSectionEdit(section, contentEdit);
}

/// The inverse of a write to a collaboration bucket.
///
/// A thin wrapper around the **D11 §3.5 reversal** rather than a second
/// implementation of one. It used to hold the previous annotation and call
/// `store.updateTodo` itself, which made this file an authoring path of its own
/// — the one exemption seam S8-A carried that was genuinely authoring — and
/// made the reversal one-directional: it restored, and produced nothing to
/// restore *from*, so a write reached through the index could be undone but
/// never redone.
final class WebworkCollaborationTodoEdit extends WebworkTodoEdit {
  WebworkAnnotationEdit _edit;

  WebworkCollaborationTodoEdit({
    required WebworkAnnotationEdit edit,
    required super.sectionId,
    required super.label,
  }) : _edit = edit,
       super(todoId: edit.annotationId);

  /// The reversal to hand to `WebworkUndoStack.recordAnnotation`.
  ///
  /// Carries payload **and** envelope together, because
  /// [WebworkAnnotationEnvelope.editedAt] moves on every write and D11 §7.2
  /// merges on that stamp: restoring the payload while leaving a newer
  /// `updated` behind would make an undone edit win a later merge against the
  /// value it was undone back to.
  ///
  /// A caller records this **or** calls [undo]; never both. Each flips its own
  /// copy of the direction, so driving the same write from two places leaves
  /// them disagreeing about which way is back.
  WebworkAnnotationEdit get annotationEdit => _edit;

  @override
  WebworkIndexSource get source => WebworkIndexSource.collaboration;

  /// Applies the reversal and keeps what it produced, so calling this twice is
  /// undo-then-redo — the same one-code-path shape `WebworkUndoStack` uses, so
  /// a redo cannot drift from the undo it mirrors.
  @override
  Future<void> undo() async => _edit = await _edit.undo();
}

/// Aggregates C3 `todo` sections and the §6.1 collaboration sidecar into one
/// queryable set (D8 §3.3) — the model behind the Boards-panel todo list.
///
/// It exposes the **full shared field set** (§2.2), `estimate`, `tags`, and
/// `dependencies` included, so D19 (milestone dates) and D20 (DeepWork slot
/// planning) read one model with no adapter. It deliberately carries no
/// store-local fields: DeepWork's `context` and `actualTime` stay on the
/// DeepWork record.
///
/// Entry order is **stored order** — section items in body order, then
/// anchored todos — because the C3 body order is the user's display order and
/// the index must not silently re-rank it. Callers that want a different
/// ranking sort the result themselves.
///
/// ## Writing through (§3.3)
///
/// The index is also the **one write path** for a todo whose origin the caller
/// should not have to know: [apply] (and the [setStatus] / [setPriority] /
/// [toggleDone] conveniences built on it) route by [WebworkIndexEntry<WebworkTodo>.source] —
/// a section item through the section body, an anchored todo through
/// [WebworkAnnotationStore] — and return the matching [WebworkTodoEdit].
///
/// The index itself stays **derived**, and that is the property [applyEvent]
/// is careful not to break. A write goes to the origin store and touches
/// nothing here; convergence is a *reaction to the §8.2 event the write
/// produced*, and what it does is **re-read the section from the document** —
/// never patch an entry from the mutation. Patching would give two
/// representations of the same fact, and the moment one write path forgot to
/// patch, the panel and the file would disagree with nothing to say which was
/// right.
///
/// ## One contract, two halves
///
/// The expensive half is parsing a C3 body: [WebworkTodoCodec.listFromSection]
/// turns stored maps into [WebworkTodo] objects, and a panel rebuilt on every
/// keystroke was doing that for every todo section of every open document.
/// That is what [applyEvent] converges — one section re-parsed per event
/// instead of all of them per frame.
///
/// The anchored half costs no parsing, so caching it buys nothing on its own.
/// It is cached anyway, and converged by [applyAnnotationChange], because the
/// alternative is an index whose **two halves answer differently**: a section
/// write invisible until its event arrives, an anchored write visible the
/// instant it lands. One index with two freshness rules is a thing every
/// consumer has to know about and one of them will not.
/// A todo's own property [key], or null when it is unset or not a todo's.
///
/// The one place a todo's fields are given their property names. The index
/// answers `valueOf` with it and the board's item lookup reads the same
/// function, so `status` cannot mean the wire name in one and the enum in
/// the other.
Object? webworkTodoProperty(WebworkTodo todo, String key) => switch (key) {
      'id' => todo.id,
      'title' => todo.title,
      'description' => todo.description,
      WebworkMatchCondition.keyStatus => todo.status.wire,
      WebworkMatchCondition.keyPriority => todo.priority?.wire,
      WebworkMatchCondition.keyDue => todo.due,
      'estimate' => todo.estimate,
      webworkTodoTagsProperty => todo.tags,
      'dependencies' => todo.dependencies,
      _ => null,
    };

class WebworkTodoIndex with WebworkIndexQuery<WebworkTodo> {
  static const _codec = WebworkTodoCodec();

  /// The sections this index covers, in the order they were given — which is
  /// the document's own order, and therefore the user's display order.
  final List<WebworkSection> _sections;

  /// Parsed C3 bodies, by section id. Only `todo` sections appear.
  final Map<String, List<WebworkTodo>> _items;

  /// Anchored todos by the section they are anchored on, in the store's own
  /// `allSections()` order — kept as an ordered map so a converged bucket
  /// does not jump to the end of the list.
  final Map<String, List<WebworkTodo>> _anchored;

  final WebworkAnnotationStore? _annotations;
  final String? _author;
  final DateTime Function() _clock;

  WebworkTodoIndex._(
    this._sections,
    this._items,
    this._anchored,
    this._annotations,
    this._author,
    this._clock,
  );

  late final WebworkIndexSections _sectionFacts = WebworkIndexSections(
    () => _sections,
  );

  /// The todo's own fields by their D8 §2.1 names, and the two section
  /// facets. `status` and `priority` answer their wire names, which is what
  /// the §5.2 grammar compares.
  @override
  Set<String> get properties => const {
    ...WebworkIndexSections.properties,
    'id',
    'title',
    'description',
    WebworkMatchCondition.keyStatus,
    WebworkMatchCondition.keyPriority,
    WebworkMatchCondition.keyDue,
    'estimate',
    'tags',
    'dependencies',
  };

  @override
  Object? valueOf(WebworkIndexEntry<WebworkTodo> entry, String key) =>
      !_sectionFacts.answersFor(entry.sectionId)
          ? null
          : webworkTodoProperty(entry.payload, key) ??
              _sectionFacts.valueOf(entry.sectionId, key);

  /// Every aggregated todo: section items in body order, then anchored todos.
  ///
  /// Computed rather than stored — see the class doc. The parses behind it are
  /// cached, so this walks and wraps but never re-reads a body.
  @override
  List<WebworkIndexEntry<WebworkTodo>> get entries {
    final out = <WebworkIndexEntry<WebworkTodo>>[];
    for (final section in _sections) {
      for (final item in _items[section.id] ?? const <WebworkTodo>[]) {
        out.add(
          WebworkIndexEntry<WebworkTodo>(
            payload: item,
            id: item.id,
            sectionId: section.id,
            source: WebworkIndexSource.section,
          ),
        );
      }
    }
    for (final bucket in _anchored.entries) {
      for (final todo in bucket.value) {
        out.add(
          WebworkIndexEntry<WebworkTodo>(
            payload: todo,
            id: todo.id,
            sectionId: bucket.key,
            source: WebworkIndexSource.collaboration,
          ),
        );
      }
    }
    return out;
  }

  /// The entries as iCalendar export components, each carrying the section it
  /// belongs to or is anchored on — what [WebworkEventIndex.toICalEvents] is
  /// for appointments.
  List<WebworkICalTodo> toICalTodos() => [
    for (final e in entries)
      WebworkICalTodo(todo: e.payload, sectionId: e.sectionId),
  ];

  /// Builds the index from the open documents' todo [sections] and the
  /// folder's [annotations] store (if present).
  ///
  /// [annotations] is the D11 §3 interface, not a [WebworkCollaboration]: the
  /// index must aggregate a GitHub-Issues-backed folder exactly as it does a
  /// sidecar one (D11 §8), and taking the content type instead would have made
  /// the backend visible to every consumer.
  ///
  /// The store must already be loaded — `allSections()` is read-through and
  /// synchronous by contract, and an index that awaited a fetch could not be
  /// rebuilt synchronously from a change event.
  ///
  /// [author] and [clock] are the **write-side** inputs: the D11 §1.3 envelope
  /// records who edited an anchored todo and when. A null [author] keeps the
  /// annotation's existing author, which is the honest default while the shell
  /// has no signed-in identity to offer.
  factory WebworkTodoIndex.build({
    List<WebworkSection> sections = const [],
    WebworkAnnotationStore? annotations,
    String? author,
    DateTime Function()? clock,
  }) => WebworkTodoIndex._(
    [...sections],
    {
      for (final section in sections)
        if (section.type == WebworkSectionType.todo)
          section.id: _codec.listFromSection(section).items,
    },
    {
      if (annotations != null)
        for (final bucket in annotations.allSections())
          bucket.key: [for (final t in bucket.value.todos) t.todo],
    },
    annotations,
    author,
    clock ?? DateTime.now,
  );

  /// A fresh index over the same origins, re-parsing every body.
  ///
  /// The **un-followed** path: an index nobody is feeding §8.2 events to has
  /// no other way to see a write, which is the case for a short-lived index
  /// built to route one write by id and for a caller with no stream in reach.
  /// A held index converges through [applyEvent] instead and never needs this.
  WebworkTodoIndex rebuild() => WebworkTodoIndex.build(
    sections: _sections,
    annotations: _annotations,
    author: _author,
    clock: _clock,
  );

  // ── §8.2 convergence ────────────────────────────────────────────────────

  /// Folds one §8.2 event into this index, re-reading the affected section
  /// from [document].
  ///
  /// Returns whether anything about the index could have changed, so a holder
  /// can decide whether to repaint without diffing the result.
  ///
  /// Which events matter, and where to look, is
  /// [webworkSectionIndexTarget]'s — shared with `WebworkEventIndex`, because
  /// that half is identical between them and is the half that is subtle.
  ///
  /// **Re-reads rather than patches.** The event says *which* section changed
  /// and nothing about what it now contains; the section is the authority, and
  /// asking it is what keeps the index derived. That also makes the three
  /// interesting cases fall out rather than needing to be enumerated: a
  /// section that stopped being a `todo` section loses its items, one that
  /// became a `todo` section gains them, and a section whose items were
  /// rewritten wholesale is simply re-parsed.
  bool applyEvent(WebworkChangeEvent event, WebworkDocument document) {
    final target = webworkSectionIndexTarget(event, document);
    if (target == null) return false;
    final id = target.id;
    final section = target.section;
    if (section == null) {
      // `_sections` is what [entries] walks, so it alone decides whether this
      // changed anything; dropping the parse is housekeeping that keeps a long
      // session from retaining the bodies of sections it has deleted.
      _items.remove(id);
      final before = _sections.length;
      _sections.removeWhere((s) => s.id == id);
      return _sections.length != before;
    }

    if (!_sections.any((s) => s.id == id)) {
      // Appended, which is where `document.sections` puts a new section too —
      // it is insertion-ordered, so this keeps the two agreeing about order.
      _sections.add(section);
    }

    if (section.type != WebworkSectionType.todo) {
      return _items.remove(id) != null;
    }
    _items[id] = _codec.listFromSection(section).items;
    return true;
  }

  /// Re-reads the anchored half from the store.
  ///
  /// The counterpart of [applyEvent] for D11, and deliberately **wholesale**
  /// where that one is per-section. `allSections()` is a read-through over
  /// buckets already in memory, so re-reading every bucket costs no parsing —
  /// which makes a per-change variant complexity with no payoff, and would
  /// oblige the holder to take a second subscription to a stream the D11
  /// controller is already listening to.
  bool refreshAnnotations() {
    final annotations = _annotations;
    if (annotations == null) return false;
    _anchored
      ..clear()
      ..addEntries(
        annotations.allSections().map(
          (bucket) => MapEntry(bucket.key, [
            for (final t in bucket.value.todos) t.todo,
          ]),
        ),
      );
    return true;
  }

  /// The D11 store this index reads its anchored half from, if any.
  ///
  /// Exposed because a folder's store arrives **after** its documents open —
  /// the D11 §4.2 form choice is a storage read — so a holder has to be able
  /// to notice that the store it built against is not the one now serving the
  /// folder, and rebuild rather than refresh.
  WebworkAnnotationStore? get annotationStore => _annotations;

  /// Entries in the done group (`completed` / `cancelled`).
  Iterable<WebworkIndexEntry<WebworkTodo>> get done =>
      entries.where((e) => e.payload.isDone);

  /// Entries outside the done group.
  Iterable<WebworkIndexEntry<WebworkTodo>> get open =>
      entries.where((e) => !e.payload.isDone);

  /// Entries carrying [tag] — the facet D19 projects milestone membership on.
  Iterable<WebworkIndexEntry<WebworkTodo>> withTag(String tag) =>
      entries.where((e) => e.payload.tags.contains(tag));

  /// The entry for todo [id], or null. Todo ids are unique across the index:
  /// they are the annotation anchor `blockId` and the board anchor qualifier.
  WebworkIndexEntry<WebworkTodo>? byId(String id) {
    for (final entry in entries) {
      if (entry.payload.id == id) return entry;
    }
    return null;
  }

  // ── §3.3 write-through ──────────────────────────────────────────────────

  /// Applies [mutate] to todo [todoId] in **its own origin store**, returning
  /// the inverse as one undo group.
  ///
  /// [mutate] receives a draft that is already detached from the store, so it
  /// may edit freely; whether that draft is a freshly parsed body item or a
  /// copy of an annotation payload is the routing's business, not the
  /// caller's. A caller that wants two facets changed by one user action
  /// (the §7.1 drop derives both `status` and `priority`) sets both in one
  /// closure — one call is one group.
  ///
  /// Returns **null when the write changed nothing** — setting a status to the
  /// status it already has, which a UI does routinely. That is the same
  /// convention the D2 §2.3 API uses (`updateContent` and its siblings all
  /// return a nullable inverse), and it is load-bearing rather than tidy on
  /// both routes. A section write that changed nothing leaves `modified` alone
  /// and records nothing, so an inverse for it would be an undo entry that
  /// reverses a write nobody made. A **collaboration** write is worse: the
  /// envelope's `updated` stamp is what D11 §7.2 merges on, so bumping it for a
  /// no-op would let a device win a merge it should have lost by touching a
  /// todo and changing nothing.
  ///
  /// Throws [StateError] when [todoId] is not in this index, or when the entry
  /// names an origin the index can no longer reach.
  Future<WebworkTodoEdit?> apply(
    String todoId,
    void Function(WebworkTodo draft) mutate, {
    required String label,
  }) {
    final entry = _requireEntry(todoId);
    return switch (entry.source) {
      WebworkIndexSource.section => _writeSection(entry, mutate, label),
      WebworkIndexSource.collaboration => _writeCollaboration(
        entry,
        mutate,
        label,
      ),
    };
  }

  /// Sets [todoId]'s status, wherever it is stored.
  Future<WebworkTodoEdit?> setStatus(String todoId, WebworkTodoStatus status) =>
      apply(todoId, (draft) => draft.status = status, label: 'Set status');

  /// Sets [todoId]'s priority (null clears it), wherever it is stored.
  Future<WebworkTodoEdit?> setPriority(
    String todoId,
    WebworkTodoPriority? priority,
  ) => apply(
    todoId,
    (draft) => draft.priority = priority,
    label: 'Set priority',
  );

  /// The D8 §4 checkbox action: `not-started` ↔ `completed`, and nothing else.
  ///
  /// Ticking a `blocked` item completes it; un-ticking any done item reopens it
  /// as `not-started`. The other three statuses are reached from the row menu,
  /// which is why this is a named operation rather than a `setStatus` call the
  /// checkbox has to spell out — and why its labels read as the user's action.
  Future<WebworkTodoEdit?> toggleDone(String todoId) {
    final done = _requireEntry(todoId).payload.isDone;
    return apply(
      todoId,
      (draft) => draft.status = done
          ? WebworkTodoStatus.notStarted
          : WebworkTodoStatus.completed,
      label: done ? 'Reopen todo' : 'Complete todo',
    );
  }

  WebworkIndexEntry<WebworkTodo> _requireEntry(String todoId) {
    final entry = byId(todoId);
    if (entry == null) {
      throw StateError('No todo "$todoId" in this index');
    }
    return entry;
  }

  Future<WebworkTodoEdit?> _writeSection(
    WebworkIndexEntry<WebworkTodo> entry,
    void Function(WebworkTodo draft) mutate,
    String label,
  ) async {
    final section = _sections.where((s) => s.id == entry.sectionId).firstOrNull;
    if (section == null) {
      throw StateError(
        'Section "${entry.sectionId}" is no longer among the indexed '
        'sections, so todo "${entry.payload.id}" cannot be written',
      );
    }
    final list = _codec.listFromSection(section);
    final item = list.byId(entry.payload.id);
    if (item == null) {
      throw StateError(
        'Todo "${entry.payload.id}" is no longer in section "${section.id}"',
      );
    }
    mutate(item);
    // The inverse comes back **from the write**, never captured here
    // beforehand. The write goes through the type's codec into
    // `webworkWriteContent`, which routes to the owning document's §2.3
    // `updateContent` — so the inverse, the `modified` bump, the dirty flag,
    // the §8.2 event and the recorder entry are all the API's, computed once.
    // A capture taken here would be a second encoding of the same inverse, and
    // the moment the two disagreed only one of them would be the truth.
    //
    // **Null is passed straight through**, and that is the change `woneprpc19`
    // made: the API already answers "nothing changed" with null, and
    // synthesising an inverse to satisfy a non-null return type meant handing a
    // caller an undo entry for a write that never happened. §3.3 promises one
    // write path, not one edit object per call.
    final undo = _codec.storeListInSection(section, list, label: label);
    if (undo == null) return null;
    return WebworkSectionTodoEdit(
      section: section,
      contentEdit: undo,
      todoId: entry.payload.id,
    );
  }

  Future<WebworkTodoEdit?> _writeCollaboration(
    WebworkIndexEntry<WebworkTodo> entry,
    void Function(WebworkTodo draft) mutate,
    String label,
  ) async {
    final store = _annotations;
    if (store == null) {
      throw StateError(
        'This index was built without an annotation store, so '
        'collaboration todo "${entry.payload.id}" cannot be written',
      );
    }
    await store.loadSection(entry.sectionId);
    final previous = store
        .annotationsFor(entry.sectionId)
        .todos
        .where((t) => t.id == entry.payload.id)
        .firstOrNull;
    if (previous == null) {
      throw StateError(
        'Todo "${entry.payload.id}" is no longer anchored on '
        'section "${entry.sectionId}"',
      );
    }
    // A copy, not the stored payload: `annotationsFor` freezes the *lists*, not
    // the items in them, so editing in place would destroy the very value the
    // inverse is made of — and would skip the store's change event besides.
    final draft = previous.todo.copy();
    mutate(draft);
    // Written through the D11 §3.5 authoring path, not straight at the store's
    // mutator (seam S8-A). That is what gives this write an inverse the shell's
    // history can hold, and it is the same constructor the §8.1 panel uses — so
    // a status change made from the board and one made from the panel produce
    // the same reversal rather than two that resemble each other.
    //
    // `update` carries the no-op guard, and here it is not merely tidiness: the
    // envelope's `updated` stamp is what D11 §7.2 reconciles on, so writing an
    // unchanged todo would move this device ahead of a remote edit it never saw
    // — a merge won by touching something and changing nothing — and the
    // store's change event and the unit's dirty flag would follow it, costing a
    // sync cycle for a write with no content. It returns null for that, which
    // is why the "no longer anchored" case is checked above: this route owes
    // the caller a throw there, and a shared null would collapse the two.
    final edit = await WebworkTodoAnnotationEdit.update(
      store,
      entry.sectionId,
      previous.withTodo(draft),
      label: label,
      editedAt: _clock(),
      editor: _author,
    );
    if (edit == null) return null;
    return WebworkCollaborationTodoEdit(
      edit: edit,
      sectionId: entry.sectionId,
      label: label,
    );
  }
}
