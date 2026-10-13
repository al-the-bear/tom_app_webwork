/// The body of a `container` section (D4 §3.7, D5 §6): its children.
///
/// A container holds no content of its own — its children are its content —
/// so a tab or an embed of one draws each child through the §3.7 frame
/// ([WebworkEmbedView]) one level deeper: rebased headlines, the D5 §6 cycle
/// guard and depth limit, the category line, and the control that opens the
/// child in a tab of its own (D6 §3.3). Each child can be collapsed to its
/// headline. An empty container says so.
///
/// **Order.** The embedded children come first, then the sub-sections, each
/// group in stored order. That is the D5 §7 walk order, in which print draws a
/// container: its projection is empty, its embedded children are part of its
/// page and follow the body, and its child sections come after (`subtree`
/// scope). A screen that drew the same children in another order would make
/// the printed page and the page on screen disagree about the same container.
///
/// The body places the embedded children itself, so it is registered with
/// `placesEmbeds: true` and [WebworkSectionBody] draws no slot list below it.
///
/// Lives in `tom_webwork_ui` beside the frame, because the container is the
/// one section type no content package owns.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'content_view_registry.dart';
import 'section_renderer.dart';

/// A container's children, each through the §3.7 frame.
class WebworkContainerBody extends StatefulWidget {
  const WebworkContainerBody({super.key, required this.data});

  final WebworkContentViewContext data;

  /// What an empty container says.
  static const String emptyText = 'This container holds no sections yet.';

  @override
  State<WebworkContainerBody> createState() => _WebworkContainerBodyState();
}

class _WebworkContainerBodyState extends State<WebworkContainerBody> {
  /// The children collapsed to their headline, by position in [_ordered].
  ///
  /// View state, kept for as long as this body is on screen and never
  /// written to the document: collapsing is how a reader looks at a
  /// container, not a change to it.
  final Set<String> _collapsed = {};

  WebworkContentViewContext get data => widget.data;

  /// The embedded children, then the sub-sections (the D5 §7 walk order).
  List<WebworkChild> get _ordered => [
        for (final c in data.section.children)
          if (c.embedded) c,
        for (final c in data.section.children)
          if (!c.embedded) c,
      ];

  @override
  Widget build(BuildContext context) {
    final children = _ordered;
    final theme = Theme.of(context);
    if (children.isEmpty) {
      return Padding(
        key: const Key('webwork-container-empty'),
        padding: const EdgeInsets.all(16),
        child: Text(
          WebworkContainerBody.emptyText,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontStyle: FontStyle.italic,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    final column = Column(
      key: Key('webwork-container-${data.section.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < children.length; i++)
          _child(context, children[i], i),
      ],
    );
    // In a tab (depth 0) the body fills the pane and scrolls; inside a host's
    // frame it takes its natural height and the host scrolls.
    return data.depth == 0
        ? SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: column,
          )
        : column;
  }

  Widget _child(BuildContext context, WebworkChild child, int index) {
    final key = '$index:${child.ref.encode()}';
    final collapsed = _collapsed.contains(key);
    final id = child.ref.sectionId;
    return Padding(
      key: ValueKey('webwork-container-child-$index'),
      padding: EdgeInsets.only(top: index == 0 ? 0 : 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconButton(
            key: Key('webwork-container-toggle-$id'),
            tooltip: collapsed ? 'Expand' : 'Collapse',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 28, height: 28),
            iconSize: 18,
            icon: Icon(collapsed ? Icons.chevron_right : Icons.expand_more),
            onPressed: () => setState(() {
              if (!_collapsed.remove(key)) _collapsed.add(key);
            }),
          ),
          Expanded(
            child: collapsed
                ? _CollapsedChild(child: child, data: data)
                : WebworkEmbedView(
                    refString: child.ref.encode(),
                    scope: data.scope,
                    depth: data.depth + 1,
                    ancestors: {...data.ancestors, data.section.id},
                    inheritedCategories: data.categories,
                  ),
          ),
        ],
      ),
    );
  }
}

/// A collapsed child: its headline (or alias, or id) on one line.
class _CollapsedChild extends StatelessWidget {
  const _CollapsedChild({required this.child, required this.data});

  final WebworkChild child;
  final WebworkContentViewContext data;

  @override
  Widget build(BuildContext context) {
    final resolved = data.scope.resolver(child.ref);
    final name = resolved != null && resolved.headline.isNotEmpty
        ? resolved.headline
        : (child.alias ?? child.ref.sectionId);
    return Padding(
      key: Key('webwork-container-collapsed-${child.ref.sectionId}'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context)
            .textTheme
            .bodyMedium
            ?.copyWith(fontWeight: FontWeight.bold),
      ),
    );
  }
}
