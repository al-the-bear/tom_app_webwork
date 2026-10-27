/// The D31 §2.1 permission scope over Webwork sections, and the targets the
/// §2.2 guard is asked about.
///
/// The scope and the guard are `tom_core_agentic`'s `agent_tools.dart` ([AgentScope],
/// [agentGuard]): five gates in one fixed order. What is Webwork's is how a
/// section becomes a target: its kind is its section type's name, and gate 1
/// — the **structural password exclusion** — is the D35 §4 proxy's own
/// predicate ([WebworkDomScope.hides], which asks the one S9 predicate), so the
/// guard and the handle cannot disagree about what is absent.
library;

import 'package:meta/meta.dart';
import 'package:tom_core_agentic/agent_tools.dart';

import '../model/password_exclusion.dart';
import '../model/section.dart';
import '../scripting/dom.dart';

/// The section types a scope may name: every type but those whose content is
/// withheld — `password` is **inexpressible** (D35 §10), because gate 1 has
/// already refused it whatever a scope says. [WebworkSectionType.unknown] is
/// in it: an opaque section (D6 §1) is a section the proxy carries, so a scope
/// that admits every type admits it too.
final Set<WebworkSectionType> webworkScopeTypes = Set.unmodifiable({
  for (final type in WebworkSectionType.values)
    if (!webworkTypeWithholdsContent(type)) type,
});

/// The kind names of [webworkScopeTypes] — what [AgentScope.covers] is asked
/// about for an operation that reaches the whole proxy.
final Set<String> webworkScopeKinds = Set.unmodifiable({
  for (final type in webworkScopeTypes) type.name,
});

/// D31 §2.1 — what an invocation may touch, over Webwork sections: any id or
/// exactly [allowedIds], the section types in [allowedTypes] (every scope
/// type when null), and writes when [allowWrite].
///
/// Refuses a type whose content is withheld: its sections are excluded
/// before any scope is consulted, so naming it would state a grant that can
/// never take effect.
AgentScope webworkScope({
  Set<String>? allowedIds,
  Set<WebworkSectionType>? allowedTypes,
  bool allowWrite = true,
}) {
  final types = allowedTypes ?? webworkScopeTypes;
  for (final type in types) {
    if (webworkTypeWithholdsContent(type)) {
      throw ArgumentError.value(
        type.name,
        'allowedTypes',
        'is not expressible in a scope: its sections are excluded before '
            'any scope is consulted',
      );
    }
  }
  return AgentScope(
    allowedIds: allowedIds,
    allowedKinds: {for (final type in types) type.name},
    allowWrite: allowWrite,
  );
}

/// The section types [scope] admits — how a test reads a scope back in the
/// terms it was minted in.
@visibleForTesting
Set<WebworkSectionType> webworkScopeTypesOf(AgentScope scope) => {
  for (final type in webworkScopeTypes)
    if (scope.admitsKind(type.name)) type,
};

/// Whether [scope] admits every section the D35 §4 proxy carries: any id and
/// every type. A script run reaches the whole proxy, so it is admitted only
/// under such a scope.
bool webworkScopeCoversWholeHandle(AgentScope scope) =>
    scope.covers(webworkScopeKinds);

/// The guard target for an existing [section]: its type's name as the kind,
/// and gate 1's fact from the proxy's predicate.
AgentGuardTarget webworkGuardTarget(WebworkSection section) => AgentGuardTarget(
  id: section.id,
  kind: section.type.name,
  excluded: const WebworkDomScope().hides(section),
);

/// The guard target for a section about to be created as [type] under
/// [parentId]. Gate 4 admits it through its parent.
AgentGuardTarget webworkCreatingTarget(
  WebworkSectionType type, {
  String? parentId,
}) => AgentGuardTarget.creating(
  type.name,
  parentId: parentId,
  excluded: webworkTypeWithholdsContent(type),
);
