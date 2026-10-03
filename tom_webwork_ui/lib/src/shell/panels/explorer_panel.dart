import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../../lifecycle/close_flow.dart';
import '../../navigation/tree.dart';
import '../app_state.dart';
import '../document_properties.dart';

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
    // Resolved against the open documents, not against nothing: a child in
    // another open document rendered as `unresolved` in the Explorer while
    // sitting in a tab two panes over.
    final root = app.treeBuilder.build(document, resolver: app.resolver);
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

  /// D3 §2.4: expanding a reference into a document that is not loaded loads
  /// it — through the lifecycle's open path and the P8 key flow — into the
  /// hidden referenced set, and the tree then resolves through it. A failed
  /// load is retried by expanding again.
  void _expand(BuildContext context, WebworkAppState app, String unloaded) {
    app.referenced.retry(unloaded);
    unawaited(app.referenced.load(context, unloaded));
  }

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final unloaded = node.unloadedLocator;
    final failure =
        unloaded == null ? null : app.referenced.failureFor(unloaded);
    final loading = unloaded != null && app.referenced.isLoading(unloaded);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          key: unloaded == null
              ? null
              : Key('webwork-tree-expand-${node.sectionId}'),
          onTap: unloaded != null
              ? (loading ? null : () => _expand(context, app, unloaded))
              : node.unresolved
              ? null
              : () => app.workspace
                  .openSection(locator: locator, sectionId: node.sectionId),
          // §8: printing is invokable "at any node of the tree", and this is
          // the tree. The menu is on the row rather than on a per-row button
          // because a button would sit on every row of a large document to be
          // used on almost none of them.
          onSecondaryTapDown: node.unresolved
              ? null
              : (details) => _showRowMenu(context, app, details.globalPosition),
          onLongPress: node.unresolved
              ? null
              : () => _showRowMenu(context, app, _rowCentre(context)),
          child: Padding(
            padding: EdgeInsets.fromLTRB(8.0 + node.depth * 14, 4, 8, 4),
            child: Row(
              children: [
                if (unloaded != null)
                  Tooltip(
                    message: failure == null
                        ? (loading
                            ? 'Loading "$unloaded"…'
                            : 'Expand to load "$unloaded"')
                        : '"$unloaded" is unavailable: $failure. Expand to '
                            'try again.',
                    child: Icon(
                      loading
                          ? Icons.downloading_outlined
                          : failure != null
                              ? Icons.cloud_off_outlined
                              : Icons.chevron_right,
                      size: 16,
                    ),
                  )
                else if (node.unresolvedMessage case final why?)
                  Tooltip(message: why, child: Icon(_iconFor(node), size: 16))
                else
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

  /// The §7/§8 actions, on the node they were invoked on.
  ///
  /// The two export commands are host commands and are offered only when a
  /// host is bound — an item that can never work is worse than an absent one.
  /// Document properties (D4 §5.1, woneprpd110) need no host, so the menu
  /// always has at least that.
  Future<void> _showRowMenu(
    BuildContext context,
    WebworkAppState app,
    Offset at,
  ) async {
    final actions = app.actions;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        at & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        if (actions != null) ...const [
          PopupMenuItem(
            key: Key('webwork-tree-print'),
            value: 'print',
            child: Text('Print or export…'),
          ),
          PopupMenuItem(
            key: Key('webwork-tree-copy-formatted'),
            value: 'copy',
            child: Text('Copy with formatting'),
          ),
        ],
        // D4 §4.4: the document of the row, which need not be the active
        // tab's. A host command — only a host can say where the copy goes.
        if (actions != null)
          const PopupMenuItem(
            key: Key('webwork-tree-save-as'),
            value: 'save-as',
            child: Text('Save as…'),
          ),
        const PopupMenuItem(
          key: Key('webwork-tree-document-properties'),
          value: 'properties',
          child: Text('Document properties…'),
        ),
        // The one way a document leaves the open set other than its last tab,
        // and the same D4 §4.5 guard: save / discard / cancel when dirty.
        const PopupMenuItem(
          key: Key('webwork-tree-close-document'),
          value: 'close',
          child: Text('Close document'),
        ),
      ],
    );
    if (choice == null || !context.mounted) return;
    // The row's own section id, not the active tab's: that difference is the
    // entire reason the commands take one.
    switch (choice) {
      case 'print':
        await actions!.printSection(context, sectionId: node.sectionId);
      case 'copy':
        await actions!.copyWithFormatting(context, sectionId: node.sectionId);
      case 'save-as':
        await actions!.saveDocumentAs(context, locator: locator);
      case 'properties':
        await showWebworkDocumentProperties(context, app, locator);
      case 'close':
        await runWebworkCloseDocument(context, locator);
    }
  }

  /// Where a long-press menu opens: the middle of the row that was pressed.
  /// A long press reports no position, and anchoring at the pointer is the
  /// whole grammar of a context menu.
  static Offset _rowCentre(BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return Offset.zero;
    return box.localToGlobal(box.size.center(Offset.zero));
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
