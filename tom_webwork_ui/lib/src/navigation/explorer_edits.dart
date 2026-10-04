/// The structural edits the Explorer makes (D4 §6.1): drag to reorder or
/// re-parent, and the two bulk operations over a selection.
///
/// Each is **one** D2 §7 undo entry, written through the §2.3 mutation API
/// and nothing else. They are functions over a document rather than widget
/// code so the refusals — a move into its own subtree, a move of the root —
/// are decided in one place that a test can reach without a drag.
library;

import 'package:tom_webwork_core/tom_webwork_core.dart';

/// One child slot of the Explorer's tree: the section a row stands for and
/// where it hangs. What a dragged row carries, and what it is dropped on.
class WebworkExplorerSlot {
  /// The open document whose tree the row is in.
  final String locator;

  /// The section the row stands for.
  final String sectionId;

  /// The parent the slot is in, or null for a document's root row.
  final String? parentId;

  /// The slot's position in [parentId]'s children, or null for a root row.
  final int? index;

  /// Whether the tree accepts the slot as a move — false for the root and an
  /// embedded slot, which [webworkMoveTreeSlot] would refuse. Such a row is
  /// still dragged, to open it in a pane (D4 §2.2); the tree's rows just do
  /// not offer to take it.
  final bool movable;

  const WebworkExplorerSlot({
    required this.locator,
    required this.sectionId,
    this.parentId,
    this.index,
    this.movable = true,
  });
}

/// Where a drop lands relative to the row it is dropped on.
enum WebworkTreeDrop { before, inside, after }

/// The label every Explorer move records — what Undo names.
const webworkExplorerMoveLabel = 'Move section';

/// Moves [slot] to [drop] of [target] in [document] through §2.3 `moveChild`.
///
/// Answers null when the slot moved or was already where it was dropped, and
/// the sentence to show when the move is refused:
///
/// - the root of a document — it hangs from no slot, so there is nothing to
///   move (D2 §2.3: every mutation leaves a document with its root);
/// - a move into another document — `moveChild` is a document's own;
/// - an **embedded** slot (D5 §1.1): it is placed by a block of its parent's
///   body, so a different parent or position would leave the block pointing at
///   a slot that is not there;
/// - a move that would put a section inside itself or its own subtree. The
///   tree would merely cut such a cycle (§6.1), so nothing would break on
///   screen — but the section would vanish from its old place and reappear
///   nowhere, which is a data loss the user did not ask for.
String? webworkMoveTreeSlot(
  WebworkDocument document,
  WebworkExplorerSlot slot,
  WebworkExplorerSlot target,
  WebworkTreeDrop drop, {
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
}) {
  final fromParentId = slot.parentId;
  final fromIndex = slot.index;
  if (fromParentId == null || fromIndex == null) {
    return 'The root of a document stays where it is.';
  }
  if (slot.locator != target.locator) {
    return 'A section moves within its own document. Use a reference to '
        'show it in another one.';
  }
  final from = document.sections[fromParentId];
  if (from == null ||
      fromIndex >= from.children.length ||
      from.children[fromIndex].ref.sectionId != slot.sectionId) {
    return 'That section is held by another document.';
  }
  // A drag that ends on the row it started from: nothing was asked.
  if (target.parentId == fromParentId && target.index == fromIndex) {
    return null;
  }
  final moving = from.children[fromIndex];
  if (moving.embedded) {
    return 'An embedded section moves with the block that embeds it.';
  }

  // Where it goes: the target itself for "inside", the target's parent beside
  // it otherwise. A root row has no beside, so a drop there means inside.
  final besideRoot = target.parentId == null || target.index == null;
  final inside = drop == WebworkTreeDrop.inside || besideRoot;
  final toParentId = inside ? target.sectionId : target.parentId!;
  final to = document.sections[toParentId];
  if (to == null) return 'That place is in another document.';

  if (toParentId == slot.sectionId ||
      _reaches(document, moving.ref, toParentId, resolver, {})) {
    return 'A section cannot be moved into itself.';
  }

  var toIndex = inside
      ? to.children.length
      : target.index! + (drop == WebworkTreeDrop.after ? 1 : 0);
  if (toParentId == fromParentId) {
    // moveChild inserts into the list *after* the removal, so every position
    // past the slot's own shifts down by one.
    if (toIndex > fromIndex) toIndex -= 1;
    if (toIndex == fromIndex) return null;
  }
  document.moveChild(
    fromParentId,
    fromIndex,
    toParentId,
    toIndex,
    label: webworkExplorerMoveLabel,
  );
  return null;
}

