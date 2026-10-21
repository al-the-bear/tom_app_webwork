import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tom_core_query/tom_core_query.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../../actions/action_focus.dart';
import '../../actions/action_table.dart';
import '../../actions/context_menu_seam.dart';
import '../../content/content_view_registry.dart';
import '../../lifecycle/close_flow.dart';
import '../../navigation/explorer_bulk_flow.dart';
import '../../navigation/explorer_controller.dart';
import '../../navigation/explorer_edits.dart';
import '../../navigation/tree.dart';
import '../app_state.dart';
import '../dialogs.dart';
import '../document_properties.dart';
import '../shell_actions.dart';
import 'toc_panel.dart';

/// The Explorer activity area (D4 §6.1, W2): the section tree of every open
/// document as one root each, the TOC of the active document as a sub-panel,
/// and the LOCATIONS section the next document is opened from.
///
/// The tree folds, follows the active tab (reveal-on-activate), marks every
/// section with unsaved work, moves a section by drag-and-drop through
/// `moveChild`, and selects several sections for the bulk category and delete
/// operations. `$ref` and broken-reference badges mark cross-document and
/// unresolved slots.
///
/// [tocSubPanel] is off on a phone, where the TOC has a hamburger tab of its
/// own (D4 §6.3) and a second copy would only take height from the tree.
class WebworkExplorerPanel extends StatefulWidget {
  final bool tocSubPanel;

  const WebworkExplorerPanel({super.key, this.tocSubPanel = true});

  @override
  State<WebworkExplorerPanel> createState() => _WebworkExplorerPanelState();
}

class _WebworkExplorerPanelState extends State<WebworkExplorerPanel> {
  final _activeRow = GlobalKey(debugLabel: 'webwork-explorer-active-row');

  /// A freshly mounted panel scrolls to the active row once, even though the
  /// tab it shows was revealed before the panel existed.
  bool _scrollPending = true;

  Future<void> _scrollToActive() async {
    _scrollPending = false;
    final target = _activeRow.currentContext;
    if (target == null || !target.mounted) return;
    // Two policies, each a no-op unless the row is past its edge: the row is
    // brought into view without moving a list that already shows it.
    await Scrollable.ensureVisible(
      target,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
    if (!target.mounted) return;
    await Scrollable.ensureVisible(
      target,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    return ListenableBuilder(
      listenable: app.explorer,
      builder: (context, _) => _build(context, app),
    );
  }

  Widget _build(BuildContext context, WebworkAppState app) {
    final explorer = app.explorer;
    final docs = app.workspace.documents;
    explorer.retain(docs.keys);

    final active = app.workspace.activeTab;
    final activeDoc = active == null ? null : docs[active.documentLocator];
    if (active != null && activeDoc != null) {
      final trail = app.treeBuilder
          .pathTo(activeDoc, active.sectionId, resolver: app.resolver);
      if (trail.isNotEmpty &&
          explorer.revealIfChanged(
              active.documentLocator, active.sectionId, trail)) {
        _scrollPending = true;
      }
    }
    if (_scrollPending) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => unawaited(_scrollToActive()));
    }

    // Every open document's unsaved sections at once: a row may stand for a
    // section held by another open document than the tree it sits in.
    final unsaved = {
      for (final document in docs.values) ...document.unsavedSectionIds,
    };
    final reveal = _RevealTarget(
      locator: active?.documentLocator,
      sectionId: active?.sectionId,
      key: _activeRow,
    );
    // D4 §2.1: the Categories area's filter. The sections that carry it —
    // effective, with `/`-descendants — and, so they stay where they are, the
    // path down to each.
    final filter = app.effectiveCategoryFilter;
    final matching = filter == null
        ? null
        : {
            for (final entry in app.search.entries)
              if (entry.categoriesEffective
                  .any((c) => tomCoversPath(filter, c)))
                entry.sectionId,
          };

    return Column(
      key: const Key('webwork-explorer-panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (filter != null)
          _CategoryFilterBar(category: filter),
        if (explorer.selection.length > 1)
          _BulkBar(
            locator: explorer.selectionLocator!,
            selection: explorer.selection,
          ),
        Expanded(
          flex: 3,
          child: docs.isEmpty
              ? const _EmptyPanel(message: 'No documents open.')
              : ListView(
                  key: const Key('webwork-explorer'),
                  children: [
                    for (final entry in docs.entries)
                      _DocumentTree(
                        locator: entry.key,
                        document: entry.value,
                        unsaved: unsaved,
                        reveal: reveal,
                        matching: matching,
                      ),
                  ],
                ),
        ),
        if (widget.tocSubPanel) ...[
          const Divider(height: 1),
          _SubPanelHeader(
            toggleKey: const Key('webwork-explorer-toc-toggle'),
            label: 'TOC',
            expanded: explorer.tocExpanded,
            onToggle: explorer.toggleToc,
          ),
          if (explorer.tocExpanded)
            const Expanded(flex: 2, child: WebworkTocPanel()),
        ],
        _LocationsSection(expanded: explorer.locationsExpanded),
      ],
    );
  }
}

