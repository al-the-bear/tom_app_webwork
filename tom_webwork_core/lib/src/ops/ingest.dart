/// The reusable **ingest group** of arc seam S18 (D17 §4, D1 §3.1 field 11):
/// one undoable group that creates the sections an import brings in and
/// stamps each with the external anchor it came from.
///
/// Every connector that brings outside content into a document — mail (D17),
/// messaging, a web clip (D30), a calendar feed — does the same thing: make
/// some sections, put them somewhere, and record where each came from so a
/// later sync can find it again. S18 requires that shape to be **one
/// operation** rather than a loop each connector writes, so that "an import is
/// one Undo" and "an imported section knows its source" hold for the
/// connector that has not been written yet.
library;

import '../model/change_event.dart';
import '../model/document.dart';
import '../model/password_exclusion.dart';
import '../model/section.dart';

/// One section an ingest creates.
final class WebworkIngestItem {
  /// The new section's id. The caller mints it, so a connector can slot one
  /// item under another in the same batch ([parentId]).
  final String id;

  final WebworkSectionType type;
  final String headline;
  final List<String> categories;
  final Map<String, Object?>? content;

  /// The external anchor (§3.1 field 11) — `mail:acct/INBOX/42#2`,
  /// `web:https://…`, `ical:<UID>`, any `<scheme>:<rest>`.
  final String source;

  /// Where to slot the section: an existing section, or an item earlier in
  /// the same batch. Null leaves it unslotted.
  final String? parentId;

  /// Position among the parent's children; appended when null.
  final int? index;

  const WebworkIngestItem({
    required this.id,
    required this.type,
    required this.source,
    this.headline = '',
    this.categories = const [],
    this.content,
    this.parentId,
    this.index,
  });
}

/// Creates [items] in [document] as **one** D2 §7 group labelled [label],
/// each section carrying its [WebworkIngestItem.source] — and answers the
/// sections created, in order.
///
/// Built over [WebworkDocument.runGroup] from the ordinary §2.3 mutations
/// (`createSection`, `insertChild`, `updateSource`), so it adds no write path
/// (seam S8): one Undo removes the whole import, and a batch that fails
/// part-way — a parent that does not exist, an id already taken — leaves the
/// document exactly as it was.
///
/// Checked before anything is written: every anchor against the field-11
/// grammar, and no item may be of a type that withholds its content — a
/// password section carries no anchor (§3.1 field 11), and a connector that
/// asked for one has a bug the group should name rather than half-apply.
///
/// Composes: inside an enclosing group (an agent run, a larger import) the
/// batch is a step of that group, as every nested group is.
List<WebworkSection> webworkIngestGroup(
  WebworkDocument document,
  List<WebworkIngestItem> items, {
  String label = 'Import',
  WebworkChangeOrigin origin = WebworkChangeOrigin.user,
}) {
  for (final item in items) {
    webworkCheckSectionSource(item.source);
    if (webworkTypeWithholdsContent(item.type)) {
      throw ArgumentError.value(
        item.type.name,
        'type',
        'an ingested section carries a source anchor, which this type may '
        'not hold',
      );
    }
  }
  return document.runGroup(label, () {
    final created = <WebworkSection>[];
    for (final item in items) {
      final section = document.createSection(
        id: item.id,
        type: item.type,
        headline: item.headline,
        categories: item.categories,
        content: item.content,
        parentId: item.parentId,
        index: item.index,
        label: label,
        origin: origin,
      );
      document.updateSource(item.id, item.source, label: label, origin: origin);
      created.add(section);
    }
    return created;
  });
}
