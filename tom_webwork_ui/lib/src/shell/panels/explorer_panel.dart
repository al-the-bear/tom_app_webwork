import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../../navigation/tree.dart';
import '../app_state.dart';

/// The Explorer activity area (spec_app_shell §2.1/§5.1): the section tree of
/// every open document. Selecting a node opens it as a tab in the active pane;
/// `$ref` and broken-reference badges mark cross-document and unresolved slots.
class WebworkExplorerPanel extends StatelessWidget {
  const WebworkExplorerPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final docs = app.workspace.documents;
    if (docs.isEmpty) {
      return const _EmptyPanel(message: 'No documents open.');
    }
    return ListView(
      key: const Key('webwork-explorer'),
      children: [
        for (final entry in docs.entries)
          _DocumentTree(locator: entry.key, document: entry.value),
      ],
    );
  }
}

class _DocumentTree extends StatelessWidget {
  final String locator;
  final WebworkDocument document;

  const _DocumentTree({required this.locator, required this.document});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final root = app.treeBuilder.build(document);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
          child: Row(
            children: [
              if (app.workspace.isDirty(locator))
                const Padding(
                  padding: EdgeInsets.only(right: 4),
                  child: Icon(Icons.circle, size: 8),
                ),
              Expanded(
                child: Text(
                  locator,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            ],
          ),
        ),
        if (root != null) _TreeRow(locator: locator, node: root),
      ],
    );
  }
}

class _TreeRow extends StatelessWidget {
  final String locator;
  final WebworkTreeNode node;

  const _TreeRow({required this.locator, required this.node});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: node.unresolved
              ? null
              : () => app.workspace
                  .openSection(locator: locator, sectionId: node.sectionId),
          child: Padding(
            padding: EdgeInsets.fromLTRB(8.0 + node.depth * 14, 4, 8, 4),
            child: Row(
              children: [
                Icon(_iconFor(node), size: 16),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    node.headline,
                    overflow: TextOverflow.ellipsis,
                    style: node.unresolved
                        ? const TextStyle(fontStyle: FontStyle.italic)
                        : null,
                  ),
                ),
                if (node.external || node.embedded || node.cycle)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Text(
                      _badge(node),
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
              ],
            ),
          ),
        ),
        for (final child in node.children)
          _TreeRow(locator: locator, node: child),
      ],
    );
  }

  static String _badge(WebworkTreeNode node) {
    if (node.cycle) return '↻';
    if (node.external) return '↗';
    if (node.embedded) return '⧉';
    return '';
  }

  static IconData _iconFor(WebworkTreeNode node) {
    if (node.unresolved) return Icons.link_off;
    switch (node.type) {
      case WebworkSectionType.container:
        return Icons.folder_outlined;
      case WebworkSectionType.text:
        return Icons.description_outlined;
      case WebworkSectionType.spreadsheet:
        return Icons.grid_on_outlined;
      case WebworkSectionType.todo:
        return Icons.checklist_outlined;
      case WebworkSectionType.kanban:
        return Icons.view_kanban_outlined;
      case WebworkSectionType.calendar:
        return Icons.calendar_month_outlined;
      case WebworkSectionType.password:
        return Icons.lock_outline;
      case WebworkSectionType.dataset:
        return Icons.table_chart_outlined;
      case WebworkSectionType.script:
        return Icons.code_outlined;
      case null:
        return Icons.help_outline;
    }
  }
}

class _EmptyPanel extends StatelessWidget {
  final String message;
  const _EmptyPanel({required this.message});

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            message,
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(fontStyle: FontStyle.italic),
          ),
        ),
      );
}
