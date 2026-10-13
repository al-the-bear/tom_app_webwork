/// The Workspace area (D36 §3, W18): the root and preset menus, the filter
/// and the hidden count, the tree, and the footer.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import '../file_tree.dart';
import '../reveal.dart';
import '../workspace_browser.dart';
import 'filter_editor.dart';
import 'kind_style.dart';

/// The id the D36 §11 quest view registers under; the folder menu offers it
/// only when a view of that id is registered.
const String webworkQuestViewId = 'quest';

/// Whether the folder [path] holds `overview.<its own name>.md` — the D36
/// §11.1 test for a quest-shaped folder.
bool webworkIsQuestShaped(WebworkFileTree tree, String path) {
  final name = path.isEmpty ? p.basename(tree.root) : path.split('/').last;
  final overview = 'overview.$name.md';
  return tree.exists(path.isEmpty ? overview : '$path/$overview');
}

/// The Workspace area's side panel.
class WebworkWorkspaceArea extends StatefulWidget {
  final WebworkWorkspaceBrowser browser;

  /// The platform's folder picker; null hides *Add folder…*.
  final Future<String?> Function()? pickFolder;

  const WebworkWorkspaceArea({
    super.key,
    required this.browser,
    this.pickFolder,
  });

  @override
  State<WebworkWorkspaceArea> createState() => _WorkspaceAreaState();
}

class _WorkspaceAreaState extends State<WebworkWorkspaceArea> {
  late final AppLifecycleListener _lifecycle;

  WebworkWorkspaceBrowser get _browser => widget.browser;

  @override
  void initState() {
    super.initState();
    // D36 §3.4: without a watch, a refresh on coming back to the window.
    _lifecycle = AppLifecycleListener(onResume: () {
      if (!_browser.watching) unawaited(_browser.refresh());
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _browser,
        builder: (context, _) => Column(
          key: const Key('webwork-workspace-area'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Header(browser: _browser, pickFolder: widget.pickFolder),
            const Divider(height: 1),
            Expanded(child: _body(context)),
            const Divider(height: 1),
            _Footer(browser: _browser),
          ],
        ),
      );

  Widget _body(BuildContext context) {
    final root = _browser.current;
    final theme = Theme.of(context);
    Widget message(String text, {Widget? action}) => Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  text,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(fontStyle: FontStyle.italic),
                ),
                if (action != null) ...[const SizedBox(height: 8), action],
              ],
            ),
          ),
        );
    if (root == null) {
      return message(
        'No folder registered. Add one to browse its files.',
        action: widget.pickFolder == null
            ? null
            : FilledButton.tonal(
                key: const Key('webwork-workspace-add-first'),
                onPressed: () => _addFolder(_browser, widget.pickFolder!),
                child: const Text('Add folder…'),
              ),
      );
    }
    if (!_browser.rootExists(root)) {
      return message('The folder "${root.path}" does not exist any more. '
          'It stays listed until you remove it.');
    }
    final error = _browser.scanError;
    if (error != null) {
      return message('This folder could not be read: $error');
    }
    final model = _browser.model;
    if (model == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final rows = _flatten(model);
    if (rows.isEmpty) {
      return message(model.hiddenTotal == 0
          ? 'This folder is empty.'
          : 'No entries match this filter (${model.hiddenTotal} hidden).');
    }
    return ListView.builder(
      key: const Key('webwork-workspace-tree'),
      itemCount: rows.length,
      itemBuilder: (context, i) => _Row(
        browser: _browser,
        node: rows[i].$1,
        depth: rows[i].$2,
        hiddenInside: model.hiddenIn[rows[i].$1.path] ?? 0,
      ),
    );
  }

  List<(WebworkFileTreeNode, int)> _flatten(WebworkTreeModel model) {
    final out = <(WebworkFileTreeNode, int)>[];
    void visit(String dir, int depth) {
      for (final node in model.children[dir] ?? const <WebworkFileTreeNode>[]) {
        out.add((node, depth));
        if (node.isFolder && _browser.expanded.contains(node.path)) {
          visit(node.path, depth + 1);
        }
      }
    }

    visit('', 0);
    return out;
  }
}

