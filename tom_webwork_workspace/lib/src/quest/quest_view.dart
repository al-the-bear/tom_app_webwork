/// D36 §11: the quest view — a quest folder's AI files in one tab, modeled on
/// the VS Code extension's @WS Logs panel.
///
/// Every read goes through the D36 file-tree port: the quest folder's own
/// tree for its files and its `history/` pair, and a tree over the trail
/// bucket for Current Prompt — the one path that reaches outside the folder.
/// A sub-tab reads only the newest 256 KiB, and the view looks again every
/// [WebworkQuestViewController.pollInterval] and whenever the Workspace
/// browser reports a change, re-reading a file only when its size or its
/// modification time moved.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:tom_file_system/tom_file_system.dart';
import 'package:tom_file_editors/tom_file_editors.dart';
import 'package:tom_todo_ui/tom_todo_ui.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import '../todo_file/todo_file_host.dart';
import '../workspace_host.dart';
import 'quest_files.dart';

/// The quest view's state: the sub-tab, the session, the Current Prompt
/// variant, and the file shown.
class WebworkQuestViewController extends ChangeNotifier {
  WebworkQuestViewController({
    required this.quest,
    required TomFileSystem Function(String directory) treeFor,
    this.pollInterval = const Duration(seconds: 2),
  }) : _treeFor = treeFor;

  /// The quest folder, absolute.
  final String quest;

  /// How often the view looks for a changed file.
  final Duration pollInterval;

  final TomFileSystem Function(String directory) _treeFor;
  Timer? _timer;
  bool _disposed = false;

  WebworkQuestLogTab _tab = WebworkQuestLogTab.mdTrail;
  String _session = 'default';
  WebworkCurrentPromptVariant _variant = webworkCurrentPromptVariants.first;
  List<String> _sessions = webworkQuestBuiltInSessions;
  bool _bucketExists = false;

  String? _text;
  bool _loaded = false;
  int? _size;
  String? _shownKey;

  /// The quest's name — the folder's.
  String get name => p.basename(quest);

  WebworkQuestLogTab get tab => _tab;
  String get session => _session;
  WebworkCurrentPromptVariant get variant => _variant;

  /// The sessions the selector offers (§11.3).
  List<String> get sessions => _sessions;

  /// Whether the quest's trail bucket exists (§11.4).
  bool get bucketExists => _bucketExists;

  /// The file the sub-tab shows, or null for Todos.
  WebworkQuestLogFile? get file => webworkQuestLogFile(
        quest,
        _tab,
        session: _session,
        variant: _variant,
      );

  /// The text shown: the file's newest 256 KiB, or null when it does not
  /// exist (or has not been read yet — see [loaded]).
  String? get text => _text;

  /// Whether the current file has been read at least once.
  bool get loaded => _loaded;

  /// Whether the file is larger than what is shown.
  bool get truncated => (_size ?? 0) > webworkQuestLogMaxBytes;

  /// The file's size in bytes, when it exists.
  int? get size => _size;

  /// Starts reading and looking for changes.
  void start() {
    unawaited(refresh());
    _timer ??= Timer.periodic(pollInterval, (_) => unawaited(refresh()));
  }

  void selectTab(WebworkQuestLogTab tab) {
    if (_tab == tab) return;
    _tab = tab;
    _reset();
  }

  void selectSession(String session) {
    if (_session == session) return;
    _session = session;
    if (_tab.isSessionScoped) _reset();
    notifyListeners();
  }

  void selectVariant(WebworkCurrentPromptVariant variant) {
    if (_variant == variant) return;
    _variant = variant;
    if (_tab == WebworkQuestLogTab.currentPrompt) _reset();
    notifyListeners();
  }

  void _reset() {
    _text = null;
    _loaded = false;
    _size = null;
    _shownKey = null;
    notifyListeners();
    unawaited(refresh());
  }

