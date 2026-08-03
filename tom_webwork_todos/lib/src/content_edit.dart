import 'package:tom_webwork_core/tom_webwork_core.dart';

/// The inverse of one write to a section's `content` map.
///
/// Both editors in this package mutate a section body in place and hand the
/// caller *this* rather than pushing it anywhere: the D2 §2.3 mutation API
/// does not exist yet (woneprpb27), so there is no undo stack to push onto.
/// Following the precedent set by the iCalendar import flow, the operation
/// still computes its per-step inverse at the moment it has the information —
/// when the stack lands, pushing is a one-line change rather than a redesign.
///
/// The whole content map is captured, not a field-level delta. A checklist row
/// edit and a column reorder are both "this body, before" versus "this body,
/// after", and a body is small; a per-field delta would be a second encoding
/// of the same thing, with a second set of bugs.
class WebworkContentEdit {
  /// The section whose body was written.
  final String sectionId;

  /// A short, user-facing label for the operation ("Rename column").
  final String label;

  /// The body as it was **before** the write.
  final Map<String, Object?> previousContent;

  WebworkContentEdit({
    required this.sectionId,
    required this.label,
    required Map<String, Object?> previousContent,
  }) : previousContent = Map.of(previousContent);

  /// Restores [section] to [previousContent].
  void undo(WebworkSection section) {
    if (section.id != sectionId) {
      throw StateError(
        'Cannot undo an edit of $sectionId against section ${section.id}',
      );
    }
    section.content = Map.of(previousContent);
  }

  @override
  String toString() => 'WebworkContentEdit($label on $sectionId)';
}

/// Receives the inverse of each applied edit.
typedef WebworkContentEditSink = void Function(WebworkContentEdit edit);