Future<void> _addFolder(
  WebworkWorkspaceBrowser browser,
  Future<String?> Function() pickFolder,
) async {
  final path = await pickFolder();
  if (path == null) return;
  await browser.addRoot(path);
}

class _Header extends StatelessWidget {
  final WebworkWorkspaceBrowser browser;
  final Future<String?> Function()? pickFolder;

  const _Header({required this.browser, required this.pickFolder});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final root = browser.current;
    final model = browser.model;
    final state = browser.filterState;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('WORKSPACE', style: theme.textTheme.labelSmall),
          const SizedBox(height: 4),
          PopupMenuButton<_RootChoice>(
            key: const Key('webwork-workspace-root-menu'),
            tooltip: 'Choose the folder to browse',
            onSelected: (choice) => _onRoot(context, choice),
            itemBuilder: (context) => [
              for (final r in browser.roots)
                CheckedPopupMenuItem(
                  key: Key('webwork-workspace-root-${r.name}'),
                  value: _ShowRoot(r.path),
                  checked: r.path == root?.path,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(r.name),
                    subtitle: Text(
                      r.path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              if (browser.roots.isNotEmpty) const PopupMenuDivider(),
              if (pickFolder != null)
                const PopupMenuItem(
                  key: Key('webwork-workspace-add-root'),
                  value: _AddRoot(),
                  child: Text('Add folder…'),
                ),
              if (root != null) ...[
                const PopupMenuItem(
                  key: Key('webwork-workspace-rename-root'),
                  value: _RenameRoot(),
                  child: Text('Rename this root…'),
                ),
                const PopupMenuItem(
                  key: Key('webwork-workspace-remove-root'),
                  value: _RemoveRoot(),
                  child: Text('Remove from list'),
                ),
              ],
            ],
            child: _MenuFace(
              icon: Icons.account_tree_outlined,
              text: root?.name ?? 'No folder',
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: PopupMenuButton<_PresetChoice>(
                  key: const Key('webwork-workspace-preset-menu'),
                  enabled: root != null,
                  tooltip: 'Choose what the tree shows',
                  onSelected: (choice) => _onPreset(context, choice),
                  itemBuilder: (context) => [
                    for (final preset in browser.presets)
                      CheckedPopupMenuItem(
                        key: Key('webwork-workspace-preset-${preset.name}'),
                        value: _ChoosePreset(preset.name),
                        checked: preset.name == state.preset,
                        child: Text(preset.name),
                      ),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      key: Key('webwork-workspace-save-preset'),
                      value: _SavePreset(),
                      child: Text('Save as preset…'),
                    ),
                    const PopupMenuItem(
                      key: Key('webwork-workspace-manage-presets'),
                      value: _ManagePresets(),
                      child: Text('Manage presets…'),
                    ),
                  ],
                  child: _MenuFace(
                    icon: Icons.filter_list,
                    text: state.modified
                        ? '${browser.preset.name}, modified'
                        : browser.preset.name,
                  ),
                ),
              ),
              IconButton(
                key: const Key('webwork-workspace-filter'),
                tooltip: 'Edit the filter',
                visualDensity: VisualDensity.compact,
                onPressed: root == null
                    ? null
                    : () => showWebworkFilterEditor(context, browser),
                icon: const Icon(Icons.tune, size: 18),
              ),
            ],
          ),
          if (model != null && model.hiddenTotal > 0)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('webwork-workspace-hidden'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                onPressed: () => _showHidden(context, model),
                icon: const Icon(Icons.visibility_off_outlined, size: 16),
                label: Text('${model.hiddenTotal} hidden'),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _onRoot(BuildContext context, _RootChoice choice) async {
    switch (choice) {
      case _ShowRoot(:final path):
        await browser.selectRoot(path);
      case _AddRoot():
        if (pickFolder != null) await _addFolder(browser, pickFolder!);
      case _RenameRoot():
        final root = browser.current;
        if (root == null) return;
        final name = await _askText(context,
            title: 'Rename root', label: 'Name', initial: root.name);
        if (name != null) await browser.renameRoot(root.path, name);
      case _RemoveRoot():
        final root = browser.current;
        if (root != null) await browser.removeRoot(root.path);
    }
  }

  Future<void> _onPreset(BuildContext context, _PresetChoice choice) async {
    switch (choice) {
      case _ChoosePreset(:final name):
        await browser.selectPreset(name);
      case _SavePreset():
        final name = await _askText(context,
            title: 'Save as preset', label: 'Preset name');
        if (name == null) return;
        if (!await browser.saveAsPreset(name) && context.mounted) {
          webworkShowNotice(
            ScaffoldMessenger.maybeOf(context),
            kind: 'workspace-preset',
            message: '"$name" is a built-in preset; choose another name.',
          );
        }
      case _ManagePresets():
        await showWebworkPresetManager(context, browser);
    }
  }

  static Future<void> _showHidden(
    BuildContext context,
    WebworkTreeModel model,
  ) =>
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('webwork-workspace-hidden-list'),
          title: Text('${model.hiddenTotal} hidden by the filter'),
          content: SizedBox(
            width: 480,
            height: 360,
            child: ListView(
              children: [
                for (final h in [...model.hidden]
                  ..sort((a, b) => a.path.compareTo(b.path)))
                  ListTile(
                    dense: true,
                    title: Text(h.path),
                    subtitle: Text(h.rule),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      );
}

class _MenuFace extends StatelessWidget {
  final IconData icon;
  final String text;

  const _MenuFace({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          border: Border.all(color: Theme.of(context).dividerColor),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          children: [
            Icon(icon, size: 16),
            const SizedBox(width: 6),
            Expanded(
              child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            const Icon(Icons.arrow_drop_down, size: 18),
          ],
        ),
      );
}

sealed class _RootChoice {
  const _RootChoice();
}

class _ShowRoot extends _RootChoice {
  final String path;
  const _ShowRoot(this.path);
}

class _AddRoot extends _RootChoice {
  const _AddRoot();
}

class _RenameRoot extends _RootChoice {
  const _RenameRoot();
}

class _RemoveRoot extends _RootChoice {
  const _RemoveRoot();
}

sealed class _PresetChoice {
  const _PresetChoice();
}

class _ChoosePreset extends _PresetChoice {
  final String name;
  const _ChoosePreset(this.name);
}

class _SavePreset extends _PresetChoice {
  const _SavePreset();
}

class _ManagePresets extends _PresetChoice {
  const _ManagePresets();
}

class _Row extends StatelessWidget {
  final WebworkWorkspaceBrowser browser;
  final WebworkFileTreeNode node;
  final int depth;
  final int hiddenInside;

  const _Row({
    required this.browser,
    required this.node,
    required this.depth,
    required this.hiddenInside,
  });

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final scheme = Theme.of(context).colorScheme;
    final style = webworkTreeStyle(node, scheme);
    final open = node.isFolder && browser.expanded.contains(node.path);
    final root = browser.current!.path;
    final dirty = node.isFolder
        ? false
        : app.workspaceHost
                ?.isDirty(WebworkFileTab(root: root, path: node.path)) ??
            false;
    final text = Theme.of(context).textTheme.bodyMedium?.copyWith(
          // Dimmed is said by the strike-through and the secondary colour,
          // not by transparency, which put the name below AA (wonetestb4).
          color: style.dimmed ? scheme.onSurfaceVariant : style.color,
          decoration: style.dimmed ? TextDecoration.lineThrough : null,
        );
    return Listener(
      // Middle-click opens a fresh tab (D36 §3.3).
      onPointerDown: (event) {
        if (event.buttons == kMiddleMouseButton && !node.isFolder) {
          unawaited(_open(context, newTab: true));
        }
      },
      child: InkWell(
        key: Key('webwork-workspace-row-${node.path}'),
        onTap: () => node.isFolder
            ? browser.toggle(node.path)
            : unawaited(_open(context)),
        onSecondaryTapDown: (d) => unawaited(_menu(context, d.globalPosition)),
        onLongPress: () {
          final box = context.findRenderObject() as RenderBox?;
          unawaited(_menu(
            context,
            box?.localToGlobal(box.size.center(Offset.zero)) ?? Offset.zero,
          ));
        },
        child: Padding(
          padding: EdgeInsets.fromLTRB(8.0 + depth * 14, 3, 8, 3),
          child: Row(
            children: [
              SizedBox(
                width: 16,
                child: node.isFolder
                    ? Icon(
                        open ? Icons.expand_more : Icons.chevron_right,
                        size: 16,
                      )
                    : null,
              ),
              Icon(style.icon, size: 16, color: style.color),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  node.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text,
                ),
              ),
              if (dirty)
                const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Icon(Icons.circle, size: 8),
                ),
              if (style.badge case final badge?)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Text(badge,
                      style: Theme.of(context).textTheme.labelSmall),
                ),
              if (!node.entry.readable)
                const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Icon(Icons.lock_outline, size: 14),
                ),
              if (node.isFolder && hiddenInside > 0)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Tooltip(
                    message: '$hiddenInside hidden by the filter',
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.visibility_off_outlined,
                            size: 12, color: scheme.onSurfaceVariant),
                        const SizedBox(width: 2),
                        Text('$hiddenInside',
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String get _absolute => p.joinAll([browser.current!.path, ...node.path.split('/')]);

  Future<void> _open(BuildContext context, {bool newTab = false}) async {
    final app = WebworkAppState.of(context);
    if (node.kind == WebworkFileKind.document) {
      // D36 §3.3: a Webwork document opens through the lifecycle, key prompt
      // included — never as a plain file.
      await runWebworkOpen(context, pickLocator: (_) async => _absolute);
      return;
    }
    app.workspace.openFile(
      root: browser.current!.path,
      path: node.path,
      newTab: newTab,
    );
  }

  Future<void> _menu(BuildContext context, Offset at) async {
    final app = WebworkAppState.of(context);
    final tree = browser.tree!;
    final quest = node.isFolder &&
        app.paneViews.has(webworkQuestViewId) &&
        webworkIsQuestShaped(tree, node.path);
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        if (!node.isFolder) ...[
          const PopupMenuItem(value: 'open', child: Text('Open')),
          const PopupMenuItem(value: 'openNew', child: Text('Open in new tab')),
        ],
        if (node.isFolder) ...[
          if (quest)
            const PopupMenuItem(
                value: 'quest', child: Text('Open quest view')),
          const PopupMenuItem(value: 'newFile', child: Text('New file…')),
          const PopupMenuItem(value: 'newFolder', child: Text('New folder…')),
        ],
        const PopupMenuItem(value: 'rename', child: Text('Rename…')),
        const PopupMenuItem(value: 'delete', child: Text('Delete')),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'copyPath', child: Text('Copy path')),
        PopupMenuItem(value: 'reveal', child: Text(webworkRevealLabel)),
      ],
    );
    if (choice == null || !context.mounted) return;
    switch (choice) {
      case 'open':
        await _open(context);
      case 'openNew':
        await _open(context, newTab: true);
      case 'quest':
        app.workspace.openView(
          viewId: webworkQuestViewId,
          root: browser.current!.path,
          path: node.path,
        );
      case 'newFile' || 'newFolder':
        final name = await _askText(context,
            title: choice == 'newFile' ? 'New file' : 'New folder',
            label: 'Name');
        if (name == null || name.contains('/') || !context.mounted) return;
        await _guard(context, () async {
          await tree.create('${node.path}/$name',
              directory: choice == 'newFolder');
          browser.expanded.add(node.path);
          await browser.refresh();
        });
      case 'rename':
        final name = await _askText(context,
            title: 'Rename', label: 'Name', initial: node.name);
        if (name == null ||
            name == node.name ||
            name.contains('/') ||
            !context.mounted) {
          return;
        }
        final parent = p.posix.dirname(node.path);
        await _guard(context, () async {
          final target = parent == '.' ? name : '$parent/$name';
          await tree.rename(node.path, target);
          // A todo file's board lives beside it, by path (D36 §7.5).
          await browser.moveBoards(
            p.join(tree.root, node.path),
            p.join(tree.root, target),
          );
          await browser.refresh();
        });
      case 'delete':
        await _guard(context, () async {
          if (!await tree.trash(node.path)) {
            if (!context.mounted) return;
            final sure = await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Delete permanently?'),
                content: Text(
                  'There is no trash to move "${node.name}" to on this '
                  'system. Deleting it cannot be undone.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Delete'),
                  ),
                ],
              ),
            );
            if (sure != true) return;
            await tree.deletePermanently(node.path);
          }
          await browser.refresh();
        });
      case 'copyPath':
        await Clipboard.setData(ClipboardData(text: _absolute));
      case 'reveal':
        await webworkReveal(_absolute);
    }
  }

  static Future<void> _guard(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } on Object catch (error) {
      if (!context.mounted) return;
      webworkShowNotice(
        ScaffoldMessenger.maybeOf(context),
        kind: 'workspace-action',
        message: 'That did not work: $error',
      );
    }
  }
}