  /// Looks at the sessions, the bucket and the current file, and re-reads the
  /// file when it changed.
  Future<void> refresh() async {
    if (_disposed) return;
    final sessions = webworkQuestSessions(
      name,
      folder: await _names(quest),
      history: await _names(p.join(quest, 'history')),
    );
    final bucket = webworkQuestTrailBucket(quest);
    final bucketTree = _treeFor(p.dirname(bucket));
    final bucketExists =
        await bucketTree.stat(bucketTree.uriOf(p.basename(bucket))) != null;
    var changed = false;
    if (!_listEquals(sessions, _sessions)) {
      _sessions = sessions;
      changed = true;
    }
    if (bucketExists != _bucketExists) {
      _bucketExists = bucketExists;
      changed = true;
    }
    final file = this.file;
    if (file != null) {
      final tree = _treeFor(file.directory);
      final entry = await tree.stat(tree.uriOf(file.name));
      final key = entry == null
          ? 'missing:$file'
          : '$file:${entry.size}:${entry.modified.microsecondsSinceEpoch}';
      if (key != _shownKey || !_loaded) {
        final text = entry == null
            ? null
            : await tree.readSlice(
                tree.uriOf(file.name),
                maxBytes: webworkQuestLogMaxBytes,
                fromEnd: _tab.newestAtEnd,
              );
        // The selection may have moved while the file was read.
        if (_disposed || file != this.file) return;
        _text = text;
        _size = entry?.size;
        _loaded = true;
        _shownKey = key;
        changed = true;
      }
    }
    if (changed && !_disposed) notifyListeners();
  }

  Future<List<String>> _names(String directory) async {
    try {
      final tree = _treeFor(directory);
      final entries = await tree.list(tree.root);
      return [for (final e in entries) e.name];
    } on Object {
      return const [];
    }
  }

  static bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

/// The quest view over the folder [tab] names.
class WebworkQuestView extends StatefulWidget {
  const WebworkQuestView({
    super.key,
    required this.host,
    required this.tab,
    this.pollInterval = const Duration(seconds: 2),
  });

  final WebworkLocalWorkspaceHost host;
  final WebworkViewTab tab;
  final Duration pollInterval;

  @override
  State<WebworkQuestView> createState() => _QuestViewState();
}

class _QuestViewState extends State<WebworkQuestView> {
  late final WebworkQuestViewController _controller;
  final ScrollController _scroll = ScrollController();
  String? _scrolledFor;

  String get _quest =>
      p.joinAll([widget.tab.root, ...widget.tab.path.split('/')]);

  @override
  void initState() {
    super.initState();
    _controller = WebworkQuestViewController(
      quest: _quest,
      treeFor: widget.host.treeFor,
      pollInterval: widget.pollInterval,
    )..start();
    widget.host.browser.addListener(_onBrowser);
  }

  void _onBrowser() => unawaited(_controller.refresh());

  @override
  void dispose() {
    widget.host.browser.removeListener(_onBrowser);
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Opens the shown file in its own editor tab (§11.2): inside the
  /// Workspace root when it lies there, over its own folder otherwise.
  void _openFile(WebworkQuestLogFile file) {
    final app = WebworkAppState.of(context);
    final root = widget.tab.root;
    if (p.isWithin(root, file.path)) {
      app.workspace.openFile(
        root: root,
        path: p.split(p.relative(file.path, from: root)).join('/'),
      );
    } else {
      app.workspace.openFile(root: file.directory, path: file.name);
    }
  }

  /// Scrolls to the end the file's newest content is at, once per file shown.
  void _scrollToNewest() {
    final key = '${_controller.file}:${_controller.size}';
    if (_scrolledFor == key) return;
    _scrolledFor = key;
    final atEnd = _controller.tab.newestAtEnd;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      _scroll.jumpTo(atEnd ? position.maxScrollExtent : 0);
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => Column(
          key: const Key('webwork-quest-view'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _TabStrip(controller: _controller),
            _Toolbar(controller: _controller, onOpen: _openFile),
            const Divider(height: 1),
            Expanded(child: _body(context)),
          ],
        ),
      );

  /// An image a quest document names, read through the folder's tree.
  Future<Uint8List?> _image(WebworkQuestLogFile file, String src) async {
    final tree = widget.host.treeFor(file.directory);
    final uri = p.isAbsolute(src)
        ? Uri.file(src)
        : tree.uriOf(p.posix.normalize(src));
    if (await tree.stat(uri) == null) return null;
    return (await tree.read(uri)).bytes;
  }

  Widget _body(BuildContext context) {
    final c = _controller;
    final theme = Theme.of(context);
    if (c.tab == WebworkQuestLogTab.todos) {
      return TomTodoAggregateView(
        key: ValueKey('quest-todos-${c.quest}'),
        source: WebworkTodoAggregateSource(
          workspace: widget.host,
          root: c.quest,
        ),
      );
    }
    if (!c.loaded) return const Center(child: CircularProgressIndicator());
    final file = c.file!;
    final text = c.text;
    if (text == null) {
      final bucketMissing =
          c.tab == WebworkQuestLogTab.currentPrompt && !c.bucketExists;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            bucketMissing
                ? 'This quest has no trail bucket yet: '
                    '${p.dirname(file.path)} does not exist. The VS Code '
                    'extension writes the current prompt there.'
                : '${file.name} does not exist yet.',
            key: const Key('webwork-quest-missing'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium
                ?.copyWith(fontStyle: FontStyle.italic),
          ),
        ),
      );
    }
    _scrollToNewest();
    if (c.tab.presentation == WebworkQuestLogPresentation.rendered) {
      return TomMarkdownRendered(
        key: ValueKey('quest-rendered-$file'),
        markdown: text,
        images: (src) => _image(file, src),
        controller: _scroll,
      );
    }
    final mono = theme.textTheme.bodySmall?.copyWith(
      fontFamily: 'monospace',
      height: 1.4,
    );
    return SingleChildScrollView(
      key: ValueKey('quest-source-$file'),
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: SelectableText.rich(
        TextSpan(
          style: mono,
          children: tomMarkdownHighlight(text, theme.colorScheme),
        ),
        key: const Key('webwork-quest-source'),
      ),
    );
  }
}

