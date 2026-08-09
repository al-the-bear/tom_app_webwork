import 'section.dart';

/// The inverse of one write to a section — "this section, before".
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
/// [previousCategories] is captured for the same reason and by the same rule.
/// D13 §5.3 applies an accepted categorization through `updateCategories`, so
/// an inverse that covered the body alone would leave one of the four wave-1 AI
/// integration points un-undoable — and adding a second edit type for it would
/// be the second encoding this class exists to avoid. What is *not* here is
/// structure: a creation or a deletion cannot be expressed as "this section,
/// before", and belongs to the mutation API rather than to a UI-local inverse.
///
/// [previousModified] is part of the capture because a restored body with a
/// bumped stamp is a section that still looks edited — the state and the stamp
/// are one fact and are restored as one.
class WebworkSectionEdit {
  /// The section that was written.
  final String sectionId;

  /// A short, user-facing label for the operation ("Rename column").
  final String label;

  /// The body as it was **before** the write.
  final Map<String, Object?> previousContent;

  /// The category list as it was **before** the write (D2 §3).
  final List<String> previousCategories;

  /// The modification stamp as it was **before** the write.
  final DateTime previousModified;

  WebworkSectionEdit({
    required this.sectionId,
    required this.label,
    required Map<String, Object?> previousContent,
    required List<String> previousCategories,
    required DateTime previousModified,
  })  : previousContent = Map.of(previousContent),
        previousCategories = List.of(previousCategories),
        previousModified = previousModified.toUtc();

  /// Captures [section]'s current state, to be applied *before* the write.
  factory WebworkSectionEdit.capture({
    required WebworkSection section,
    required String label,
  }) =>
      WebworkSectionEdit(
        sectionId: section.id,
        label: label,
        previousContent: section.content,
        previousCategories: section.categories,
        previousModified: section.modified,
      );

  /// Restores [section] to the captured state and stamp.
  void undo(WebworkSection section) {
    if (section.id != sectionId) {
      throw StateError(
        'Cannot undo an edit of $sectionId against section ${section.id}',
      );
    }
    section.content = Map.of(previousContent);
    section.categories = List.of(previousCategories);
    section.modified = previousModified;
  }

  @override
  String toString() => 'WebworkSectionEdit($label on $sectionId)';
}

/// Receives the inverse of each applied edit.
typedef WebworkSectionEditSink = void Function(WebworkSectionEdit edit);
