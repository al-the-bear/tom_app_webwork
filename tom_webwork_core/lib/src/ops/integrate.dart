import '../model/document.dart';
import '../model/section.dart';

/// Result of integrating external references into a host document (§3.5).
class IntegrationResult {
  /// Section ids copied into the host document.
  final List<String> integratedIds;

  const IntegrationResult({required this.integratedIds});
}

/// Turns external references into internal content ("integrate references on
/// save", §3.5). Mutates [host] in place.
///
/// For every child ref pointing into a document present in [externalDocs]
/// (keyed by locator):
///
/// * **deep** — copies the referenced section **and its whole transitive
///   tree**, retaining UUIDs; every integrated ref `<doc>#<uuid>` is
///   rewritten to `#<uuid>`.
/// * **shallow** — copies **only the directly-referenced sections**; their
///   onward internal refs are rewritten to new external references
///   (`#<uuid>` → `<doc>#<uuid>`).
IntegrationResult integrateReferences({
  required WebworkDocument host,
  required Map<String, WebworkDocument> externalDocs,
  required bool deep,
}) {
  final integrated = <String>[];

  // 1. Collect the direct external targets per locator.
  final directTargets = <String, Set<String>>{};
  for (final section in host.sections.values) {
    for (final child in section.children) {
      final locator = child.ref.documentLocator;
      if (locator != null && externalDocs.containsKey(locator)) {
        (directTargets[locator] ??= {}).add(child.ref.sectionId);
      }
    }
  }

  // 2. Copy sections in (with transitive closure when deep).
  for (final entry in directTargets.entries) {
    final locator = entry.key;
    final external = externalDocs[locator]!;
    final toCopy = <String>{};
    final queue = [...entry.value];
    while (queue.isNotEmpty) {
      final id = queue.removeLast();
      if (!toCopy.add(id)) continue;
      final section = external.sections[id];
      if (section == null) {
        throw StateError('Referenced section $id not found in $locator');
      }
      if (deep) {
        for (final child in section.children) {
          if (child.ref.isInternal) queue.add(child.ref.sectionId);
        }
      }
    }
    for (final id in toCopy) {
      final copy = external.sections[id]!.clone();
      if (deep) {
        // Internal refs stay internal — the whole tree came along.
        // External refs of the copied section are kept as-is.
      } else {
        // Shallow: onward internal refs now point back into the external
        // document — rewrite them to external references.
        copy.children = [
          for (final child in copy.children)
            child.ref.isInternal
                ? child.withRef(child.ref.toExternal(locator))
                : child,
        ];
      }
      host.add(copy);
      integrated.add(id);
    }
  }

  // 3. Rewrite the host's now-satisfied external refs to internal refs.
  for (final section in host.sections.values) {
    section.children = [
      for (final child in section.children)
        _isSatisfiedExternal(child, directTargets)
            ? child.withRef(child.ref.toInternal())
            : child,
    ];
  }

  integrated.sort();
  return IntegrationResult(integratedIds: integrated);
}

bool _isSatisfiedExternal(
  WebworkChild child,
  Map<String, Set<String>> directTargets,
) {
  final locator = child.ref.documentLocator;
  return locator != null &&
      (directTargets[locator]?.contains(child.ref.sectionId) ?? false);
}
