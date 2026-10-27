/// The reversal of one **human-authored** annotation write (D11 §3), in the
/// shape D2 §7 uses for a document edit.
///
/// ## Why this exists at all
///
/// A comment is not in the document, so `WebworkMutation` cannot describe one
/// and the document's recorder never sees it. Until this type existed that made
/// annotation authoring the one editing surface in the product with no way back
/// — and the failure was worse than an absent undo, because a gesture that
/// touches *both* a section body and an annotation (the D8 §7.2 board drop on a
/// pinned card) reversed only the half the document owned, which looks like the
/// undo worked.
///
/// ## Why it is not a `WebworkMutation` variant
///
/// Both of D11's options were on the table (woneprpd21). A new mutation kind
/// that names a store is a D2 §2.3 spec change, and it puts a store reference
/// inside a type whose whole contract is "the document computes its own
/// inverses". A second recorder the shell has to drain in the right order is
/// two orderings to keep in step. So neither: this is a *second producer* into
/// the **one** `ForgeUndoManager` the document's stack already owns
/// (`WebworkUndoStack.recordAnnotation`). Interleaving is then correct by
/// construction — one manager, one order — and the D2 §7 contract is untouched.
///
/// ## The one rule
///
/// Every write carries **payload and envelope together** where it has one. D11
/// §7.2 reconciles on `WebworkAnnotationEnvelope.editedAt`, so restoring a
/// payload while leaving a newer `updated` behind would let an undone edit win
/// a later merge against the very value it was undone back to. That is why the
/// reversal stores the annotation *as it was* rather than the fields that
/// changed.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:meta/meta.dart';

import '../model/annotation.dart';
import '../model/comment.dart';
import 'annotation_store.dart';

/// One reversible annotation write.
///
/// [before] and [after] are the annotation on either side of the write, and
/// which of them is null says what the write was: a null [before] is a
/// creation, a null [after] a removal, and two non-null values an edit. Both
/// null is not constructible — there would be nothing to reverse.
sealed class WebworkAnnotationEdit {
  final WebworkAnnotationStore store;
  final String sectionId;

  /// What the undo menu shows. Supplied by the caller, because "Resolve
  /// comment" and "Edit comment" are the same store call and a user reaching
  /// for undo is looking for the gesture, not the mechanism.
  final String label;

  const WebworkAnnotationEdit({
    required this.store,
    required this.sectionId,
    required this.label,
  });

  WebworkAnnotationKind get kind;

  /// The annotation's id, whichever side it survives on.
  String get annotationId;

  /// Applies the reversal and returns the way back.
  ///
  /// Returning the flip rather than mutating in place is what lets undo and
  /// redo be literally the same call, exactly as `WebworkUndoStack`'s
  /// `_Reversible` does for documents — one code path, so a redo of a redo
  /// cannot drift from the undo it mirrors.
  Future<WebworkAnnotationEdit> undo();
}

/// The shared algorithm: three store calls chosen by which side is null.
abstract base class _Edit<T extends Object> extends WebworkAnnotationEdit {
  final T? before;
  final T? after;

  _Edit({
    required super.store,
    required super.sectionId,
    required super.label,
    required this.before,
    required this.after,
  }) : assert(before != null || after != null,
            'an edit with neither side is not a write');

  @protected
  String idOf(T value);
  @protected
  Future<void> writeAdd(T value);
  @protected
  Future<void> writeUpdate(T value);
  @protected
  Future<void> writeRemove(String id);

  /// The same edit with its two sides swapped — the way back from [undo].
  @protected
  WebworkAnnotationEdit withSides(T? before, T? after);

  @override
  String get annotationId => idOf((before ?? after)!);

  @override
  Future<WebworkAnnotationEdit> undo() async {
    final b = before;
    final a = after;
    if (b == null) {
      await writeRemove(idOf(a!));
    } else if (a == null) {
      await writeAdd(b);
    } else {
      await writeUpdate(b);
    }
    return withSides(a, b);
  }
}

/// A comment written, edited, resolved or deleted from the §8.1 panel.
final class WebworkCommentEdit extends _Edit<WebworkComment> {
  WebworkCommentEdit({
    required super.store,
    required super.sectionId,
    required super.label,
    required super.before,
    required super.after,
  });

  @override
  WebworkAnnotationKind get kind => WebworkAnnotationKind.comment;

  @override
  @protected
  String idOf(WebworkComment value) => value.id;

  @override
  @protected
  Future<void> writeAdd(WebworkComment v) => store.addComment(sectionId, v);

  @override
  @protected
  Future<void> writeUpdate(WebworkComment v) =>
      store.updateComment(sectionId, v);

  @override
  @protected
  Future<void> writeRemove(String id) => store.removeComment(sectionId, id);

