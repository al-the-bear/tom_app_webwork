/// D5 §4 — integrate-on-save: turning external references into internal
/// content.
///
/// The save flow (D4 §4.3, W12) hands the algorithm a list of
/// [WebworkIntegration]s — one per source document, each naming the sections
/// to bring in and whether to bring their trees along. [webworkIntegrateReferences]
/// applies them to the saving document as **one** undo group;
/// [webworkPreviewIntegration] runs the same plan without writing, so the
/// dialog can say what an integration would keep external before the user
/// commits to it; [webworkIntegrationSources] lists what the dialog offers.
library;

import '../model/asset.dart';
import '../model/change_event.dart';
import '../model/document.dart';
import '../model/locator.dart';
import '../model/password_exclusion.dart';
import '../model/ref.dart';
import '../model/ref_resolver.dart';
import '../model/section.dart';
import 'reference.dart';
import 'section_refs.dart';

/// How much of a source document an integration brings in (D5 §4.2 step 1).
enum WebworkIntegrationMode {
  /// The selected sections and their transitive closure within the source —
  /// every section reachable through their child slots and body references.
  deep,

  /// Exactly the selected sections; their onward references into the source
  /// become external references (the boundary points outward).
  shallow,
}

/// One integration (D5 §4.1): a source document, the sections of it to bring
/// in, and the mode.
class WebworkIntegration {
  /// The source document's locator **as the resolver keys it** — the
  /// absolute form, which is what [WebworkIntegrationSource.locator] reports.
  final String sourceLocator;

  /// The section UUIDs to integrate, each one a section the saving document
  /// references in the source. Null means **the whole document**: every
  /// section of it the saving document references.
  final Set<String>? sectionIds;

  final WebworkIntegrationMode mode;

  const WebworkIntegration({
    required this.sourceLocator,
    required this.mode,
    this.sectionIds,
  });

  @override
  String toString() => 'WebworkIntegration($sourceLocator, ${mode.name}, '
      '${sectionIds ?? 'all'})';
}

/// The D10 §3.4 reason a password section is kept external.
const webworkPasswordKeptExternalReason =
    'passwords cannot be integrated into a plaintext document';

/// A section an integration would have copied and did not, and why.
class WebworkKeptExternal {
  /// The source document, as the resolver keys it.
  final String sourceLocator;
  final String sectionId;
  final String headline;

  /// Why, as a clause: [webworkPasswordKeptExternalReason].
  final String reason;

  const WebworkKeptExternal({
    required this.sourceLocator,
    required this.sectionId,
    required this.headline,
    required this.reason,
  });

  /// The line the dialog shows: `kept external: <reason>`.
  String get message => 'kept external: $reason';

  @override
  String toString() => '$sourceLocator#$sectionId ($message)';
}

/// What an integration did — or, from [webworkPreviewIntegration], would do.
class WebworkIntegrationResult {
  /// Section ids copied into the saving document, sorted.
  final List<String> integratedIds;

  /// Section ids the saving document already held, so the existing copy was
  /// kept (D5 §4.2 step 2), sorted. References to them now resolve
  /// internally all the same: the same UUID is the same section.
  final List<String> dedupedIds;

  /// Sections that stay external references, with the reason (D10 §3.4).
  final List<WebworkKeptExternal> keptExternal;

  const WebworkIntegrationResult({
    required this.integratedIds,
    this.dedupedIds = const [],
    this.keptExternal = const [],
  });

  /// Whether the integration changed nothing.
  bool get isEmpty => integratedIds.isEmpty && dedupedIds.isEmpty;
}

/// Raised when an integration cannot run. Nothing has been written: the
/// whole set is planned before the first write, and the group it runs in is
/// rolled back whole on any failure after that.
class WebworkIntegrationRefused implements Exception {
  /// The source document the refusal is about.
  final String sourceLocator;

  /// The reason, in a sentence a person can act on.
  final String reason;

  const WebworkIntegrationRefused(this.sourceLocator, this.reason);

  @override
  String toString() => 'WebworkIntegrationRefused($sourceLocator): $reason';
}

