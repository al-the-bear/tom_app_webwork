import 'package:tom_forge_core/tom_forge_undo.dart';

import '../collaboration/annotation_edit.dart';
import 'document.dart';
import 'mutation.dart';

/// The D2 §7 undo history for one document.
///
/// §7 says to **reuse the `tom_forge_core` contract rather than define one**,
/// so this is not a stack: it is a [WebworkMutationRecorder] that turns the
/// inverses a document already computes into [UndoEntry] values and hands them
/// to a [ForgeUndoManager]. Everything a consumer asks of a history — `undo()`,
/// `redo()`, the `canUndo`/`canRedo` listenables, the `onUndoEvent` stream,
/// composite grouping, the entry budget — is the manager's, unchanged, so a
/// Forge-hosted editor and the standalone shell read the same interface.
///
/// What is Webwork's, and what this class exists for, is the **redo**.
/// [WebworkMutation] has an inverse and no forward form, deliberately: an edit's
/// forward form is the edit, which has already happened, and storing it twice
/// would mean two encodings of one fact. The redo is instead *derived* — undoing
/// through the §2.3 API produces inverses of its own, and those are exactly the
/// steps that re-apply the edit. [WebworkDocument.captureInverses] collects
/// them; this class alternates.
///
/// The consequence is that undo and redo are literally the same call
/// ([_Reversible.flip]), which is the property that keeps a redo of a redo
/// honest without a second code path to keep in step with the first.
///
/// ## Scope
///
/// One stack per open document, held for the session. §7 makes the history
/// **in-session only and never persisted**, and explicitly makes it span saves:
/// [WebworkDocument.markClean] does not touch this, so undoing past a save
/// re-dirties the document (§8.1) — which follows for free, because an undo is
/// performed through the ordinary mutation API and every mutation sets `dirty`.
class WebworkUndoStack implements WebworkMutationRecorder {
  /// The document this history belongs to.
  final WebworkDocument document;

  /// The reused §7 contract. Exposed rather than re-wrapped: a consumer that
  /// wants `canUndo` wants Forge's listenable, not a copy of it that can drift.
  final DefaultUndoManager manager;

  /// Binds a fresh history to [document], installing itself as the document's
  /// [WebworkDocument.recorder].
  ///
  /// Installing in the constructor rather than leaving it to the caller is the
  /// point of the type: a stack that is not the document's recorder records
  /// nothing, and would fail silently rather than loudly.
  WebworkUndoStack(this.document, {DefaultUndoManager? manager})
      : manager = manager ?? DefaultUndoManager() {
    document.recorder = this;
  }

  bool get canUndo => manager.undoCount > 0;
  bool get canRedo => manager.redoCount > 0;

  int get undoCount => manager.undoCount;
  int get redoCount => manager.redoCount;

  /// Undoes the newest entry, or does nothing when the history is empty.
  Future<void> undo() => manager.undo();

  /// Re-applies the newest undone entry, or does nothing when there is none.
  Future<void> redo() => manager.redo();

  /// Drops the whole history — a document being closed, or replaced wholesale.
  ///
  /// Not called on save: §7 makes the history span saves, and a stack cleared
  /// at every save is a stack that is empty whenever a user reaches for it.
  void clear() => manager.clear();

  /// Receives a completed top-level inverse from [document] (S8: the document
  /// computes inverses, something else keeps them).
  ///
  /// An empty group never gets here — [WebworkDocument.endGroup] drops those —
  /// so every entry pushed is an entry that will visibly do something.
  @override
  void record(WebworkMutation mutation) {
    final reversible = _Reversible(document, mutation);
    manager.push(UndoEntry(
      label: mutation.label,
      undo: reversible.flip,
      redo: reversible.flip,
    ));
  }

  /// Receives the reversal of a **collaboration** write (D11 §3).
  ///
  /// The second producer into this one manager, and the whole of what D11
  /// asked for. An annotation is not in the document, so it cannot arrive
  /// through [record] — but a user reaching for undo wants the last thing they
  /// did, not the last thing they did *to the document*, and two histories
  /// would need an ordering between them that neither could see. One manager
  /// has that ordering already.
  ///
  /// The entry is bound to the document whose panel authored it. A folder
  /// serves several documents (D11 §1.1) and the store is shared between them,
  /// but the *gesture* happened in one document's pane, so that is where its
  /// reversal belongs.
  void recordAnnotation(WebworkAnnotationEdit edit) {
    final reversible = _ReversibleAnnotation(edit);
    manager.push(UndoEntry(
      label: edit.label,
      undo: reversible.flip,
      redo: reversible.flip,
    ));
  }

  /// Detaches from [document] and releases the manager's listenables.
  ///
  /// Clears [WebworkDocument.recorder] only when it is still this stack: a
  /// document whose history has already been replaced is not one this instance
  /// may silence.
  void dispose() {
    if (identical(document.recorder, this)) document.recorder = null;
    manager.dispose();
  }
}

/// One history entry's mutable state: the mutation that the *next* application
/// will perform, in whichever direction that turns out to be.
///
/// [UndoEntry] holds two fixed closures, but a Webwork redo does not exist
/// until the undo has run — so the two closures are the same closure over this
/// cell, and the cell swaps its own contents each time.
class _Reversible {
  final WebworkDocument document;
  WebworkMutation _current;

  _Reversible(this.document, this._current);

  /// Applies [_current] and keeps what that produced as the way back.
  ///
  /// The captured group replays **newest-first** while the inverses were
  /// collected in application order, so re-applying it walks them forward —
  /// which is why no reversal appears anywhere in this file.
  Future<void> flip() async {
    final label = _current.label;
    _current = document.captureInverses(label, () => _current.undo(document));
  }
}


/// [_Reversible] for an annotation: the same cell, and the same one call for
/// both directions.
///
/// Simpler than the document's, because a [WebworkAnnotationEdit] already
/// carries both sides — there is nothing to re-derive, so `flip` is the swap
/// the edit itself performs.
class _ReversibleAnnotation {
  WebworkAnnotationEdit _current;

  _ReversibleAnnotation(this._current);

  Future<void> flip() async {
    _current = await _current.undo();
    await _current.store.flush();
  }
}
