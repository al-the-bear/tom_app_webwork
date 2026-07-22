import '../model/document.dart';
import '../model/ref.dart';
import '../model/section.dart';

/// "Extract to embedded section" (§3.1/§3.2): converts part of a host section
/// into its own part — a new section with a **stable id** — leaving a `$ref`
/// child with an `embedded` marker in the host.
///
/// The extraction may change type (e.g. text → todo), so the content stays in
/// the document *and* surfaces in the matching cross-cutting view.
WebworkSection extractToEmbedded({
  required WebworkDocument doc,
  required String hostId,
  required WebworkSection extracted,
  int? childIndex,
}) {
  final host = doc.sections[hostId] ??
      (throw StateError('Host section $hostId not found'));
  doc.add(extracted);
  final child = WebworkChild(
    ref: WebworkRef(sectionId: extracted.id),
    embedded: true,
  );
  if (childIndex == null || childIndex >= host.children.length) {
    host.children.add(child);
  } else {
    host.children.insert(childIndex, child);
  }
  host.modified = DateTime.now().toUtc();
  return extracted;
}