/// Whether [targetId] is [ref]'s section or anywhere below it, following
/// references as the tree does — across documents through [resolver].
bool _reaches(
  WebworkDocument document,
  WebworkRef ref,
  String targetId,
  WebworkDocumentResolver resolver,
  Set<String> seen,
) {
  final section = document.resolveRef(ref, resolver: resolver);
  if (section == null) return false;
  if (section.id == targetId) return true;
  if (!seen.add(section.id)) return false;
  final holder = section.document ?? document;
  for (final child in section.children) {
    if (_reaches(holder, child.ref, targetId, resolver, seen)) return true;
  }
  return false;
}

// ── Bulk categories ───────────────────────────────────────────────────────

/// Why [name] is not a category (D2 §3.2), or null when it is.
///
/// Asked of core's own resolver rather than restated, so the dialog refuses
/// exactly what the model would.
String? webworkCategoryProblem(String name) {
  try {
    // As an addition, so a name that itself starts with `+` or `-` is
    // refused as one rather than read as the prefix.
    const WebworkCategoryResolver().apply(['+$name'], const {});
    return null;
  } on FormatException catch (e) {
    return e.message;
  }
}

/// [categories] with [name] added to the section's **effective** set, in the
/// §3.1 mode the list is already in.
///
/// An empty list inherits, so adding a bare name to it would switch it to
/// *replace* and cut every inherited category — `+name` keeps them. A
/// replace-mode list takes the bare name. A modify-mode list drops whatever it
/// said about the name and ends with `+name`, since entries apply in order.
List<String> webworkCategoriesWith(List<String> categories, String name) {
  if (categories.isEmpty) return ['+$name'];
  if (!_modifies(categories)) {
    return categories.contains(name) ? categories : [...categories, name];
  }
  return [
    for (final entry in categories)
      if (entry != name && entry != '+$name' && entry != '-$name') entry,
    '+$name',
  ];
}

/// [categories] with [name] removed from the section's effective set.
///
/// A replace-mode list loses the entry; when that was its last one the list
/// would become empty, which §3.1 reads as *inherit* — so it becomes `-name`
/// instead, the nearest thing the syntax has to "what it inherits, without
/// this".
List<String> webworkCategoriesWithout(List<String> categories, String name) {
  if (categories.isEmpty) return ['-$name'];
  if (!_modifies(categories)) {
    final kept = [for (final entry in categories) if (entry != name) entry];
    return kept.isEmpty ? ['-$name'] : kept;
  }
  return [
    for (final entry in categories)
      if (entry != name && entry != '+$name' && entry != '-$name') entry,
    '-$name',
  ];
}

bool _modifies(List<String> categories) =>
    categories.any((c) => c.startsWith('+') || c.startsWith('-'));

/// Adds [add] to and removes [remove] from the effective categories of every
/// section in [sectionIds], as **one** undo entry.
///
/// Answers how many sections changed. Ids the document does not hold are
/// skipped: a selection outlives nothing, but a concurrent merge can.
int webworkEditSectionCategories(
  WebworkDocument document,
  Iterable<String> sectionIds, {
  List<String> add = const [],
  List<String> remove = const [],
}) {
  var changed = 0;
  document.runGroup('Edit categories', () {
    for (final id in sectionIds) {
      final section = document.sections[id];
      // An opaque section (D6 §1) is kept as it was read: a selection that
      // includes one edits the others.
      if (section == null || section.isOpaque) continue;
      var next = section.categories;
      for (final name in remove) {
        next = webworkCategoriesWithout(next, name);
      }
      for (final name in add) {
        next = webworkCategoriesWith(next, name);
      }
      if (document.updateCategories(id, next, label: 'Edit categories') !=
          null) {
        changed++;
      }
    }
  });
  return changed;
}

/// Deletes every section in [sectionIds] (§2.3 `deleteSection`) as **one**
/// undo entry. The root is refused by core; the caller does not offer it.
void webworkDeleteSections(
  WebworkDocument document,
  Iterable<String> sectionIds,
) {
  document.runGroup('Delete sections', () {
    for (final id in sectionIds) {
      document.deleteSection(id, label: 'Delete sections');
    }
  });
}