/// Which row is the active tab's, handed the panel's key the first time a row
/// claims it — one row, where the section sits in several places.
class _RevealTarget {
  final String? locator;
  final String? sectionId;
  final GlobalKey key;
  WebworkTreeNode? _claimant;

  _RevealTarget({
    required this.locator,
    required this.sectionId,
    required this.key,
  });

  /// The key for [node] when it is the claimant. Idempotent for the claimant
  /// itself, because a row rebuilds on its own — a drag hovering over it —
  /// and losing the key there would rebuild the row's subtree mid-drag.
  GlobalKey? claim(String locator, WebworkTreeNode node) {
    if (_claimant != null) return identical(_claimant, node) ? key : null;
    if (node.unresolved) return null;
    if (locator != this.locator || node.sectionId != sectionId) return null;
    _claimant = node;
    return key;
  }
}

class _DocumentTree extends StatelessWidget {
  final String locator;
  final WebworkDocument document;
  final Set<String> unsaved;
  final _RevealTarget reveal;

  /// The ids of the sections the category filter keeps, or null unfiltered.
  final Set<String>? matching;

  const _DocumentTree({
    required this.locator,
    required this.document,
    required this.unsaved,
    required this.reveal,
    required this.matching,
  });

  /// The section ids in the order their rows are drawn — what a ⇧-click
  /// selects a range of. Folded subtrees are not drawn, so they are not in it.
  static void _visible(
    WebworkExplorerController explorer,
    String locator,
    WebworkTreeNode node,
    Set<String>? shown,
    List<String> into,
  ) {
    if (!node.unresolved) into.add(node.sectionId);
    if (explorer.isFolded(locator, node)) return;
    for (final child in node.children) {
      if (shown != null &&
          !shown.contains(WebworkExplorerController.nodeKey(locator, child))) {
        continue;
      }
      _visible(explorer, locator, child, shown, into);
    }
  }

  /// Collects the fold keys of the nodes a filter keeps: those whose section
  /// it [matching] and every node on the path down to one. Answers whether
  /// [node] is kept.
  static bool _keep(
    String locator,
    WebworkTreeNode node,
    Set<String> matching,
    Set<String> into,
  ) {
    var kept = !node.unresolved && matching.contains(node.sectionId);
    for (final child in node.children) {
      if (_keep(locator, child, matching, into)) kept = true;
    }
    if (kept) into.add(WebworkExplorerController.nodeKey(locator, node));
    return kept;
  }

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    // Resolved against the open documents, not against nothing: a child in
    // another open document rendered as `unresolved` in the Explorer while
    // sitting in a tab two panes over.
    final root = app.treeBuilder.build(document, resolver: app.resolver);
    final filter = matching;
    Set<String>? shown;
    if (filter != null && root != null) {
      shown = {};
      // A document with nothing in the category is left out altogether.
      if (!_keep(locator, root, filter, shown)) return const SizedBox.shrink();
    }
    final visible = <String>[];
    if (root != null) _visible(app.explorer, locator, root, shown, visible);
    return Column(
      key: Key('webwork-explorer-document-$locator'),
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
        if (root != null)
          _TreeRow(
            locator: locator,
            document: document,
            node: root,
            parentId: null,
            index: null,
            unsaved: unsaved,
            visible: visible,
            reveal: reveal,
            shown: shown,
          ),
      ],
    );
  }
}

