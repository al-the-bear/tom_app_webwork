import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../shell/app_state.dart';
import 'tree.dart';
import '../content/section_editor_hosting.dart';

/// One sibling the breadcrumb's last crumb offers (D4 §6.2): a child slot of
/// the open section's parent, resolved.
class WebworkBreadcrumbSibling {
  /// The open document the section is opened in.
  final String locator;
  final WebworkSection section;

  /// Whether this is the slot the open section sits in.
  final bool current;

  const WebworkBreadcrumbSibling({
    required this.locator,
    required this.section,
    required this.current,
  });
}

/// The siblings of the last crumb of [trail] — every child slot of its parent
/// that resolves to a section an open document holds, in slot order — or an
/// empty list when the trail has no parent or the parent has no other child.
///
/// From the model rather than from the tree nodes, because a node carries no
/// document: a sibling reached through a `$ref` lives in another document, and
/// opening it under the tab's locator would open nothing.
List<WebworkBreadcrumbSibling> webworkBreadcrumbSiblings(
  WebworkAppState app,
  WebworkDocument document,
  List<WebworkTreeNode> trail,
) {
  if (trail.length < 2) return const [];
  final parent = document.sections[trail[trail.length - 2].sectionId];
  final current = trail.last;
  if (parent == null) return const [];
  final open = app.workspace.documents;
  final siblings = <WebworkBreadcrumbSibling>[];
  for (final child in parent.children) {
    final section = document.resolveRef(child.ref, resolver: app.resolver);
    if (section == null) continue;
    final holder = section.document;
    final locator = holder == null
        ? null
        : open.entries
            .where((e) => identical(e.value, holder))
            .map((e) => e.key)
            .firstOrNull;
    // Held only by a hidden referenced document (D3 §2.4): it resolves, but
    // there is no open document to give it a tab in.
    if (locator == null) continue;
    siblings.add(WebworkBreadcrumbSibling(
      locator: locator,
      section: section,
      current: section.id == current.sectionId,
    ));
  }
  return siblings.length < 2 ? const [] : siblings;
}

/// The last crumb's sibling dropdown (D4 §6.2): a small arrow beside the
/// crumb that lists the open section's siblings; choosing one opens it.
///
/// Absent when there is nothing to choose — a root, an only child.
class WebworkBreadcrumbSiblings extends StatelessWidget {
  /// The section the trail ends at.
  final WebworkSectionTarget target;
  final List<WebworkTreeNode> trail;

  const WebworkBreadcrumbSiblings({
    super.key,
    required this.target,
    required this.trail,
  });

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final document = app.workspace.documentAt(target.documentLocator);
    if (document == null) return const SizedBox.shrink();
    final siblings = webworkBreadcrumbSiblings(app, document, trail);
    if (siblings.isEmpty) return const SizedBox.shrink();
    return PopupMenuButton<WebworkBreadcrumbSibling>(
      key: const Key('webwork-breadcrumb-siblings'),
      tooltip: 'Sections beside this one',
      padding: EdgeInsets.zero,
      onSelected: (sibling) => app.workspace.openSection(
        locator: sibling.locator,
        sectionId: sibling.section.id,
      ),
      itemBuilder: (context) => [
        for (final sibling in siblings)
          PopupMenuItem(
            key: Key('webwork-breadcrumb-sibling-${sibling.section.id}'),
            value: sibling,
            enabled: !sibling.current,
            child: Text(
              sibling.section.headline.isEmpty
                  ? '(untitled)'
                  : sibling.section.headline,
              overflow: TextOverflow.ellipsis,
              style: sibling.current
                  ? const TextStyle(fontWeight: FontWeight.bold)
                  : null,
            ),
          ),
      ],
      child: const Icon(Icons.arrow_drop_down, size: 16),
    );
  }
}
