/// D27 §3 — stamping a template: a deep copy of a subtree under fresh UUIDs.
///
/// The twelfth D2 §2.3 operation. It is a free function over the mutation API,
/// like extraction and inline, rather than a new mutation kind: every write it
/// makes is an ordinary `attachSection` or `setChildren`, so the D2 §8.2
/// events, the undo entry and D31's "no new mutation kinds" reservation all
/// hold without anything new for them to know about.
library;

import '../model/asset.dart';
import '../model/change_event.dart';
import '../model/document.dart';
import '../model/locator.dart';
import '../model/password_exclusion.dart';
import '../model/ref.dart';
import '../model/ref_resolver.dart';
import '../model/section.dart';
import 'section_refs.dart';

/// Why a template could not be stamped. Raised before anything is written.
class WebworkTemplateRefused implements Exception {
  final String templateId;
  final String reason;

  const WebworkTemplateRefused(this.templateId, this.reason);

  @override
  String toString() => 'Cannot instantiate template $templateId: $reason';
}

/// Deep-copies the subtree rooted at [templateId] into [document] under fresh
/// UUIDs, inserts the copy's root as a child of [parentId] at [index]
/// (appended when null), and returns the new root's id (D27 §3.1–§3.2).
///
/// * **The subtree** is the template root plus every section reachable from it
///   through internal child slots. External and cross-document slots are
///   boundaries, and so is a `password` section: protected content is never
///   deep-copied (D27 §2.2/§4.4), so a slot naming one stays pointing at the
///   original.
/// * **One fresh UUID per copied section**, from [newId]; `created` and
///   `modified` are [now]. The instance shares no UUID with the template —
///   which is the whole difference from `$ref` transclusion.
/// * **The remap rule (§3.3)**: a reference is rewritten iff it is internal
///   and its target was copied. That holds wherever a section holds a
///   reference — child slots (keeping `embedded` and `alias`), `webwork_embed`
///   blocks, sheet section cells, script embed markers, and the sheet a
///   formula reads. Everything else is copied verbatim, a broken reference
///   included: it is a value (D1 §4.3), never a phantom copy.
/// * **[clearTemplateFlag]** (default true): the instance root is not itself a
///   template. Sections below it keep whatever flag they carried.
/// * **From another open document**: pass it as [source], with a [resolver]
///   that places it — `locatorOf(source)` is where the template is, and
///   `locatorOf(document)` where the copies go. Every reference the copies
///   hold is then written **as [document] reads it** (D1 §4.1: a locator is
///   relative to the document that holds it): an internal reference that
///   leaves the copied subtree names the source document, relative to
///   [document]; a cross-document reference the template held — into a third
///   document, or back into its own — is resolved from the source and
///   re-relativized from [document], one that named [document] itself
///   becoming internal, one written absolute staying absolute, and one that
///   never resolved from the source (another storage backend, D3 §2.2) kept
///   as written. A reference that *would* have to cross into another backend
///   to be written from [document] refuses the whole stamp before anything is
///   written. The copies bring the assets they show (D21 §8). A resolver that
///   cannot place the source is an [ArgumentError]: a template in a document
///   that is not open cannot be named at all; a [document] the resolver cannot
///   place reads every locator absolute.
///
/// One undo group: the copies and the new slot undo together. The template is
/// only read, never written (§3.4). Placeholder substitution (§4) is D27's
/// wave-2 half and is not performed.
String webworkInstantiateTemplate({
  required WebworkDocument document,
  required String templateId,
  required String parentId,
  required String Function() newId,
  int? index,
  bool clearTemplateFlag = true,
  WebworkDocument? source,
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  DateTime? now,
  String label = 'Instantiate template',
  WebworkChangeOrigin origin = WebworkChangeOrigin.user,
}) {
  final from = source ?? document;
  final crossDocument = !identical(from, document);
  final sourceLocator = crossDocument ? resolver.locatorOf(from) : null;
  if (crossDocument && sourceLocator == null) {
    throw ArgumentError.value(
      resolver,
      'resolver',
      'must place the template\'s document when it is not the target',
    );
  }
  final targetLocator = crossDocument ? resolver.locatorOf(document) : null;
  final template = from.sections[templateId];
  if (template == null) {
    throw WebworkTemplateRefused(templateId, 'no such section.');
  }
  if (webworkWithholdsPasswordContent(template)) {
    throw WebworkTemplateRefused(
      templateId,
      'a password section is never copied — its content is KDBX-only.',
    );
  }
  final parent = document.sections[parentId];
  if (parent == null) {
    throw WebworkTemplateRefused(
      templateId,
      'the target parent $parentId '
      'is not a section of this document.',
    );
  }
  if (index != null && (index < 0 || index > parent.children.length)) {
    throw RangeError.range(index, 0, parent.children.length, 'index');
  }

  // 1. The closed subtree, in walk order (root first).
  final order = webworkTemplateSubtree(from, templateId);
  final ids = {for (final id in order) id: newId()};

  // 2. The remap, as one function over reference strings and references.
  //    Across documents, every locator is written as [document] reads it.
  String fromTarget(String absolute) {
    if (targetLocator == null) return absolute;
    if (webworkLocatorBackend(absolute) != webworkLocatorBackend(targetLocator)) {
      throw WebworkTemplateRefused(
        templateId,
        'a reference it holds, into "$absolute", would cross into another '
        'storage backend from $targetLocator (D3 §2.2).',
      );
    }
    return webworkRelativeLocator(from: targetLocator, to: absolute);
  }

  WebworkRef remap(WebworkRef ref) {
    final written = ref.documentLocator;
    if (written == null) {
      final copied = ids[ref.sectionId];
      if (copied != null) return WebworkRef.section(copied);
      return crossDocument ? ref.toExternal(fromTarget(sourceLocator!)) : ref;
    }
    if (!crossDocument) return ref;
    // One that never resolved from the source does not start to by moving.
    if (resolver.crossBackendFrom(from, written) != null) return ref;
    final absolute = resolver.locatorFrom(from, written);
    if (absolute == targetLocator) return ref.toInternal();
    if (webworkLocatorIsAbsolute(written)) return ref;
    return ref.toExternal(fromTarget(absolute));
  }


  final stamp = (now ?? DateTime.now()).toUtc();
  final copies = [
    for (final id in order)
      _copy(
        from.sections[id]!,
        id: ids[id]!,
        at: stamp,
        template: id == templateId && clearTemplateFlag
            ? false
            : from.sections[id]!.template,
        remap: remap,
      ),
  ];

  final rootId = ids[templateId]!;
  document.runGroup(label, () {
    for (final copy in copies) {
      document.attachSection(copy, label: label, origin: origin);
    }
    final children = [...parent.children];
    children.insert(
      index ?? children.length,
      WebworkChild(ref: WebworkRef.section(rootId)),
    );
    document.setChildren(parentId, children, label: label, origin: origin);
  });
  if (crossDocument) {
    document.assets.copyReferenced(
      from.assets,
      webworkReferencedAssetIds(copies),
    );
  }
  return rootId;
}

