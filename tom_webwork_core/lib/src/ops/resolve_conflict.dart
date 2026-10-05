/// D5 §5 — writing a conflict resolution into the open document, composed of
/// the D2 §2.3 field updates D5 §9 names.
///
/// The merge view decides; this writes. It lives in core because the write is
/// a structural operation like extraction and inline: the view is one caller,
/// and a second caller (an agent, a D28 surface) must settle a conflict the
/// same way or the §9 mapping is a property of one widget.
library;

import '../model/document.dart';
import '../model/mutation.dart';
import '../model/section.dart';

/// Makes [chosen] the live version of [sectionId] in [document] and retires
/// the section's D1 §8.4 conflict record, as **one** undo group (D2 §7).
///
/// [chosen] is the version the user settled on — a side taken wholesale or a
/// hand-edited result — or null when the chosen side **deleted** the section.
///
/// How the version is written (D5 §9):
///
/// * **The section is live and the version is a version** — the usual case:
///   `updateHeadline`, `updateCategories` and `updateContent`, plus
///   `updateType`, `updatePresentation`, `updateTemplate` and `setChildren`
///   for the fields a version may also differ in. Each is a no-op where the
///   field already agrees, so confirming the version already live writes
///   nothing but the record's retirement. The section keeps its identity, its
///   place in the tree and every subscriber's view of it: an index hears a
///   change to the section, not a removal followed by an addition.
/// * **The chosen side deleted it** — `deleteSection`, the operation a user
///   deleting the section would have run, so a slot that referenced it goes
///   with it rather than being left pointing at nothing.
/// * **The section is no longer live** (deleted here after the merge, before
///   the conflict was looked at) and a version is chosen — `attachSection`,
///   D2 §2.3's other creation path, the one the undo of a deletion uses.
/// * **Either version is opaque** (D6 §1) — an opaque section is never edited
///   field by field, only kept, moved, deleted or replaced whole, so it is
///   replaced: `detachSection` then `attachSection`.
///
/// The written version takes the moment of resolution as its `modified`: a
/// resolution is an edit like any other (D5 §5), and the next merge compares it
/// as one.
void webworkResolveSectionConflict(
  WebworkDocument document,
  String sectionId,
  WebworkSection? chosen, {
  String label = webworkResolveConflictLabel,
}) {
  final version = chosen?.clone();
  document.runGroup(label, () {
    final live = document.sections[sectionId];
    if (version == null) {
      if (live != null) document.deleteSection(sectionId, label: label);
    } else if (live == null) {
      document.attachSection(version, label: label);
    } else if (live.isOpaque || version.isOpaque) {
      document.detachSection(sectionId, label: label);
      document.attachSection(version, label: label);
    } else {
      document
        ..updateType(sectionId, version.type, label: label)
        ..updateHeadline(sectionId, version.headline, label: label)
        ..updateCategories(sectionId, version.categories, label: label)
        ..updateContent(sectionId, version.content, label: label)
        ..updatePresentation(sectionId, version.presentation, label: label)
        ..updateTemplate(sectionId, version.template, label: label)
        ..updateSource(sectionId, version.source, label: label)
        ..setChildren(sectionId, version.children, label: label);
    }
    // D1 §8.4: "resolving a conflict removes its record" — after the write,
    // because until the chosen version is in, nobody has settled the section.
    document.resolveConflict(sectionId, label: label);
  });
}
