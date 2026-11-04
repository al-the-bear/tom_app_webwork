import 'dart:async';

import 'package:tom_forge_core/tom_forge_undo.dart';

import '../collaboration/annotation_edit.dart';
import 'package:tom_basics/diagnostics.dart';
import 'document.dart';
import 'mutation.dart';

/// How many entries the D2 §7 history keeps, oldest dropped past it.
///
/// **A Webwork number, chosen from a measurement**, rather than the Forge
/// manager's default of 100 — which is plausible for a diagram editor and is
/// about one sentence here.
///
/// Measured through the real C1 editor: `appflowy_editor` does **not**
/// coalesce consecutive keystrokes, so ten character insertions are ten
/// transactions and ten entries. At that rate 100 entries is roughly twenty
/// seconds of typing, and a user who cannot undo the last half-minute of their
/// own work does not have a history. 1000 is about three minutes of continuous
/// typing, which is the span a person is plausibly still holding in their head.
///
/// **The memory it implies is stated rather than hoped for.** A
/// [WebworkSectionEdit] retains `previousContent` — the whole body as it was —
/// so N entries cost roughly N × the section's size. At a typical few-kilobyte
/// text body that is single-digit megabytes per open document; a pathological
/// hundred-kilobyte body costs proportionally more, and that is the limit of
/// what a *count* can promise. Bounding retained bytes instead would need a
/// size walk on every keystroke, which is a cost paid always to improve a case
/// that is rare.
///
/// **A group is one entry, and a group is bounded separately**: it keeps one
/// field edit per section, the first (`WebworkMutationGroup.add`). Without
/// that, a script run at its mutation budget made one entry hold hundreds of
/// megabytes, which no entry count can see; with it, a group costs one
/// previous body per section it touches. See `tool/measure_group_retention.dart`.
///
/// **Reaching it is silent, deliberately.** The obvious alternative — telling
/// the user the history was truncated — fires on *every* keystroke once the
/// bound is reached, because every subsequent write drops one more entry. A
/// notice that is permanently on is one the eye learns to skip, and it names
/// nothing the user can act on.
const webworkUndoHistoryDepth = 1000;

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
  /// Reports what a reversal could not do.
  ///
  /// Two findings arrive here, and they are different facts. A reversal that
  /// was applied but could not be **delivered** (D11 §7.3 keeps "what happened
  /// to the annotation" and "did it reach the backend" apart, and the §8.1
  /// panel records its edit before it flushes for that reason). And a
  /// reversal that was **refused** — the D2 §2.3 API throwing at a section a
  /// merge has since removed, or a store refusing the write. The first is
  /// reported from inside the entry and never escapes; the second escapes, on
  /// purpose: `DefaultUndoManager` keeps an entry whose application throws
  /// (that is the manager's guarantee, stated on it), a composite puts back
  /// what it had already reversed, so the step is left **whole and where it
  /// was**, and [undo]/[redo] catch the error here and report it. Pressing
  /// Undo again retries the whole step.
  ///
  /// The default **discards** rather than rethrows, on the D3 §7 rule the
  /// diagnostics port follows: forgetting to bind a sink must change what a
  /// build *reports*, never what it does.
  final void Function(TomDiagnosticNotice notice) onFailure;

  WebworkUndoStack(
    this.document, {
    DefaultUndoManager? manager,
    this.onFailure = _discardFailure,
  }) : manager =
           manager ?? DefaultUndoManager(maxEntries: webworkUndoHistoryDepth) {
    document.recorder = this;
    _seenSaves = document.saveCount;
    _savedAt = document.dirty ? null : this.manager.undoCount;
  }

  // ── The saved state (Forge's history contract) ──
  //
  // Dirty is measured against the saved state: undoing back to what was last
  // stored makes the document clean again, and undoing past it dirty. The
  // stack knows where that state is — the number of entries applied when the
  // last save landed — and marks the document level when an undo or redo
  // returns there. A save is noticed by the document's save count, at the
  // next step, which is the first moment the position can have moved since.

  /// How many entries were applied when the document last matched what is
  /// stored, or null when no position in the history does — the saved state
  /// was in a redo future that a new edit discarded, or was trimmed off.
  int? _savedAt;
  int _seenSaves = 0;

  void _noteSave() {
    if (document.saveCount == _seenSaves) return;
    _seenSaves = document.saveCount;
    _savedAt = manager.undoCount;
  }

  bool get canUndo => manager.undoCount > 0;
  bool get canRedo => manager.redoCount > 0;

  int get undoCount => manager.undoCount;
  int get redoCount => manager.redoCount;

  /// Undoes the newest entry, or does nothing when the history is empty.
  ///
  /// A step that cannot be reversed is left whole on the undo side and
  /// reported through [onFailure]; nothing is thrown, because the caller is a
  /// keypress and the report is the answer.
  Future<void> undo() => _apply(manager.undo, () => manager.nextUndoLabel);

  /// Re-applies the newest undone entry, or does nothing when there is none.
  Future<void> redo() => _apply(manager.redo, () => manager.nextRedoLabel);

  Future<void> _apply(
    Future<void> Function() step,
    String? Function() label,
  ) async {
    _noteSave();
    try {
      await step();
      if (manager.undoCount == _savedAt) document.markAtStoredState();
    } on WebworkReversalRefused catch (refused) {
      onFailure(refused.notice);
    } catch (error) {
      // Read after the failure: the entry is still on its stack, so the
      // manager names it.
      onFailure(
        webworkDocumentReversalNotice(label: label() ?? '', error: error),
      );
    }
  }

  /// Drops the whole history — a document being closed, or replaced wholesale.
  ///
  /// Not called on save: §7 makes the history span saves, and a stack cleared
  /// at every save is a stack that is empty whenever a user reaches for it.
  void clear() {
    manager.clear();
    _seenSaves = document.saveCount;
    _savedAt = document.dirty ? null : 0;
  }

  /// Receives a completed top-level inverse from [document] (S8: the document
  /// computes inverses, something else keeps them).
  ///
  /// An empty group never gets here — [WebworkDocument.endGroup] drops those —
  /// so every entry pushed is an entry that will visibly do something.
  @override
  void record(WebworkMutation mutation) {
    final reversible = _Reversible(document, mutation);
    final applied = _Applied(mutation.label, document.saveCount);
    _applied.add(applied);
    // Twice the history's depth: an entry the manager has dropped can no
    // longer change state, and one this old has been dropped.
    if (_applied.length > webworkUndoHistoryDepth * 2) _applied.removeAt(0);
    _push(
      UndoEntry(
        label: mutation.label,
        undo: () async {
          await reversible.flip();
          applied.undoneAt = document.saveCount;
        },
        redo: () async {
          await reversible.flip();
          // Undone and redone with no save in between: what is stored is what
          // it was, so the entry is as saved or unsaved as it was before.
          if (applied.undoneAt != document.saveCount) {
            applied.since = document.saveCount;
          }
          applied.undoneAt = null;
        },
      ),
    );
  }

  final List<_Applied> _applied = [];

  /// Whether a document entry labelled [label] is in effect and has not been
  /// saved.
  ///
  /// Read off the history and the document's own [WebworkDocument.saveCount],
  /// not off a flag somebody sets: an entry counts when it is applied — not
  /// undone — and was applied after the last save. So undoing it withdraws the
  /// answer, redoing it restores it, and a save by any path retires it.
  ///
  /// Collaboration entries are never counted. They are delivered when they are
  /// made and are not part of what a document save writes.
  bool hasUnsaved(String label) => _applied.any(
    (entry) =>
        entry.label == label &&
        entry.undoneAt == null &&
        entry.since == document.saveCount,
  );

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
  @override
  void recordAnnotation(WebworkAnnotationEdit edit) {
    final reversible = _ReversibleAnnotation(edit, onFailure);
    _push(
      UndoEntry(
        label: edit.label,
        undo: reversible.flip,
        redo: reversible.flip,
      ),
    );
  }

  /// Receives the reversal of a write to **another** document that this
  /// document's gesture caused — the D7 §6 rewrite of sheets elsewhere that
  /// read a sheet here.
  ///
  /// The other document's mutation API computed [mutation] and was kept from
  /// recording it ([WebworkDocument.captureInverses]), because the gesture is
  /// this document's and its one entry must reverse the whole of it. The entry
  /// flips [other], so undoing here restores the formulas there too.
  void recordForeign(WebworkDocument other, WebworkMutation mutation) {
    final reversible = _Reversible(other, mutation);
    _push(
      UndoEntry(
        label: mutation.label,
        undo: reversible.flip,
        redo: reversible.flip,
      ),
    );
  }

  /// Runs [body] so that everything it records is **one** history entry.
  ///
  /// For a gesture whose writes do not all land in the document. A document
  /// group ([WebworkDocument.beginGroup]) makes several document mutations one
  /// inverse, and cannot hold a collaboration write, which is not a document
  /// mutation. The manager can: both producers push into it, so a group opened
  /// here collects a document entry and any number of annotation entries and
  /// commits them as one composite — undone newest-first, redone in order.
  ///
  /// A body that records nothing leaves no entry.
  ///
  /// **It collects what is recorded in its own context, and nothing else** —
  /// the rule [WebworkDocument.runGroupAsync] follows, one layer up and for
  /// the same reason. The body spans an `await`, so a keystroke or a script
  /// run can be recorded while it is open, and the manager's own group would
  /// take those too. The body runs in a zone of its own and an entry joins
  /// the group only when it is recorded there.
  @override
  Future<T> group<T>(String label, Future<T> Function() body) async {
    final collected = <UndoEntry>[];
    final T result;
    try {
      result = await runZoned(body, zoneValues: {_groupZone: collected});
    } finally {
      // Recorded even when the body threw: what it recorded before failing
      // happened, and an act with no entry cannot be reversed.
      if (collected.length == 1) {
        _push(collected.single);
      } else if (collected.isNotEmpty) {
        _push(CompositeUndoEntry(entries: collected, label: label));
      }
    }
    return result;
  }

  final Object _groupZone = Object();

  /// To the group open in this context, or to the history.
  void _push(UndoEntry entry) {
    final open = Zone.current[_groupZone] as List<UndoEntry>?;
    if (open != null) {
      open.add(entry);
      return;
    }
    final before = manager.undoCount;
    manager.push(entry);
    if (document.saveCount != _seenSaves) {
      // A save landed since the last step: before this entry's change, or —
      // a Save as recorded once its write is done — after it, which the
      // document's flag tells apart (a change after the save left it dirty).
      _seenSaves = document.saveCount;
      final trimmed = manager.undoCount == before;
      _savedAt = !document.dirty
          ? manager.undoCount
          : !trimmed
          ? before
          : before == 0
          ? null
          : before - 1;
      return;
    }
    final saved = _savedAt;
    if (saved == null) return;
    if (saved > before) {
      // The saved state was in the redo future this entry discarded.
      _savedAt = null;
    } else if (manager.undoCount == before) {
      // The oldest entry was trimmed off: every position moves down one.
      _savedAt = saved == 0 ? null : saved - 1;
    }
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

/// When a document entry was put into effect, as the document's save count
/// at that moment, and the count at which it was undone while it is.
class _Applied {
  final String label;
  int since;
  int? undoneAt;

  _Applied(this.label, this.since);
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
  final void Function(TomDiagnosticNotice) _onDeliveryFailure;

  _ReversibleAnnotation(this._current, this._onDeliveryFailure);

  Future<void> flip() async {
    try {
      _current = await _current.undo();
    } catch (error) {
      // The reversal itself was refused, which is a different fact from one
      // that was applied and not delivered. It escapes, typed: the manager
      // keeps the entry and a composite puts back the document's half of the
      // step, so the step is whole and can be tried again; the stack catches
      // this at the top and reports it. The edit keeps its direction.
      throw WebworkReversalRefused(
        webworkAnnotationReversalNotice(
          scope: _current.store.scope.folder,
          sectionId: _current.sectionId,
          label: _current.label,
          error: error,
        ),
      );
    }
    try {
      await _current.store.flush();
    } catch (error) {
      // The reversal has happened; only its delivery has not. Letting this
      // escape would put the step back (see [WebworkUndoStack.onFailure]),
      // which turns a failed *send* into a reversed *act*.
      _onDeliveryFailure(
        webworkAnnotationDeliveryNotice(
          scope: _current.store.scope.folder,
          sectionId: _current.sectionId,
          label: _current.label,
          error: error,
        ),
      );
    }
  }
}

void _discardFailure(TomDiagnosticNotice notice) {}

/// A reversal the store or the document **refused**, carrying the finding the
/// stack reports. Thrown out of an entry so the manager keeps it and a
/// composite puts back what it had already reversed; never seen by a caller
/// of [WebworkUndoStack.undo], which catches it.
class WebworkReversalRefused implements Exception {
  final TomDiagnosticNotice notice;

  const WebworkReversalRefused(this.notice);

  @override
  String toString() => notice.message;
}

/// The D3 §7 finding for a **document** reversal the §2.3 API refused — an
/// inverse against a section a merge has since removed is the ordinary case.
///
/// Says what the user needs to act on: the step was left as it was, whole and
/// on the side it was on, and pressing Undo again retries it.
///
/// The label is in the sentence and not in the fields: a label names what the
/// step did in the user's words (`Run "<headline>"`, an agent's instruction),
/// which is document content, and D3 §7.1 keeps the log to locators and
/// classes. The same holds for the two annotation notices below.
TomDiagnosticNotice webworkDocumentReversalNotice({
  required String label,
  required Object error,
}) => TomDiagnosticNotice(
  operation: 'document.reverse',
  level: TomDiagnosticLevel.error,
  fields: {'error': error.runtimeType.toString()},
  message:
      '“$label” could not be reversed: $error. Nothing in the step '
      'was changed, and it is still in the history; reversing it again '
      'will retry.',
);

/// The D3 §7 finding for an annotation reversal the store **refused**.
///
/// Distinct from [webworkAnnotationDeliveryNotice]: there the annotation
/// changed and the change did not travel; here it did not change at all. A
/// history entry may span a document and an annotation (a board drop on an
/// anchored card, an import), so the sentence says which half moved — a user
/// who pressed Undo once has to be told when they got half of it.
TomDiagnosticNotice webworkAnnotationReversalNotice({
  required String scope,
  required String sectionId,
  required String label,
  required Object error,
}) => TomDiagnosticNotice(
  operation: 'annotation.reverse',
  level: TomDiagnosticLevel.error,
  fields: {
    'scope': scope,
    'section': sectionId,
    'error': error.runtimeType.toString(),
  },
  message:
      '“$label” could not be reversed for the annotation on section '
      '$sectionId in $scope: $error. Nothing in the step was changed — '
      'the annotation keeps its value and any change to the document in '
      'the same step was put back — and it is still in the history; '
      'reversing it again will retry.',
);

/// The D3 §7 finding for an annotation write that was applied locally and
/// refused or lost on the way to its backend.
///
/// One producer for both directions — the §8.1 panel's write and the reversal
/// of one — because a user who is told a comment could not be filed and not
/// told the same of its undo has been told half of what happened.
///
/// Carries locators and a class name, never the annotation's content: §7.1
/// forbids putting what a person wrote into a log that may be attached to a
/// bug report.
TomDiagnosticNotice webworkAnnotationDeliveryNotice({
  required String scope,
  required String sectionId,
  required String label,
  required Object error,
}) => TomDiagnosticNotice(
  operation: 'annotation.deliver',
  level: TomDiagnosticLevel.error,
  fields: {
    'scope': scope,
    'section': sectionId,
    'error': error.runtimeType.toString(),
  },
  message:
      '“$label” was applied here but could not be sent to the '
      'collaboration backend: $error',
);