class _TreeRow extends StatefulWidget {
  final String locator;
  final WebworkDocument document;
  final WebworkTreeNode node;

  /// The section whose child slot this row is, and the slot's position there;
  /// both null for the root row.
  final String? parentId;
  final int? index;

  final Set<String> unsaved;
  final List<String> visible;
  final _RevealTarget reveal;

  /// The fold keys a category filter keeps, or null when nothing filters.
  final Set<String>? shown;

  const _TreeRow({
    required this.locator,
    required this.document,
    required this.node,
    required this.parentId,
    required this.index,
    required this.unsaved,
    required this.visible,
    required this.reveal,
    required this.shown,
  });

  @override
  State<_TreeRow> createState() => _TreeRowState();
}

class _TreeRowState extends State<_TreeRow> {
  final _row = GlobalKey();

  /// Where a drag hovering over this row would land, for the indicator.
  WebworkTreeDrop? _hover;

  WebworkTreeNode get node => widget.node;
  String get locator => widget.locator;

  WebworkExplorerSlot get _slot => WebworkExplorerSlot(
        locator: locator,
        sectionId: node.sectionId,
        parentId: widget.parentId,
        index: widget.index,
        movable: _movable,
      );

  /// Whether the row's section is one of this tree's document's own — what a
  /// selection and a bulk operation can act on.
  bool get _held =>
      !node.unresolved && widget.document.sections.containsKey(node.sectionId);

  /// Whether this row's slot can be moved within the tree: a slot of this
  /// document, not the root, and not an embedded one (see
  /// [webworkMoveTreeSlot]). Every resolved row can be dragged — onto a pane,
  /// to open it there (D4 §2.2) — but only these are accepted by the tree.
  bool get _movable {
    final parentId = widget.parentId;
    final index = widget.index;
    if (parentId == null || index == null || node.embedded) return false;
    final parent = widget.document.sections[parentId];
    return parent != null &&
        index < parent.children.length &&
        parent.children[index].ref.sectionId == node.sectionId;
  }

  /// D3 §2.4: expanding a reference into a document that is not loaded loads
  /// it — through the lifecycle's open path and the P8 key flow — into the
  /// hidden referenced set, and the tree then resolves through it. A failed
  /// load is retried by expanding again.
  void _expand(WebworkAppState app, String unloaded) {
    app.referenced.retry(unloaded);
    unawaited(app.referenced.load(context, unloaded));
  }

  void _activate(WebworkAppState app) {
    final keys = HardwareKeyboard.instance;
    final explorer = app.explorer;
    if (_held && (keys.isMetaPressed || keys.isControlPressed)) {
      explorer.toggleSelected(locator, node.sectionId);
      return;
    }
    if (_held && keys.isShiftPressed) {
      explorer.selectRange(locator, node.sectionId, widget.visible);
      return;
    }
    explorer.select(locator, node.sectionId);
    // D12 §3.3: this row is now where the commands act, in both hosts.
    app.setTreeFocus(WebworkTreeFocus(locator: locator, node: node));
    // A row standing for a section of another open document opens it there,
    // where it can be edited, rather than as a tab of a document that does
    // not hold it.
    final holder = _held
        ? locator
        : app.workspace.documents.entries
            .where((e) => e.value.sections.containsKey(node.sectionId))
            .map((e) => e.key)
            .firstOrNull;
    if (holder == null) return;
    app.workspace.openSection(locator: holder, sectionId: node.sectionId);
  }

  /// The drop zone of [global], a pointer position: the top and bottom third
  /// of the row put the slot beside it, the middle inside it. A root row has
  /// no beside, and an unresolved one no inside.
  WebworkTreeDrop _zone(Offset global) {
    if (widget.parentId == null) return WebworkTreeDrop.inside;
    final box = _row.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return WebworkTreeDrop.inside;
    final y = box.globalToLocal(global).dy;
    final third = box.size.height / 3;
    if (y < third) return WebworkTreeDrop.before;
    if (y > 2 * third || node.unresolved) return WebworkTreeDrop.after;
    return WebworkTreeDrop.inside;
  }

