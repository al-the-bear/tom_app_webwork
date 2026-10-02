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
/// So a restatement goes in through the **restore** path —
/// [WebworkDocument.restoreSectionFields] and [WebworkDocument.restoreChildren],
/// the bodies of an undo — which put a captured state back, stamp included,
/// with origin `load`. That path is `@internal` and confined by the S8 seam
/// audit (`nonRecordingWriteAllowList`); this file is the one test file the
/// audit allows it in, so a test that needs a pinned stamp says so by
/// importing it, and no test can pin one by accident.
///
/// It is no longer the load path (`adoptSection`): that one refuses an id the
/// document already holds, since adopting over a section replaced it with no
/// `removed` event and no inverse.
library;

import 'package:tom_webwork_core/tom_webwork_core.dart';

/// Re-states the section [id] of [document] as stored state, replacing only the
/// fields named and carrying every other one across unchanged.
///
/// Returns the section, which is the same instance as before — a restatement
/// edits it in place.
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
  final stamp = modified ?? old.modified;
  if (children != null) {
    document.restoreChildren(
      WebworkChildrenEdit(
        parentId: id,
        label: 'Restate section',
        previousChildren: children,
        previousModified: stamp,
      ),
      origin: WebworkChangeOrigin.load,
    );
  }
  document.restoreSectionFields(
    WebworkSectionEdit(
      sectionId: id,
      label: 'Restate section',
      previousHeadline: headline ?? old.headline,
      previousType: type ?? old.type,
      previousCategories: categories ?? old.categories,
      previousContent: content ?? old.content,
      previousPresentation: presentation ?? old.presentation,
      previousTemplate: template ?? old.template,
      previousModified: stamp,
    ),
    origin: WebworkChangeOrigin.load,
  );
  return document.sections[id]!;
}

/// Puts a whole section into a document as a fixture.
extension WebworkFixtureDocument on WebworkDocument {
  /// Puts [section] in: an id the document already holds is **restated** to
  /// [section]'s fields, slots and stamp ([restateSection]); a new one is
  /// attached through the mutation API.
  ///
  /// For the fixture that describes "this document, with that section as
  /// another device stored it" — the shape a merge or sync test is built from.
  void putSection(WebworkSection section) {
    if (!sections.containsKey(section.id)) {
      attachSection(section);
      return;
    }
    restateSection(
      this,
      section.id,
      headline: section.headline,
      type: section.type,
      categories: section.categories,
      content: section.content,
      children: section.children,
      modified: section.modified,
      presentation: section.presentation,
      template: section.template,
    );
  }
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
