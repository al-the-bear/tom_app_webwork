import 'section.dart';

/// The inverse of one write to a section's body.
///
/// Every editor that mutates a section in place hands the caller *this* rather
/// than pushing it anywhere: the D2 §2.3 mutation API does not exist yet
/// (woneprpb27), so there is no undo stack to push onto. The operation still
/// computes its per-step inverse at the moment it has the information — when
/// the stack lands, pushing is a one-line change rather than a redesign.
///
/// The whole content map is captured, not a field-level delta. A checklist row
/// edit, a column reorder and an appointment's recurrence change are all "this
/// body, before" versus "this body, after", and a body is small; a per-field
/// delta would be a second encoding of the same thing, with a second set of
/// bugs.
///
/// [previousModified] is part of the capture because a restored body with a
/// bumped stamp is a section that still looks edited — the body and the stamp
/// are one fact and are restored as one.
class WebworkContentEdit {
  /// The section whose body was written.
  final String sectionId;

  /// A short, user-facing label for the operation ("Rename column").
  final String label;

  /// The body as it was **before** the write.
  final Map<String, Object?> previousContent;

  /// The modification stamp as it was **before** the write.
  final DateTime previousModified;

  WebworkContentEdit({
    required this.sectionId,
    required this.label,
    required Map<String, Object?> previousContent,
    required DateTime previousModified,
  })  : previousContent = Map.of(previousContent),
        previousModified = previousModified.toUtc();

  /// Captures [section]'s current body, to be applied *before* the write.
  factory WebworkContentEdit.capture({
    required WebworkSection section,
    required String label,
  }) =>
      WebworkContentEdit(
        sectionId: section.id,
        label: label,
        previousContent: section.content,
        previousModified: section.modified,
      );

  /// Restores [section] to the captured body and stamp.
  void undo(WebworkSection section) {
    if (section.id != sectionId) {
      throw StateError(
        'Cannot undo an edit of $sectionId against section ${section.id}',
      );
    }
    section.content = Map.of(previousContent);
    section.modified = previousModified;
  }

  @override
  String toString() => 'WebworkContentEdit($label on $sectionId)';
}

/// Receives the inverse of each applied edit.
typedef WebworkContentEditSink = void Function(WebworkContentEdit edit);
