import '../model/change_event.dart';
import '../model/document.dart';
import '../model/section.dart';

/// Result of integrating external references into a host document (§3.5).
class WebworkIntegrationResult {
  /// Section ids copied into the host document.
  final List<String> integratedIds;

  const WebworkIntegrationResult({required this.integratedIds});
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
///
/// Runs as **one** D2 §7 group: an integration is a single act to the user,
/// however many sections and slot lists it rewrites, so undoing it must be one
/// act too — a half-integrated document has refs pointing at sections that are
/// no longer there.
///
/// **The host is checked before anything is copied.** A section to copy whose
/// UUID the host already holds — or that two of [externalDocs] both supply —
/// refuses the whole integration with a [StateError] naming the id and the
/// locator, and the host is untouched: copying it would overwrite the host's
/// own section, which is the one thing integration must never do. A
/// referenced section missing from its document is refused the same way.
WebworkIntegrationResult webworkIntegrateReferences({
  required WebworkDocument host,
  required Map<String, WebworkDocument> externalDocs,
  required bool deep,
  String label = 'Integrate references',
  WebworkChangeOrigin origin = WebworkChangeOrigin.user,
}) =>
    host.runGroup(
      label,
      () => _integrate(
        host: host,
        externalDocs: externalDocs,
        deep: deep,
        label: label,
        origin: origin,
      ),
    );

WebworkIntegrationResult _integrate({
  required WebworkDocument host,
  required Map<String, WebworkDocument> externalDocs,
  required bool deep,
  required String label,
  required WebworkChangeOrigin origin,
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

  // 2. Plan every copy (with transitive closure when deep), and check the plan
  //    against the host before anything is written.
  final plan = <String, Set<String>>{};
  final copiedFrom = <String, String>{};
  for (final entry in directTargets.entries) {
    final locator = entry.key;
    final external = externalDocs[locator]!;
    final toCopy = plan[locator] = <String>{};
    final queue = [...entry.value];
    while (queue.isNotEmpty) {
      final id = queue.removeLast();
      if (!toCopy.add(id)) continue;
      final section = external.sections[id];
      if (section == null) {
        throw StateError('Referenced section $id not found in $locator');
      }
      if (host.sections.containsKey(id)) {
        throw StateError(
          'Cannot integrate section $id from $locator: the host document '
          'already holds a section with that id',
        );
      }
      final other = copiedFrom[id];
      if (other != null) {
        throw StateError(
          'Cannot integrate section $id: both $other and $locator supply it',
        );
      }
      copiedFrom[id] = locator;
      if (deep) {
        for (final child in section.children) {
          if (child.ref.isInternal) queue.add(child.ref.sectionId);
        }
      }
    }
  }

  // 3. Copy sections in.
  for (final entry in plan.entries) {
    final locator = entry.key;
    final external = externalDocs[locator]!;
    for (final id in entry.value) {
      final copy = external.sections[id]!.clone();
      if (deep) {
        // Internal refs stay internal — the whole tree came along.
        // External refs of the copied section are kept as-is.
      } else {
        // Shallow: onward internal refs now point back into the external
        // document — rewrite them to external references.
        // The copy is still unowned here, so this write is a draft write — it
        // is the section's *arrival* that the stream reports, not the shape it
        // arrived in.
        webworkWriteChildren(
          copy,
          [
            for (final child in copy.children)
              child.ref.isInternal
                  ? child.withRef(child.ref.toExternal(locator))
                  : child,
          ],
          label: label,
          origin: origin,
        );
      }
      host.attachSection(copy, label: label, origin: origin);
      // A section copied in from another document brings the bytes its
      // images name (D21 §8): the host's store is the only one its next save
      // writes from.
      host.assets.copyReferenced(external.assets, [copy]);
      integrated.add(id);
    }
  }

  // 4. Rewrite the host's now-satisfied external refs to internal refs.
  for (final section in host.sections.values.toList()) {
    host.setChildren(
      section.id,
      [
        for (final child in section.children)
          _isSatisfiedExternal(child, directTargets)
              ? child.withRef(child.ref.toInternal())
              : child,
      ],
      label: label,
      origin: origin,
    );
  }

  integrated.sort();
  return WebworkIntegrationResult(integratedIds: integrated);
}

bool _isSatisfiedExternal(
  WebworkChild child,
  Map<String, Set<String>> directTargets,
) {
  final locator = child.ref.documentLocator;
  return locator != null &&
      (directTargets[locator]?.contains(child.ref.sectionId) ?? false);
}
