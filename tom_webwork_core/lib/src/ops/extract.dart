import '../model/change_event.dart';
import '../model/document.dart';
import '../model/ref.dart';
import '../model/section.dart';

/// "Extract to embedded section" (§3.1/§3.2): converts part of a host section
/// into its own part — a new section with a **stable id** — leaving a `$ref`
/// child with an `embedded` marker in the host.
///
/// The extraction may change type (e.g. text → todo), so the content stays in
/// the document *and* surfaces in the matching cross-cutting view.
///
/// Runs as **one** D2 §7 group: the new section and the host's new slot arrive
/// together, so an undo removes both in a single step rather than leaving an
/// orphan section or a slot pointing at nothing.
WebworkSection webworkExtractToEmbedded({
  required WebworkDocument doc,
  required String hostId,
  required WebworkSection extracted,
  int? childIndex,
  String label = 'Extract to embedded section',
  WebworkChangeOrigin origin = WebworkChangeOrigin.user,
}) {
  if (!doc.sections.containsKey(hostId)) {
    throw StateError('Host section $hostId not found');
  }
  doc.runGroup(label, () {
    doc.attachSection(extracted, label: label, origin: origin);
    doc.insertChild(
      hostId,
      childIndex,
      WebworkRef(sectionId: extracted.id),
      embedded: true,
      label: label,
      origin: origin,
    );
  });
  return extracted;
}