/// The sub-tab strip, in the @WS Logs panel's order (§11.2).
class _TabStrip extends StatelessWidget {
  const _TabStrip({required this.controller});

  final WebworkQuestViewController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      color: theme.colorScheme.surfaceContainer,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final tab in WebworkQuestLogTab.values)
              InkWell(
                key: Key('webwork-quest-tab-${tab.name}'),
                onTap: () => controller.selectTab(tab),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        width: 2,
                        color: controller.tab == tab
                            ? theme.colorScheme.primary
                            : Colors.transparent,
                      ),
                    ),
                  ),
                  child: Text(
                    tab.label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: controller.tab == tab
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The toolbar: the quest, the session or variant selector the sub-tab uses,
/// what is shown of the file, and *Open file*.
class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.controller, required this.onOpen});

  final WebworkQuestViewController controller;
  final ValueChanged<WebworkQuestLogFile> onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = controller;
    final file = c.file;
    final style = theme.textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      child: Row(
        children: [
          Icon(Icons.flag_outlined, size: 16, color: theme.colorScheme.primary),
          const SizedBox(width: 6),
          Text(c.name, style: theme.textTheme.labelLarge),
          const SizedBox(width: 12),
          if (c.tab.isSessionScoped) ...[
            Text('Session', style: style),
            const SizedBox(width: 6),
            DropdownButton<String>(
              key: const Key('webwork-quest-session'),
              value: c.session,
              isDense: true,
              style: theme.textTheme.bodyMedium,
              items: [
                for (final s in c.sessions)
                  DropdownMenuItem(value: s, child: Text(s)),
              ],
              onChanged: (s) {
                if (s != null) c.selectSession(s);
              },
            ),
          ],
          if (c.tab == WebworkQuestLogTab.currentPrompt)
            DropdownButton<WebworkCurrentPromptVariant>(
              key: const Key('webwork-quest-variant'),
              value: c.variant,
              isDense: true,
              style: theme.textTheme.bodyMedium,
              items: [
                for (final v in webworkCurrentPromptVariants)
                  DropdownMenuItem(value: v, child: Text(v.label)),
              ],
              onChanged: (v) {
                if (v != null) c.selectVariant(v);
              },
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              file == null
                  ? 'Every todo file in this quest folder.'
                  : c.truncated
                      ? '${file.name} — the newest '
                          '${webworkQuestLogMaxBytes ~/ 1024} KiB of '
                          '${(c.size! / 1024).ceil()} KiB'
                      : file.name,
              key: const Key('webwork-quest-file'),
              style: style,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (file != null)
            TextButton.icon(
              key: const Key('webwork-quest-open-file'),
              onPressed: c.text == null ? null : () => onOpen(file),
              icon: const Icon(Icons.open_in_new, size: 16),
              label: const Text('Open file'),
            ),
        ],
      ),
    );
  }
}