  void _drop(WebworkAppState app, WebworkExplorerSlot slot, Offset at) {
    final zone = _zone(at);
    setState(() => _hover = null);
    final refusal = webworkMoveTreeSlot(
      widget.document,
      slot,
      _slot,
      zone,
      resolver: app.resolver,
    );
    if (refusal == null) return;
    tomShowNotice(
      ScaffoldMessenger.maybeOf(context),
      kind: 'tree-move-refused',
      key: const Key('webwork-tree-move-refused'),
      message: refusal,
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final explorer = app.explorer;
    final scheme = Theme.of(context).colorScheme;
    final unloaded = node.unloadedLocator;
    final failure =
        unloaded == null ? null : app.referenced.failureFor(unloaded);
    final loading = unloaded != null && app.referenced.isLoading(unloaded);
    final folded = explorer.isFolded(locator, node);
    final selected = explorer.isSelected(locator, node.sectionId);
    final dirty = !node.unresolved && widget.unsaved.contains(node.sectionId);

    final line = Container(
      key: _row,
      decoration: BoxDecoration(
        color: _hover == WebworkTreeDrop.inside
            ? scheme.primaryContainer
            : selected
                ? scheme.secondaryContainer
                : null,
        border: Border(
          top: _hover == WebworkTreeDrop.before
              ? BorderSide(color: scheme.primary, width: 2)
              : BorderSide.none,
          bottom: _hover == WebworkTreeDrop.after
              ? BorderSide(color: scheme.primary, width: 2)
              : BorderSide.none,
        ),
      ),
      padding: EdgeInsets.fromLTRB(4.0 + node.depth * 14, 4, 8, 4),
      child: Row(
        children: [
          if (node.hasChildren)
            InkWell(
              key: Key('webwork-tree-fold-${node.sectionId}'),
              onTap: () => explorer.toggleFold(locator, node),
              child: Icon(
                folded ? Icons.chevron_right : Icons.expand_more,
                size: 16,
              ),
            )
          else
            const SizedBox(width: 16),
          const SizedBox(width: 2),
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
            Tooltip(
              message: why,
              child: Icon(
                _iconFor(node),
                // A slot whose part could not be read (D33 §2.5) is marked
                // apart from a broken reference: the section is in the
                // container, and the file is what needs mending.
                key: node.unresolvedReason ==
                        WebworkUnresolvedReason.unreadablePart
                    ? Key('webwork-tree-unreadable-${node.sectionId}')
                    : null,
                size: 16,
              ),
            )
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
          if (dirty)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Icon(
                Icons.circle,
                key: Key('webwork-tree-dirty-${node.sectionId}'),
                size: 8,
              ),
            ),
        ],
      ),
    );

    final tappable = InkWell(
      key: unloaded == null
          ? Key('webwork-tree-row-${node.sectionId}')
          : Key('webwork-tree-expand-${node.sectionId}'),
      onTap: unloaded != null
          ? (loading ? null : () => _expand(app, unloaded))
          : node.unresolved
              ? null
              : () => _activate(app),
      // §8: printing is invokable "at any node of the tree", and this is
      // the tree. The menu is on the row rather than on a per-row button
      // because a button would sit on every row of a large document to be
      // used on almost none of them.
      onSecondaryTapDown: node.unresolved
          ? null
          : (details) => _showRowMenu(app, details.globalPosition),
      onLongPress:
          node.unresolved ? null : () => _showRowMenu(app, _rowCentre()),
      child: line,
    );

    // Each layer is its own final: the drag target's builder is a closure,
    // and one that captured a reassigned variable would build itself.
    final Widget dragged;
    if (!node.unresolved && unloaded == null) {
      final platform = Theme.of(context).platform;
      final touch = platform == TargetPlatform.android ||
          platform == TargetPlatform.iOS ||
          platform == TargetPlatform.fuchsia;
      dragged = Draggable<WebworkExplorerSlot>(
        data: _slot,
        // On a touch screen a vertical swipe scrolls the tree; a drag starts
        // sideways. A mouse has no such conflict.
        affinity: touch ? Axis.horizontal : null,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: Material(
          elevation: 4,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Text(node.headline),
          ),
        ),
        childWhenDragging: Opacity(opacity: 0.4, child: tappable),
        child: tappable,
      );
    } else {
      dragged = tappable;
    }