/// One external document the saving document references — a row of the W12
/// dialog.
class WebworkIntegrationSource {
  /// The document's locator as the resolver keys it (absolute when the
  /// saving document's own locator is known).
  final String locator;

  /// The locators as the saving document writes them, in first-seen order.
  /// Usually one; two relative spellings of one document are one source.
  final List<String> written;

  /// The section UUIDs the saving document references in it, in first-seen
  /// order (slots before body references, sections in map order).
  final List<String> sectionIds;

  /// The document, when the resolver has it loaded; null when it is not.
  final WebworkDocument? document;

  const WebworkIntegrationSource({
    required this.locator,
    required this.written,
    required this.sectionIds,
    required this.document,
  });
}

/// Every external document [host] references, with the sections it
/// references there — what the W12 dialog lists. Empty when the document has
/// no external references, which is when the dialog is not shown.
///
/// Each reference is resolved from [host] (base-aware, D1 §4.1). References
/// across storage backends (D3 §2.2) are left out: they never resolve, so
/// nothing could be copied from them. A reference that names [host] itself
/// by locator is not external either.
List<WebworkIntegrationSource> webworkIntegrationSources(
  WebworkDocument host, {
  required WebworkDocumentResolver resolver,
}) {
  final hostLocator = resolver.locatorOf(host);
  final written = <String, List<String>>{};
  final ids = <String, List<String>>{};
  for (final section in host.sections.values) {
    for (final ref in webworkOutgoingRefs(section)) {
      final w = ref.documentLocator;
      if (w == null) continue;
      if (resolver.crossBackendFrom(host, w) != null) continue;
      final locator = resolver.locatorFrom(host, w);
      if (locator == hostLocator) continue;
      final spellings = written[locator] ??= [];
      if (!spellings.contains(w)) spellings.add(w);
      final list = ids[locator] ??= [];
      if (!list.contains(ref.sectionId)) list.add(ref.sectionId);
    }
  }
  return [
    for (final locator in ids.keys)
      WebworkIntegrationSource(
        locator: locator,
        written: List.unmodifiable(written[locator]!),
        sectionIds: List.unmodifiable(ids[locator]!),
        document: resolver.documentAt(locator),
      ),
  ];
}

/// Integrates [integrations] into [host] — the D5 §4.2 algorithm.
///
/// For each integration, against the saving document *S* = [host] and the
/// source *O* (read through [resolver]):
///
/// 1. **Collect.** `deep`: the selected sections plus everything they reach
///    in *O* through child slots **and** body references (`webwork_embed`
///    blocks, sheet section cells, script markers). `shallow`: exactly the
///    selected sections.
/// 2. **Dedupe.** A collected UUID *S* already holds — or an earlier
///    integration in the same set copied — is not copied: the existing copy
///    wins and is never overwritten, and a deep walk stops there.
/// 3. **Copy**, retaining UUIDs, `created` and `modified`, content unchanged
///    except for rewritten references. A copy arrives with no history.
/// 4. **Rewrite**, in every slot and every body reference alike: a reference
///    to a collected section becomes `#<uuid>`; from a copy, a reference to a
///    section of *O* that was not collected becomes `<O>#<uuid>`, and one into
///    a third document stays external with its locator **re-relativized**
///    against *S*'s location ([webworkRelativeLocator]). Every reference is
///    resolved from the document that holds it.
///
/// **Passwords.** When [hostEncrypted] is false, a password section is never
/// copied (D10 §3.4): it stays an external reference and is reported in
/// [WebworkIntegrationResult.keptExternal] as "kept external: passwords
/// cannot be integrated into a plaintext document".
///
/// **One undo group**, labelled [label]: the whole set undoes in one step,
/// and any failure rolls the whole set back. Every source, every selected
/// section and the backend of every source are checked before the first
/// write; a failure there is a [WebworkIntegrationRefused] (or, for a source
/// on another storage backend, a [WebworkReferenceRefused]) with [host]
/// untouched.
WebworkIntegrationResult webworkIntegrateReferences({
  required WebworkDocument host,
  required List<WebworkIntegration> integrations,
  required WebworkDocumentResolver resolver,
  required bool hostEncrypted,
  String label = 'Integrate references',
  WebworkChangeOrigin origin = WebworkChangeOrigin.user,
}) {
  final plan = _plan(host, integrations, resolver, hostEncrypted);
  if (plan.isEmpty) return plan.result;
  host.runGroup(label, () => _apply(host, plan, resolver, label, origin));
  // Images a copied section shows travel with it (D21 §8): the host's store
  // is the only one its next save writes from. After the group, because an
  // asset adoption has no inverse to roll back.
  for (final entry in plan.copiesBySource.entries) {
    host.assets.copyReferenced(
      plan.sources[entry.key]!.assets,
      webworkReferencedAssetIds([
        for (final id in entry.value) host.sections[id]!,
      ]),
    );
  }
  return plan.result;
}