class _Footer extends StatelessWidget {
  final WebworkWorkspaceBrowser browser;

  const _Footer({required this.browser});

  @override
  Widget build(BuildContext context) {
    final root = browser.current;
    final style = Theme.of(context).textTheme.labelSmall;
    final truncated = browser.model?.truncated ?? false;
    return Padding(
      key: const Key('webwork-workspace-footer'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: root == null
          ? Text('No folder', style: style)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  [
                    browser.watching ? 'Watching' : 'Not watching',
                    if (truncated)
                      'stopped after ${WebworkWorkspaceBrowser.maxEntries} '
                          'entries',
                    if (browser.lastWriteLanded == false)
                      'settings not saved',
                  ].join(' · '),
                  style: style,
                ),
                Tooltip(
                  message: root.path,
                  child: Text(
                    webworkShortPath(root.path,
                        home: Platform.environment['HOME'] ??
                            Platform.environment['USERPROFILE']),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
              ],
            ),
    );
  }
}

/// A one-field dialog; null when cancelled or left empty.
Future<String?> _askText(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
}) async {
  final controller = TextEditingController(text: initial);
  try {
    final answer = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          key: const Key('webwork-workspace-ask'),
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: label),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('webwork-workspace-ask-ok'),
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    final trimmed = answer?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  } finally {
    controller.dispose();
  }
}

/// [path] as the footer shows it: the home folder as `~`, and a path of more
/// than four segments as its first segment, `…` and its last two — the
/// folder's own name is the part a reader needs, and an ellipsis at the end
/// would cut exactly that off. The full path is the footer's tooltip.
String webworkShortPath(String path, {String? home}) {
  var shown = path;
  var prefix = '';
  if (home != null && home.isNotEmpty && (path == home ||
      path.startsWith('$home/') || path.startsWith('$home\\'))) {
    prefix = '~';
    shown = path.substring(home.length);
  }
  final separator = shown.contains('\\') && !shown.contains('/') ? '\\' : '/';
  final segments = [
    for (final s in shown.split(separator))
      if (s.isNotEmpty) s,
  ];
  if (segments.isEmpty) return prefix.isEmpty ? path : prefix;
  final lead = prefix.isNotEmpty || shown.startsWith(separator)
      ? '$prefix$separator'
      : '';
  if (segments.length <= 4) return '$lead${segments.join(separator)}';
  return '$lead${segments.first}$separator…$separator'
      '${segments.sublist(segments.length - 2).join(separator)}';
}