    final row = DragTarget<WebworkExplorerSlot>(
      onWillAcceptWithDetails: (details) =>
          details.data.locator == locator && details.data.movable,
      onMove: (details) {
        final zone = _zone(details.offset);
        if (zone != _hover) setState(() => _hover = zone);
      },
      onLeave: (_) => setState(() => _hover = null),
      onAcceptWithDetails: (details) =>
          _drop(app, details.data, details.offset),
      builder: (context, candidate, rejected) => dragged,
    );

    final revealKey = widget.reveal.claim(locator, node);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (revealKey != null) KeyedSubtree(key: revealKey, child: row) else row,
        if (!folded)
          for (var i = 0; i < node.children.length; i++)
            if (widget.shown?.contains(WebworkExplorerController.nodeKey(
                    locator, node.children[i])) ??
                true)
              _TreeRow(
                locator: locator,
                document: widget.document,
                node: node.children[i],
                parentId: node.sectionId,
                index: i,
                unsaved: widget.unsaved,
                visible: widget.visible,
                reveal: widget.reveal,
                shown: widget.shown,
              ),
      ],
    );
  }

  /// The sections a row-menu command acts on: the selection when the row is
  /// part of it, the row alone otherwise — the file-manager rule.
  Set<String> _targets(WebworkAppState app) {
    final explorer = app.explorer;
    if (explorer.isSelected(locator, node.sectionId)) {
      return explorer.selection;
    }
    return {node.sectionId};
  }

  /// The row's menu: the shared `webwork.*` actions offered at this node
  /// (D12 §3.3 — the same table Forge's commands are generated from), then the
  /// §7/§8 host commands on the node they were invoked on, and the §6.1 bulk
  /// operations on the selection the node belongs to.
  ///
  /// The host commands are offered only when a host is bound — an item that
  /// can never work is worse than an absent one. Document properties (D4
  /// §5.1, woneprpd110) need no host, so the menu always has at least that.
  ///
  /// When a host draws context menus ([WebworkAppState.contextMenuHost]) the
  /// same list is handed to it with the row's focus, and the host draws the
  /// shared entries from the table — so a hosted Explorer's row menu is the
  /// host's menu with the same commands. A host with nothing on screen to
  /// draw on answers false, and the row draws its own.
  Future<void> _showRowMenu(WebworkAppState app, Offset at) async {
    app.setTreeFocus(WebworkTreeFocus(locator: locator, node: node));
    final focus = WebworkActionFocus.treeNode(app, locator, node);
    final own = _ownCommands(app);
    final host = app.contextMenuHost;
    if (host != null) {
      final drawn = await host(WebworkContextMenuRequest(
        context: context,
        focus: focus,
        at: at,
        own: own,
      ));
      if (drawn || !mounted) return;
    }
    final shared = webworkActionsAt(focus).toList();
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        at & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        for (final (index, action) in shared.indexed) ...[
          if (index > 0 && shared[index - 1].group != action.group)
            const PopupMenuDivider(),
          PopupMenuItem(
            key: Key('webwork-tree-${action.id}'),
            value: action.id,
            enabled: action.unavailable(app, focus) == null,
            child: Text(action.label),
          ),
        ],
        if (shared.isNotEmpty) const PopupMenuDivider(),
        for (final command in own)
          PopupMenuItem(
            key: Key('webwork-tree-${command.id}'),
            value: command.id,
            enabled: command.enabled,
            child: Text(command.label),
          ),
      ],
    );
    if (choice == null || !mounted) return;
    final chosen = shared.where((a) => a.id == choice).firstOrNull;
    if (chosen != null) {
      await chosen.invoke(context, app, focus);
      return;
    }
    await own.firstWhere((c) => c.id == choice).run();
  }

  /// The row's own commands, in menu order. Each acts on the row's own
  /// section id, not the active tab's: that difference is the entire reason
  /// the commands take one. Every command is started from the context as it
  /// is when chosen, and nothing reads it once one has run.
  List<WebworkFrameCommand> _ownCommands(WebworkAppState app) {
    final actions = app.actions;
    final targets = _targets(app);
    final deletable = _held &&
        targets.any((id) => id != widget.document.rootId);
    return [
      if (actions != null) ...[
        WebworkFrameCommand(
          id: 'print',
          label: '${webworkHostAction('webwork.print').label}…',
          run: () => actions.printSection(context, sectionId: node.sectionId),
        ),
        WebworkFrameCommand(
          id: 'copy-formatted',
          label: webworkHostAction('webwork.copyFormatted').label,
          run: () =>
              actions.copyWithFormatting(context, sectionId: node.sectionId),
        ),
        // D4 §4.4: the document of the row, which need not be the active
        // tab's. A host command — only a host can say where the copy goes.
        WebworkFrameCommand(
          id: 'save-as',
          label: webworkHostAction('webwork.saveAs').label,
          run: () => actions.saveDocumentAs(context, locator: locator),
        ),
      ],
      if (_held)
        WebworkFrameCommand(
          id: 'categories',
          label: targets.length > 1
              ? 'Categories of ${targets.length} sections…'
              : 'Categories…',
          run: () => runWebworkBulkCategories(context,
              locator: locator, sectionIds: targets),
        ),
      if (deletable)
        WebworkFrameCommand(
          id: 'delete',
          label: targets.length > 1
              ? 'Delete ${targets.length} sections…'
              : 'Delete section…',
          run: () => runWebworkBulkDelete(context,
              locator: locator, sectionIds: targets),
        ),
      WebworkFrameCommand(
        id: 'document-properties',
        label: 'Document properties…',
        run: () => showWebworkDocumentProperties(context, app, locator),
      ),
      // The one way a document leaves the open set other than its last tab,
      // and the same D4 §4.5 guard: save / discard / cancel when dirty.
      WebworkFrameCommand(
        id: 'close-document',
        label: 'Close document',
        run: () => runWebworkCloseDocument(context, locator),
      ),
    ];
  }

  /// Where a long-press menu opens: the middle of the row that was pressed.
  /// A long press reports no position, and anchoring at the pointer is the
  /// whole grammar of a context menu.
  Offset _rowCentre() {
    final box = _row.currentContext?.findRenderObject() as RenderBox?;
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
    if (node.unresolvedReason == WebworkUnresolvedReason.unreadablePart) {
      return Icons.error_outline;
    }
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
      // An opaque section (D6 §1): a type this build does not know.
      case WebworkSectionType.unknown:
        return Icons.extension_off_outlined;
      case null:
        return Icons.help_outline;
    }
  }
}

