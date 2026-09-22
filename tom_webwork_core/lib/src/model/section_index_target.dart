import 'change_event.dart';
import 'document.dart';
import 'section.dart';

/// What a §8.2 event asks a **section-cached index** to re-read.
///
/// [id] is the section the event named; [section] is what the document holds
/// for it now, or null when it holds nothing — which an index reads as "drop
/// whatever you cached for this id".
typedef WebworkSectionIndexTarget = ({String id, WebworkSection? section});

/// The section [event] asks a section-cached index to re-read, or null when
/// the event cannot move anything such an index holds.
///
/// **Extracted because it is the subtle half and there are two of it.**
/// `WebworkTodoIndex` and `WebworkEventIndex` differ in what they parse, what
/// they cache and whether they memoise a projection — but they agree exactly
/// on *which* events matter and *where* to look, and that agreement is the
/// part a third index would copy wrongly. It has already been got wrong once:
/// a guard written as `sectionId == null` passes every test built around
/// `preferencesChanged` and silently re-parses on every `conflictsChanged`.
///
/// The three decisions it encodes:
///
///  * **Ask the partition, never the id.** D2 §8.2 splits every kind into
///    section-scoped and document-scoped, and the two are not the same
///    question as "does this carry a section": `conflictsChanged` is
///    document-scoped *and* names one, because a §8.4 record is anchored on a
///    section while nothing about that section changed.
///  * **`childrenChanged` moves nothing a body-parsing index holds.** C3
///    items and C5 appointments live in `content`; `children` carries
///    structure (D1 §3.2). It is also the event a large document emits most,
///    so skipping it is the difference between converging and re-parsing.
///  * **The document is the authority.** The event says which section changed
///    and nothing about what it now holds, so the answer is a lookup rather
///    than anything derived from the mutation. That is what keeps an index
///    derived, and it is why a retyped section needs no case of its own.
WebworkSectionIndexTarget? webworkSectionIndexTarget(
  WebworkChangeEvent event,
  WebworkDocument document,
) {
  if (!event.isSectionScoped) return null;
  final id = event.sectionId;
  if (id == null) return null;
  if (event.kind == WebworkChangeKind.childrenChanged) return null;
  return (id: id, section: document.sections[id]);
}