/// The ids [webworkInstantiateTemplate] copies for [templateId], root first,
/// in depth-first child-slot order — so a caller that mints the fresh ids
/// itself (the D32 DOM, which must mint them before its command crosses an
/// isolate) knows how many to mint and in which order they are used.
List<String> webworkTemplateSubtree(
  WebworkDocument document,
  String templateId,
) {
  final order = <String>[];
  final seen = <String>{};
  void collect(String id) {
    if (!seen.add(id)) return;
    order.add(id);
    for (final child in document.sections[id]!.children) {
      if (!child.ref.isInternal) continue;
      final target = document.sections[child.ref.sectionId];
      if (target == null) continue;
      // Protected content is never deep-copied (D27 §2.2/§4.4): the slot
      // stays pointing at the original.
      if (webworkWithholdsPasswordContent(target)) continue;
      collect(target.id);
    }
  }

  if (document.sections.containsKey(templateId)) collect(templateId);
  return order;
}

WebworkSection _copy(
  WebworkSection original, {
  required String id,
  required DateTime at,
  required bool template,
  required WebworkRef Function(WebworkRef) remap,
}) => WebworkSection(
  id: id,
  headline: original.headline,
  type: original.type,
  categories: original.categories,
  content: webworkRemapBodyRefs(original, remap),
  children: [
    for (final child in original.children) child.withRef(remap(child.ref)),
  ],
  created: at,
  modified: at,
  presentation: original.presentation,
  template: template,
  // No `source` (§3.1 field 11): an anchor names one external object, and a
  // stamped copy is a new section that was ingested from nowhere.
);