/// W2's multi-select bar: what is selected, and the two bulk operations.
///
/// Handed the selection rather than reading it, so the panel's rebuild on an
/// Explorer change reaches it — a `const` bar would be skipped.
class _BulkBar extends StatelessWidget {
  final String locator;
  final Set<String> selection;

  const _BulkBar({required this.locator, required this.selection});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final explorer = app.explorer;
    final root = app.workspace.documents[locator]?.rootId;
    final deletable = selection.any((id) => id != root);
    return Container(
      key: const Key('webwork-explorer-bulk-bar'),
      color: Theme.of(context).colorScheme.secondaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${selection.length} selected',
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
          IconButton(
            key: const Key('webwork-explorer-bulk-categories'),
            visualDensity: VisualDensity.compact,
            tooltip: 'Categories…',
            icon: const Icon(Icons.label_outline, size: 18),
            onPressed: () => runWebworkBulkCategories(context,
                locator: locator, sectionIds: selection),
          ),
          IconButton(
            key: const Key('webwork-explorer-bulk-delete'),
            visualDensity: VisualDensity.compact,
            tooltip: deletable
                ? 'Delete…'
                : 'The root of a document is not deleted.',
            icon: const Icon(Icons.delete_outline, size: 18),
            onPressed: deletable
                ? () => runWebworkBulkDelete(context,
                    locator: locator, sectionIds: selection)
                : null,
          ),
          IconButton(
            key: const Key('webwork-explorer-bulk-clear'),
            visualDensity: VisualDensity.compact,
            tooltip: 'Clear the selection',
            icon: const Icon(Icons.close, size: 18),
            onPressed: explorer.clearSelection,
          ),
        ],
      ),
    );
  }
}