/// What [webworkIntegrateReferences] would do with the same arguments,
/// without writing anything — the W12 dialog's preview of what stays
/// external. Refuses exactly as the integration would.
WebworkIntegrationResult webworkPreviewIntegration({
  required WebworkDocument host,
  required List<WebworkIntegration> integrations,
  required WebworkDocumentResolver resolver,
  required bool hostEncrypted,
}) =>
    _plan(host, integrations, resolver, hostEncrypted).result;

class _Plan {
  /// Source locator → the source document.
  final Map<String, WebworkDocument> sources = {};

  /// Source locator → the ids collected from it (copied or deduped): the
  /// references `<source>#<id>` that now resolve internally.
  final Map<String, Set<String>> satisfied = {};

  /// Source locator → the ids copied from it, in collection order.
  final Map<String, List<String>> copiesBySource = {};

  final List<String> deduped = [];
  final List<WebworkKeptExternal> keptExternal = [];

  bool get isEmpty => satisfied.values.every((ids) => ids.isEmpty);

  WebworkIntegrationResult get result => WebworkIntegrationResult(
        integratedIds: [
          for (final ids in copiesBySource.values) ...ids,
        ]..sort(),
        dedupedIds: [...deduped]..sort(),
        keptExternal: List.unmodifiable(keptExternal),
      );
}

_Plan _plan(
  WebworkDocument host,
  List<WebworkIntegration> integrations,
  WebworkDocumentResolver resolver,
  bool hostEncrypted,
) {
  final plan = _Plan();
  final hostLocator = resolver.locatorOf(host);
  final referenced = {
    for (final source in webworkIntegrationSources(host, resolver: resolver))
      source.locator: source.sectionIds,
  };
  final copied = <String>{};
  for (final integration in integrations) {
    final locator = integration.sourceLocator;
    if (hostLocator != null) {
      final crossing =
          webworkCrossBackendReference(holder: hostLocator, written: locator);
      if (crossing != null) throw WebworkReferenceRefused.crossingBackend(crossing);
    }
    final source = resolver.documentAt(locator);
    if (source == null) {
      throw WebworkIntegrationRefused(
        locator,
        '"$locator" could not be read, so nothing was integrated.',
      );
    }
    if (identical(source, host)) {
      throw WebworkIntegrationRefused(
          locator, 'a document cannot be integrated into itself.');
    }
    final held = referenced[locator] ?? const <String>[];
    final roots = integration.sectionIds?.toList() ?? held;
    for (final id in roots) {
      if (!held.contains(id)) {
        throw WebworkIntegrationRefused(
          locator,
          'section $id is not referenced from this document, so there is '
          'nowhere for it to go.',
        );
      }
      if (!source.sections.containsKey(id)) {
        throw WebworkIntegrationRefused(
          locator,
          'section $id is not in "$locator"; its reference is broken, and a '
          'broken reference cannot be integrated.',
        );
      }
    }
    plan.sources[locator] = source;
    final satisfied = plan.satisfied[locator] ??= {};
    final copies = plan.copiesBySource[locator] ??= [];
    final seen = <String>{};
    final queue = [...roots.reversed];
    while (queue.isNotEmpty) {
      final id = queue.removeLast();
      if (!seen.add(id)) continue;
      // Dedupe: the host's own copy — or one an earlier integration brought
      // in — wins, and is never overwritten.
      if (host.sections.containsKey(id) || copied.contains(id)) {
        if (satisfied.add(id) && !plan.deduped.contains(id)) {
          plan.deduped.add(id);
        }
        continue;
      }
      final section = source.sections[id];
      // A broken internal reference inside the source is a value (D1 §4.3):
      // the deep walk leaves it, and it stays a reference into the source.
      if (section == null) continue;
      if (webworkWithholdsPasswordContent(section) && !hostEncrypted) {
        plan.keptExternal.add(WebworkKeptExternal(
          sourceLocator: locator,
          sectionId: id,
          headline: section.headline,
          reason: webworkPasswordKeptExternalReason,
        ));
        continue;
      }
      satisfied.add(id);
      copied.add(id);
      copies.add(id);
      if (integration.mode == WebworkIntegrationMode.deep) {
        final onward = [
          for (final ref in webworkOutgoingRefs(section))
            if (ref.isInternal) ref.sectionId,
        ];
        queue.addAll(onward.reversed);
      }
    }
  }
  return plan;
}

