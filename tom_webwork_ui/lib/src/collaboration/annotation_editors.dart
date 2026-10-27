/// The seam that lets the D11 §8 annotation panel reuse the **D8 §4 todo
/// editor** and the **D9 §7 appointment editor** without `tom_webwork_ui`
/// depending on the packages that own them.
///
/// D11 §1.3 and §1.4 say an anchored todo *is* a C3 item and an anchored
/// appointment *is* a D9 appointment — so the panel must not grow a second form
/// for either. But the editors live in `tom_webwork_todos` and
/// `tom_webwork_calendars`, and seam S26 confines `tom_webwork_ui` to flutter +
/// `tom_webwork_core`. The resolution is the same one
/// [WebworkContentViewRegistry] already uses for section bodies: the shell
/// declares the contract, the composition root supplies the implementation.
///
/// The two slots have deliberately **different shapes**, because the two
/// surfaces genuinely differ rather than because it was convenient. A todo is a
/// single row that belongs inline in a 260 px panel; an appointment is a form
/// with a date range and a recurrence control that does not, so it opens as a
/// dialog and returns a value. Forcing one shape on both would have meant
/// either a cramped appointment form or a modal for ticking a checkbox.
///
/// Comments are **not** in this registry: no content-type package owns them,
/// and D11 §1.2 makes the body plain multi-line text, so there is nothing to
/// inject. The panel builds that surface itself.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:flutter/widgets.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

/// What the injected todo row is handed: the value to render and the sink for
/// the edited value.
///
/// Value-in / value-out, exactly like [WebworkContentViewContext] — the editor
/// never reaches the store. That is what keeps the same widget usable over a
/// C3 section body (where a write is a body mutation) and over a collaboration
/// bucket (where it is a store call), which is the whole reason the row was
/// extracted from the checklist rather than the checklist being reused whole.
class WebworkAnnotationTodoContext {
  /// The todo to render. Never mutated in place by the editor.
  final TomTodo todo;

  /// True when the panel is showing a read-only surface (the D5 §5 merge view).
  final bool readOnly;

  /// Receives the **edited copy**. The editor must not hand back [todo].
  final void Function(TomTodo edited) onChanged;

  /// The section the todo is anchored on, or null where there is none. Its
  /// document is where the details editor (D8 §4) finds the todos a
  /// dependency may name.
  final WebworkSection? section;

  /// Who the edit is made as (`TomIdentity.attributionOf` of the panel's
  /// author), or null when no identity is set: completing the todo records it
  /// as `completed_by` (D8 §2.1).
  final String? author;

  const WebworkAnnotationTodoContext({
    required this.todo,
    required this.readOnly,
    required this.onChanged,
    this.section,
    this.author,
  });
}

/// Builds the inline editor for one anchored todo (D8 §4).
typedef WebworkAnnotationTodoBuilder = Widget Function(
  BuildContext context,
  WebworkAnnotationTodoContext data,
);

/// Opens the D9 §7 appointment editor over [initial] and resolves to the edited
/// appointment, or to null when the user cancelled.
///
/// Exactly the signature `showWebworkAppointmentEditor` already has, so the
/// composition root registers it without an adapter.
typedef WebworkAnnotationAppointmentEditor = Future<CalendarAppointment?>
    Function(BuildContext context, CalendarAppointment initial);

/// The two editors the annotation panel borrows from the content-type packages.
///
/// Both are nullable and both degrade rather than throwing, but they degrade
/// **differently**, because the two failures are not the same for the user. A
/// build with no todo editor still *shows* every anchored todo (hiding an
/// annotation is the one thing §7.2 rules out) and only disables creating one;
/// a build with no appointment editor has nothing to show a new appointment in
/// at all, so the add button disables and existing appointments render as a
/// summary row.
class WebworkAnnotationEditorRegistry {
  /// The D8 §4 single-todo control, or null when none is registered.
  WebworkAnnotationTodoBuilder? todoBuilder;

  /// The D9 §7 appointment editor, or null when none is registered.
  WebworkAnnotationAppointmentEditor? appointmentEditor;

  WebworkAnnotationEditorRegistry({this.todoBuilder, this.appointmentEditor});
}

/// Which block, in which section, of which document is currently selected.
///
/// D2 §4.1 anchors an annotation at block level "when a block is selected" and
/// at section level otherwise, so the panel needs an answer to a question no
/// single content type can answer on its own — the panel is not inside the
/// editor that holds the selection, and there may be several such editors open.
/// The shell therefore owns one slot and the content types report into it.
///
/// It carries the document locator as well as the section id so a stale
/// selection cannot leak: two documents can hold sections with different ids,
/// but a selection left over from a *closed* tab would otherwise still look
/// live to whichever panel happened to match on section id alone.
@immutable
class WebworkBlockSelection {
  final String documentLocator;
  final String sectionId;

  /// The content-type's own block identifier, opaque to the shell.
  final String blockId;

  const WebworkBlockSelection({
    required this.documentLocator,
    required this.sectionId,
    required this.blockId,
  });

  /// Whether this selection is the one [sectionId] of [documentLocator] should
  /// anchor against.
  bool appliesTo(String documentLocator, String sectionId) =>
      this.documentLocator == documentLocator && this.sectionId == sectionId;

  @override
  bool operator ==(Object other) =>
      other is WebworkBlockSelection &&
      other.documentLocator == documentLocator &&
      other.sectionId == sectionId &&
      other.blockId == blockId;

  @override
  int get hashCode => Object.hash(documentLocator, sectionId, blockId);

  @override
  String toString() =>
      'WebworkBlockSelection($documentLocator#$sectionId/$blockId)';
}
