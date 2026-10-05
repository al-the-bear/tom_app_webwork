/// The D31 §2.1 permission scope and the §2.2 guard — the one choke point
/// every agent tool target passes, read or write, in the fixed gate order.
///
/// **One function, five gates, one order** (D31 §2.2):
///
/// 1. **Structural password exclusion**, unconditional, before any scope
///    grant is consulted — asked of the D35 §4 proxy's own predicate
///    ([WebworkDomScope.hides], which asks the one S9 predicate), so the
///    guard and the handle cannot disagree about what is absent;
/// 2. the **write gate** — a write under a scope that does not allow one;
/// 3. the **type gate** — a target type outside [WebworkScope.allowedTypes];
/// 4. the **id gate** — a target id outside [WebworkScope.allowedIds];
/// 5. otherwise **allow**.
///
/// Reads face the same function: gate 2 cannot fire for them, and gates 1, 3
/// and 4 can. A denial names the gate that refused it ([WebworkScopeGate]),
/// which is what the D35 §6 trail records beside the reason.
library;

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

/// D31 §2.1 — what an invocation may touch. Immutable once minted;
/// least-privilege by construction.
final class WebworkScope {
  /// Null admits any id (still bounded by [allowedTypes] and [allowWrite]);
  /// otherwise exactly these section ids.
  final Set<String>? allowedIds;

  /// Which section types may be touched. Never holds a type whose content is
  /// withheld: the constructor refuses one.
  final Set<WebworkSectionType> allowedTypes;

  /// False is a read-only scope: every write tool is refused at gate 2.
  final bool allowWrite;

  WebworkScope({
    Set<String>? allowedIds,
    Set<WebworkSectionType>? allowedTypes,
    this.allowWrite = true,
  })  : allowedIds = allowedIds == null ? null : Set.unmodifiable(allowedIds),
        allowedTypes = Set.unmodifiable(allowedTypes ?? webworkScopeTypes) {
    for (final type in this.allowedTypes) {
      if (webworkTypeWithholdsContent(type)) {
        throw ArgumentError.value(
          type.name,
          'allowedTypes',
          'is not expressible in a scope: its sections are excluded before '
          'any scope is consulted',
        );
      }
    }
  }

  /// Every id, every type, writes allowed — what an invocation is minted with
  /// when nothing narrows it.
  static final WebworkScope unbounded = WebworkScope();

  /// Whether this scope admits every section the D35 §4 proxy carries: any
  /// id and every type. A script run reaches the whole proxy, so it is
  /// admitted only under such a scope.
  bool get coversWholeHandle =>
      allowedIds == null && allowedTypes.containsAll(webworkScopeTypes);

  @override
  String toString() => 'WebworkScope(ids: '
      '${allowedIds == null ? 'any' : allowedIds!.length}, types: '
      '${[for (final t in allowedTypes) t.name].join(',')}, '
      'write: $allowWrite)';
}

/// The gate a guard denial names (D31 §2.2) — its number, and the reason the
/// D35 §6 trail records.
enum WebworkScopeGate {
  passwordExclusion(1, 'password-excluded'),
  write(2, 'read-only'),
  type(3, 'type-out-of-scope'),
  id(4, 'id-out-of-scope');

  const WebworkScopeGate(this.number, this.auditReason);

  /// 1–4, the position in the fixed order. Gate 5 is "allow" and is never a
  /// denial.
  final int number;

  final String auditReason;
}

/// What a guard is asked about: one section a call reads or writes, or one it
/// is about to create.
final class WebworkGuardTarget {
  /// The section's id; null for a section being created, which has no id a
  /// scope could have named when it was minted.
  final String? id;

  final WebworkSectionType type;

  /// Gate 1's fact, taken from the proxy's predicate.
  final bool withheld;

  /// For a section being created: where it is slotted. Gate 4 admits a new
  /// section through its parent, because the parent is the scope's grant.
  final String? parentId;

  WebworkGuardTarget.section(WebworkSection section)
      : id = section.id,
        type = section.type,
        withheld = const WebworkDomScope().hides(section),
        parentId = null;

  WebworkGuardTarget.creating(this.type, {this.parentId})
      : id = null,
        withheld = webworkTypeWithholdsContent(type);
}

/// D31 §2.2 `guard(scope, mutation)`: the gate that denies [target], or null
/// when it is allowed (gate 5). [write] says whether the call writes it.
///
/// The order is the specification's and is the whole point: gate 1 is asked
/// before any grant is consulted, so a password target is refused as a
/// password target under every scope, including a read-only one and one whose
/// id set names it.
WebworkScopeGate? webworkGuard(
  WebworkScope scope,
  WebworkGuardTarget target, {
  required bool write,
}) {
  if (target.withheld) return WebworkScopeGate.passwordExclusion;
  if (write && !scope.allowWrite) return WebworkScopeGate.write;
  if (!scope.allowedTypes.contains(target.type)) return WebworkScopeGate.type;
  final ids = scope.allowedIds;
  if (ids != null) {
    final id = target.id;
    final parentId = target.parentId;
    final admitted =
        id != null ? ids.contains(id) : parentId != null && ids.contains(parentId);
    if (!admitted) return WebworkScopeGate.id;
  }
  return null;
}