void _apply(
  WebworkDocument host,
  _Plan plan,
  WebworkDocumentResolver resolver,
  String label,
  WebworkChangeOrigin origin,
) {
  final hostLocator = resolver.locatorOf(host);
  String fromHost(String absolute) => hostLocator == null
      ? absolute
      : webworkRelativeLocator(from: hostLocator, to: absolute);
  bool isSatisfied(String locator, String id) =>
      plan.satisfied[locator]?.contains(id) ?? false;

  // The copies, each reference resolved from the source that holds it and
  // written as the host has to read it.
  final copies = <WebworkSection>[];
  for (final entry in plan.copiesBySource.entries) {
    final sourceLocator = entry.key;
    final source = plan.sources[sourceLocator]!;
    WebworkRef remap(WebworkRef ref) {
      final written = ref.documentLocator;
      if (written == null) {
        return isSatisfied(sourceLocator, ref.sectionId)
            ? ref
            : ref.toExternal(fromHost(sourceLocator));
      }
      // A reference that never resolved from the source does not start to by
      // moving; it is kept as written.
      if (resolver.crossBackendFrom(source, written) != null) return ref;
      final absolute = resolver.locatorFrom(source, written);
      if (absolute == hostLocator || isSatisfied(absolute, ref.sectionId)) {
        return ref.toInternal();
      }
      if (absolute == sourceLocator) {
        return ref.toExternal(fromHost(sourceLocator));
      }
      return ref.toExternal(fromHost(absolute));
    }

    for (final id in entry.value) {
      final original = source.sections[id]!;
      copies.add(WebworkSection(
        id: original.id,
        headline: original.headline,
        type: original.type,
        categories: original.categories,
        content: webworkRemapBodyRefs(original, remap),
        children: [
          for (final child in original.children) child.withRef(remap(child.ref)),
        ],
        created: original.created,
        modified: original.modified,
        presentation: original.presentation,
        template: original.template,
        source: original.source,
      ));
    }
  }

  // The host's own references to what was collected now resolve internally —
  // slots and body references together, so the two never disagree.
  WebworkRef remapHost(WebworkRef ref) {
    final written = ref.documentLocator;
    if (written == null) return ref;
    if (resolver.crossBackendFrom(host, written) != null) return ref;
    return isSatisfied(resolver.locatorFrom(host, written), ref.sectionId)
        ? ref.toInternal()
        : ref;
  }

  for (final section in host.sections.values.toList()) {
    // Both writes are no-ops when nothing changes, and record nothing.
    if (_bodyCanHoldRefs.contains(section.type)) {
      host.updateContent(
        section.id,
        webworkRemapBodyRefs(section, remapHost),
        label: label,
        origin: origin,
      );
    }
    host.setChildren(
      section.id,
      [
        for (final child in section.children)
          child.withRef(remapHost(child.ref)),
      ],
      label: label,
      origin: origin,
    );
  }

  for (final copy in copies) {
    host.attachSection(copy, label: label, origin: origin);
  }
}

/// The section types whose body can hold a reference ([webworkRemapBodyRefs]).
const _bodyCanHoldRefs = {
  WebworkSectionType.text,
  WebworkSectionType.spreadsheet,
  WebworkSectionType.script,
};