/// The Categories area's filter, as the Explorer shows it: which category the
/// tree is narrowed to, and the way back to the whole tree.
class _CategoryFilterBar extends StatelessWidget {
  final String category;

  const _CategoryFilterBar({required this.category});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    return Container(
      key: const Key('webwork-explorer-category-filter'),
      color: Theme.of(context).colorScheme.secondaryContainer,
      padding: const EdgeInsets.fromLTRB(8, 2, 0, 2),
      child: Row(
        children: [
          const Icon(Icons.filter_alt_outlined, size: 16),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              'Category: $category',
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            key: const Key('webwork-explorer-category-filter-clear'),
            visualDensity: VisualDensity.compact,
            tooltip: 'Show every section',
            icon: const Icon(Icons.close, size: 16),
            onPressed: () => app.setCategoryFilter(null),
          ),
        ],
      ),
    );
  }
}

/// W2's LOCATIONS section: ⊕ opens a document through the host's
/// `openDocument` — the D3 §1.2 location picker and `runWebworkOpen` — and,
/// when the host keeps a `locations` group, each registered location is a row
/// that opens from there. Absent with no host, which could open nothing.
class _LocationsSection extends StatelessWidget {
  final bool expanded;

  const _LocationsSection({required this.expanded});

  static IconData _icon(String locator) =>
      switch (WebworkStorageTier.of(locator)) {
        WebworkStorageTier.localFolder => Icons.folder_outlined,
        WebworkStorageTier.gitHub => Icons.cloud_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final actions = app.actions;
    if (actions == null) return const SizedBox.shrink();
    final browser = actions is WebworkLocationBrowser
        ? actions as WebworkLocationBrowser
        : null;
    final locations = browser?.registeredLocations ?? const [];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 1),
        _SubPanelHeader(
          toggleKey: const Key('webwork-explorer-locations-toggle'),
          label: 'LOCATIONS',
          expanded: expanded,
          onToggle: app.explorer.toggleLocations,
          trailing: IconButton(
            key: const Key('webwork-explorer-open'),
            visualDensity: VisualDensity.compact,
            tooltip: 'Open a document…',
            icon: const Icon(Icons.add_circle_outline, size: 18),
            onPressed: () => actions.openDocument(context),
          ),
        ),
        if (expanded && locations.isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 112),
            child: ListView(
              key: const Key('webwork-explorer-locations'),
              shrinkWrap: true,
              children: [
                for (final location in locations)
                  Tooltip(
                    message: location.locator,
                    child: InkWell(
                      key: Key('webwork-explorer-location-${location.locator}'),
                      onTap: () => browser!.openFrom(context, location.locator),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 4, 8, 4),
                        child: Row(
                          children: [
                            Icon(_icon(location.locator), size: 16),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                location.displayName.isEmpty
                                    ? location.locator
                                    : location.displayName,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// A sub-panel's heading: a fold toggle with its label, and an optional
/// action at the end.
class _SubPanelHeader extends StatelessWidget {
  final Key toggleKey;
  final String label;
  final bool expanded;
  final VoidCallback onToggle;
  final Widget? trailing;

  const _SubPanelHeader({
    required this.toggleKey,
    required this.label,
    required this.expanded,
    required this.onToggle,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) => InkWell(
        key: toggleKey,
        onTap: onToggle,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 4, 2),
          child: Row(
            children: [
              Icon(expanded ? Icons.expand_more : Icons.chevron_right,
                  size: 16),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      );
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