  @override
  @protected
  WebworkAnnotationEdit withSides(WebworkComment? b, WebworkComment? a) =>
      WebworkCommentEdit(
          store: store,
          sectionId: sectionId,
          label: label,
          before: b,
          after: a);

  /// Writes [comment] and returns the reversal.
  static Future<WebworkCommentEdit> add(
    WebworkAnnotationStore store,
    String sectionId,
    WebworkComment comment, {
    String label = 'Add comment',
  }) async {
    await store.addComment(sectionId, comment);
    return WebworkCommentEdit(
        store: store,
        sectionId: sectionId,
        label: label,
        before: null,
        after: comment);
  }

  /// Replaces the stored comment with [comment], or returns null when it is
  /// gone or unchanged.
  ///
  /// Null on "unchanged" is not tidiness. `updated` is what D11 §7.2
  /// reconciles on, so writing an identical comment would move this device
  /// ahead of a remote edit it never saw — a merge won by touching something
  /// and changing nothing — and would hand the user an undo entry for a write
  /// nobody made.
  ///
  /// Which is why [editedAt] and [editor] are stamped **here** and not by the
  /// caller. A caller that stamped first would hand over a comment that
  /// differs from the stored one in exactly the field the stamp just moved,
  /// and every re-submitted body would read as a change. The stamp is a
  /// consequence of having changed something, so it is applied after that has
  /// been established.
  ///
  /// The stamp records the editor in `editedBy` and keeps the comment's
  /// `author` (D11 §8.1 rule 7) — the same rule
  /// [WebworkTodoAnnotationEdit.update] applies to a todo's envelope, with the
  /// same handling of a missing [editor].
  static Future<WebworkCommentEdit?> update(
    WebworkAnnotationStore store,
    String sectionId,
    WebworkComment comment, {
    String label = 'Edit comment',
    DateTime? editedAt,
    String? editor,
  }) async {
    _checkStamp(editedAt, editor);
    final previous = _find(store, sectionId, comment.id);
    if (previous == null || previous == comment) return null;
    final next = editedAt == null
        ? comment
        : comment.editedAt(editedAt, editor: editor);
    await store.updateComment(sectionId, next);
    return WebworkCommentEdit(
        store: store,
        sectionId: sectionId,
        label: label,
        before: previous,
        after: next);
  }

  /// Deletes the comment, or returns null when it is already gone.
  static Future<WebworkCommentEdit?> remove(
    WebworkAnnotationStore store,
    String sectionId,
    String commentId, {
    String label = 'Delete comment',
  }) async {
    final previous = _find(store, sectionId, commentId);
    if (previous == null) return null;
    await store.removeComment(sectionId, commentId);
    return WebworkCommentEdit(
        store: store,
        sectionId: sectionId,
        label: label,
        before: previous,
        after: null);
  }

  static WebworkComment? _find(
          WebworkAnnotationStore store, String sectionId, String id) =>
      store
          .annotationsFor(sectionId)
          .comments
          .where((c) => c.id == id)
          .firstOrNull;
}

/// An anchored todo written, edited or deleted from the §8.1 panel.
final class WebworkTodoAnnotationEdit extends _Edit<WebworkAnnotatedTodo> {
  WebworkTodoAnnotationEdit({
    required super.store,
    required super.sectionId,
    required super.label,
    required super.before,
    required super.after,
  });

  @override
  WebworkAnnotationKind get kind => WebworkAnnotationKind.todo;

  @override
  @protected
  String idOf(WebworkAnnotatedTodo value) => value.id;

  @override
  @protected
  Future<void> writeAdd(WebworkAnnotatedTodo v) => store.addTodo(sectionId, v);

  @override
  @protected
  Future<void> writeUpdate(WebworkAnnotatedTodo v) =>
      store.updateTodo(sectionId, v);

  @override
  @protected
  Future<void> writeRemove(String id) => store.removeTodo(sectionId, id);

  @override
  @protected
  WebworkAnnotationEdit withSides(
          WebworkAnnotatedTodo? b, WebworkAnnotatedTodo? a) =>
      WebworkTodoAnnotationEdit(
          store: store,
          sectionId: sectionId,
          label: label,
          before: b,
          after: a);

  static Future<WebworkTodoAnnotationEdit> add(
    WebworkAnnotationStore store,
    String sectionId,
    WebworkAnnotatedTodo todo, {
    String label = 'Add todo',
  }) async {
    await store.addTodo(sectionId, todo);
    return WebworkTodoAnnotationEdit(
        store: store,
        sectionId: sectionId,
        label: label,
        before: null,
        after: todo);
  }

