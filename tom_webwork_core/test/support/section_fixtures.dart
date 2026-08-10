/// Fixture helpers for tests that need a section to *be* something rather than
/// to *become* it.
///
/// Since woneprpb27 every section field is written through the D2 §2.3 mutation
/// API (seam S8), and that API stamps `modified` with now, emits a §8.2 event
/// and records a §7 inverse — correct for an edit, wrong for a fixture. A merge
/// or sync test is not editing a document; it is describing a document *as
/// another device stored it*, and §8.3 reconciles on the `modified` stamp, so
/// the stamp **is** the fixture. Pinning it through a mutation would assert
/// against the wall clock instead of against the contract.
///
/// So these go in through the load path — [WebworkDocument.adoptSection] — which
/// is the same path the bundle store, the KDBX store and the merge assembler
/// use. That keeps the fixtures honest in both directions: they exercise the
/// real ingest, and they cannot accidentally pass because a test was allowed a
/// write nothing in production is allowed.
library;

import 'package:tom_webwork_core/tom_webwork_core.dart';

/// Re-states the section [id] of [document] as stored state, replacing only the
/// fields named and carrying every other one across unchanged.
///
/// Returns the new section, which is the one now in the document — the old
/// instance is detached and must not be reused.
WebworkSection restateSection(
  WebworkDocument document,
  String id, {
  String? headline,
  WebworkSectionType? type,
  List<String>? categories,
  Map<String, Object?>? content,
  List<WebworkChild>? children,
  DateTime? modified,
  WebworkPresentation? presentation,
  bool? template,
}) {
  final old = document.sections[id];
  if (old == null) {
    throw ArgumentError.value(id, 'id', 'No such section in the document');
  }
  final replacement = WebworkSection(
    id: id,
    headline: headline ?? old.headline,
    type: type ?? old.type,
    categories: categories ?? old.categories,
    content: content ?? old.content,
    children: children ?? old.children,
    created: old.created,
    modified: modified ?? old.modified,
    presentation: presentation ?? old.presentation,
    template: template ?? old.template,
  );
  document.adoptSection(replacement);
  return replacement;
}

/// A copy of [section] with the fields named replaced — for the unowned case,
/// where there is no document to adopt into.
///
/// Codec round-trip tests build a bare section, decorate it and encode it; they
/// have no document at all, so [restateSection] does not apply and a §2.3 call
/// has nothing to route through.
WebworkSection sectionWith(
  WebworkSection section, {
  String? headline,
  WebworkSectionType? type,
  List<String>? categories,
  Map<String, Object?>? content,
  List<WebworkChild>? children,
  DateTime? modified,
  WebworkPresentation? presentation,
  bool? template,
}) =>
    WebworkSection(
      id: section.id,
      headline: headline ?? section.headline,
      type: type ?? section.type,
      categories: categories ?? section.categories,
      content: content ?? section.content,
      children: children ?? section.children,
      created: section.created,
      modified: modified ?? section.modified,
      presentation: presentation ?? section.presentation,
      template: template ?? section.template,
    );
