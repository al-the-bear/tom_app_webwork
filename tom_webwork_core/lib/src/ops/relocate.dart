/// The reference housekeeping a D4 §4.4 Save as needs (D1 §9.1, D5 §3.4).
///
/// A conversion changes where a document is and what it is called. Internal
/// references (`#<uuid>`) are untouched by construction — nothing here reads
/// them. What can change is a **locator**, in two places:
///
/// - inside the converted document, a locator written relative to where it
///   was ([webworkRelocateReferences]);
/// - inside every other open document, a locator that named the converted
///   document ([webworkRetargetReferences]).
///
/// Both rewrite slot and body references together, through
/// [webworkRemapBodyRefs], so the two never disagree — the rule integrate-on-
/// save follows (D5 §4.2 step 4).
library;

import '../model/document.dart';
import '../model/locator.dart';
import '../model/password_exclusion.dart';
import '../model/ref.dart';
import 'section_refs.dart';

/// The undo label of the rewrite a Save as makes in another open document.
const webworkRetargetLabel = 'Follow a converted document';

/// Re-relativizes [document]'s own locators for its move from [from] to [to].
///
/// A relative locator is written relative to the document that holds it
/// (D1 §4.1), so a document saved somewhere else has to have every relative
/// one rewritten or it resolves into the wrong directory. Each is resolved
/// from [from], and written again from [to] with [webworkRelativeLocator]:
///
/// - one that already names the same document from [to] — an absolute
///   locator, or a move within one directory — is left exactly as written;
/// - one that named [from] itself names [to];
/// - one that cannot be written from [to] at all, because the document it
///   names is on another storage backend (D3 §2.2), is left as written. It
///   does not resolve either way, and a rewrite would only hide what it said.
///
/// One group labelled [label]. Answers the ids of the sections it rewrote,
/// empty when nothing needed it — a Save as in place of the source, or a
/// document with no relative locators.
Set<String> webworkRelocateReferences(
  WebworkDocument document, {
  required String from,
  required String to,
  String label = 'Save as',
}) {
  if (from == to) return const {};
  final toBackend = webworkLocatorBackend(to);
  return _rewrite(document, label, (ref) {
    final written = ref.documentLocator;
    if (written == null) return ref;
    final absolute = webworkAbsoluteLocator(base: from, ref: written);
    final named = absolute == from ? to : absolute;
    if (webworkLocatorBackend(named) != toBackend) return ref;
    if (webworkAbsoluteLocator(base: to, ref: written) == named) return ref;
    return ref.toExternal(_isAbsolute(written)
        ? named
        : webworkRelativeLocator(from: to, to: named));
  });
}

/// Points [holder]'s references to the document at [from] at [to] instead —
/// D5 §3.4's "only the referenced document's container extension changes in
/// the locator", for a document that was converted while [holder] was open
/// at [holderLocator].
///
/// The path changes too when the Save as also moved the document; the rule is
/// that the reference follows the document that is now open, wherever that
/// is. A reference written absolute stays absolute, a relative one stays
/// relative. One that would cross into another storage backend (D3 §2.2) is
/// left naming [from], which still exists — the source is never touched.
///
/// One group labelled [label], so a single Undo in [holder] reverts every
/// reference this rewrote. Answers the ids of the sections it rewrote.
Set<String> webworkRetargetReferences(
  WebworkDocument holder, {
  required String holderLocator,
  required String from,
  required String to,
  String label = webworkRetargetLabel,
}) {
  if (from == to) return const {};
  if (webworkLocatorBackend(to) != webworkLocatorBackend(holderLocator)) {
    return const {};
  }
  return _rewrite(holder, label, (ref) {
    final written = ref.documentLocator;
    if (written == null) return ref;
    if (webworkAbsoluteLocator(base: holderLocator, ref: written) != from) {
      return ref;
    }
    return ref.toExternal(_isAbsolute(written)
        ? to
        : webworkRelativeLocator(from: holderLocator, to: to));
  });
}

/// Removes every password section from [document] and every internal child
/// slot naming one — D1 §9.3 steps 1 and 2 applied to the open model, once a
/// plaintext container that could not hold them has been written.
///
/// Through the §2.3 API rather than by construction (the strip a serializer
/// runs, `webworkStripPasswordSections`, builds a copy): this is the document
/// the user goes on editing, so its removal is an undoable edit. The root is
/// never removed. Answers the ids removed, in document order.
List<String> webworkDropPasswordSections(
  WebworkDocument document, {
  String label = 'Save as',
}) {
  final removed = [
    for (final section in document.sections.values)
      if (section.id != document.rootId &&
          webworkWithholdsPasswordContent(section))
        section.id,
  ];
  if (removed.isEmpty) return const [];
  document.runGroup(label, () {
    for (final id in removed) {
      document.deleteSection(id, label: label);
    }
  });
  return removed;
}

final _scheme = RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:');

/// Whether [written] names its document without reference to its holder.
bool _isAbsolute(String written) =>
    _scheme.hasMatch(written) || written.startsWith('/');

/// Passes every slot and body reference of [document] through [remap], as one
/// group. Answers the sections that changed.
Set<String> _rewrite(
  WebworkDocument document,
  String label,
  WebworkRef Function(WebworkRef) remap,
) {
  final changed = <String>{};
  document.runGroup(label, () {
    for (final section in document.sections.values.toList()) {
      if (webworkBodyRefs(section).isNotEmpty) {
        final edit = document.updateContent(
          section.id,
          webworkRemapBodyRefs(section, remap),
          label: label,
        );
        if (edit != null) changed.add(section.id);
      }
      final children = [
        for (final child in section.children) child.withRef(remap(child.ref)),
      ];
      var differs = false;
      for (var i = 0; i < children.length; i++) {
        if (children[i] != section.children[i]) differs = true;
      }
      if (differs) {
        document.setChildren(section.id, children, label: label);
        changed.add(section.id);
      }
    }
  });
  return changed;
}