  /// [editedAt] and [editor] stamp the envelope, and are applied **after**
  /// the unchanged check for the reason [WebworkCommentEdit.update] gives: a
  /// caller that stamped first would make every re-submitted title a change.
  /// The editor lands in `editedBy`; the envelope's `author` is kept (D11
  /// §8.1 rule 7). A null [editor] with an [editedAt] records the edit as
  /// unattributed (`editedBy` cleared) instead of crediting it to whoever
  /// edited last, which would be a wrong name rather than a missing one. An
  /// [editor] with no [editedAt] throws: it names an edit that is not
  /// stamped.
  static Future<WebworkTodoAnnotationEdit?> update(
    WebworkAnnotationStore store,
    String sectionId,
    WebworkAnnotatedTodo todo, {
    String label = 'Edit todo',
    DateTime? editedAt,
    String? editor,
  }) async {
    _checkStamp(editedAt, editor);
    final previous = _find(store, sectionId, todo.id);
    if (previous == null || previous == todo) return null;
    final next = editedAt == null
        ? todo
        : todo.withEnvelope(todo.envelope.editedAt(editedAt, editor: editor));
    await store.updateTodo(sectionId, next);
    return WebworkTodoAnnotationEdit(
        store: store,
        sectionId: sectionId,
        label: label,
        before: previous,
        after: next);
  }

  static Future<WebworkTodoAnnotationEdit?> remove(
    WebworkAnnotationStore store,
    String sectionId,
    String todoId, {
    String label = 'Delete todo',
  }) async {
    final previous = _find(store, sectionId, todoId);
    if (previous == null) return null;
    await store.removeTodo(sectionId, todoId);
    return WebworkTodoAnnotationEdit(
        store: store,
        sectionId: sectionId,
        label: label,
        before: previous,
        after: null);
  }

  static WebworkAnnotatedTodo? _find(
          WebworkAnnotationStore store, String sectionId, String id) =>
      store
          .annotationsFor(sectionId)
          .todos
          .where((t) => t.id == id)
          .firstOrNull;
}

/// A sidecar appointment written, edited or deleted from the §8.1 panel.
final class WebworkAppointmentAnnotationEdit
    extends _Edit<CalendarAppointment> {
  WebworkAppointmentAnnotationEdit({
    required super.store,
    required super.sectionId,
    required super.label,
    required super.before,
    required super.after,
  });

  @override
  WebworkAnnotationKind get kind => WebworkAnnotationKind.appointment;

  @override
  @protected
  String idOf(CalendarAppointment value) => value.id;

  @override
  @protected
  Future<void> writeAdd(CalendarAppointment v) =>
      store.addAppointment(sectionId, v);

  @override
  @protected
  Future<void> writeUpdate(CalendarAppointment v) =>
      store.updateAppointment(sectionId, v);

  @override
  @protected
  Future<void> writeRemove(String id) =>
      store.removeAppointment(sectionId, id);

  @override
  @protected
  WebworkAnnotationEdit withSides(
          CalendarAppointment? b, CalendarAppointment? a) =>
      WebworkAppointmentAnnotationEdit(
          store: store,
          sectionId: sectionId,
          label: label,
          before: b,
          after: a);

  static Future<WebworkAppointmentAnnotationEdit> add(
    WebworkAnnotationStore store,
    String sectionId,
    CalendarAppointment appointment, {
    String label = 'Add appointment',
  }) async {
    await store.addAppointment(sectionId, appointment);
    return WebworkAppointmentAnnotationEdit(
        store: store,
        sectionId: sectionId,
        label: label,
        before: null,
        after: appointment);
  }

  static Future<WebworkAppointmentAnnotationEdit?> update(
    WebworkAnnotationStore store,
    String sectionId,
    CalendarAppointment appointment, {
    String label = 'Edit appointment',
  }) async {
    final previous = _find(store, sectionId, appointment.id);
    if (previous == null || previous == appointment) return null;
    await store.updateAppointment(sectionId, appointment);
    return WebworkAppointmentAnnotationEdit(
        store: store,
        sectionId: sectionId,
        label: label,
        before: previous,
        after: appointment);
  }

  static Future<WebworkAppointmentAnnotationEdit?> remove(
    WebworkAnnotationStore store,
    String sectionId,
    String appointmentId, {
    String label = 'Delete appointment',
  }) async {
    final previous = _find(store, sectionId, appointmentId);
    if (previous == null) return null;
    await store.removeAppointment(sectionId, appointmentId);
    return WebworkAppointmentAnnotationEdit(
        store: store,
        sectionId: sectionId,
        label: label,
        before: previous,
        after: null);
  }

  static CalendarAppointment? _find(
          WebworkAnnotationStore store, String sectionId, String id) =>
      store
          .annotationsFor(sectionId)
          .appointments
          .where((a) => a.id == id)
          .firstOrNull;
}

/// An editor names an edit, so it comes with the edit's time (D11 §8.1 rule
/// 7). A time with no editor is an unattributed edit and is allowed.
void _checkStamp(DateTime? editedAt, String? editor) {
  if (editor != null && editedAt == null) {
    throw ArgumentError(
        'An annotation editor ($editor) was given without the time of the '
        'edit');
  }
}
