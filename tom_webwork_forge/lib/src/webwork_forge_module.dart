import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tom_forge_core/tom_forge_core.dart'
    show EditorListChangeEvent, ForgeDiagnosticCollection;
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

import 'forge_diagnostics.dart';
import 'forge_webwork_editor.dart';

/// What every document state the module creates shares: the keys, which
/// belong to the user's session rather than to one document, and the §6
/// diagnostics sink.
class WebworkForgeHosting {
  const WebworkForgeHosting({
    required this.keys,
    required this.keyProvider,
    required this.diagnostics,
  });

  /// Hosting with keys of its own and no diagnostics — for a state that is not
  /// one of the module's documents, such as a tool writing a document.
  factory WebworkForgeHosting.fresh() {
    final provider = WebworkKeyProvider();
    return WebworkForgeHosting(
      keys: WebworkKeyController(
        provider: provider,
        store: InMemoryWebworkKeyStore(),
      ),
      keyProvider: provider,
      diagnostics: const WebworkNullDiagnostics(),
    );
  }

  final WebworkKeyController keys;

  /// The KDBX binding [keys] resolves through, which the KDBX codec needs.
  final WebworkKeyProvider keyProvider;
  final WebworkDiagnostics diagnostics;
}

/// The hosted workspace for one opened document — the standalone desktop
/// root's wiring over the module's shared [WebworkForgeHosting]:
/// local-filesystem storage, the bundle and KDBX codecs, and the one
/// content-view registration both roots call.
WebworkAppState webworkForgeDefaultApp(WebworkForgeHosting hosting) {
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: hosting.keys,
      backends: const [LocalFileSystemStorage()],
      codecs: [
        const WebworkBundleDocumentCodec(),
        WebworkKdbxDocumentCodec(keys: hosting.keyProvider),
      ],
      diagnostics: hosting.diagnostics,
    ),
    keys: hosting.keys,
    diagnostics: hosting.diagnostics,
  );
  registerWebworkContentViews(app);
  return app;
}

/// D12 §4: registers Webwork with a Forge shell.
///
/// **One `WebworkAppState` per opened document.** Forge owns the panes and
/// tabs (§4.2), and each `ForgeWebworkEditor` renders its app state's editor
/// pane; one shared state would show every Webwork tab the same document. So
/// the module opens each document into its own state, and disposes it when
/// Forge closes the tab.
///
/// **`editors` is empty, by decision.** Forge routes a file to an editor
/// *instance* by `canHandle`, and returns that instance for any file it
/// claims, while a `ForgeWebworkEditor` is bound to one document. Webwork
/// documents are opened through [openUri] instead, which the shell asks before
/// it reads a file as text — something a directory bundle, a ZIP and an
/// encrypted container would not survive.
class WebworkForgeModule extends ForgeModule {
  WebworkForgeModule({
    this.navigatorKey,
    WebworkKeyStore? keyStore,
    WebworkAppState Function(WebworkForgeHosting hosting)? createApp,
  })  : _createApp = createApp ?? webworkForgeDefaultApp,
        _keyStore = keyStore ?? InMemoryWebworkKeyStore();

  /// The Forge shell's navigator — the host's dialog surface (D12 §5). The
  /// key prompt is shown on it; without it a document that needs a key is
  /// reported instead of prompted for.
  final GlobalKey<NavigatorState>? navigatorKey;

  final WebworkAppState Function(WebworkForgeHosting hosting) _createApp;

  final WebworkKeyStore _keyStore;
  final WebworkKeyProvider _keyProvider = WebworkKeyProvider();

  /// The P8 keys, shared by every document this module opens and held by
  /// Webwork's own key store: a key entered in the prompt goes here and
  /// nowhere else — never into Forge's config, storage or secrets (§5).
  late final WebworkKeyController keys =
      WebworkKeyController(provider: _keyProvider, store: _keyStore);

  /// The §6 binding, created on [activate] from the shell's diagnostics.
  WebworkDiagnostics _diagnostics = const WebworkNullDiagnostics();
  ForgeDiagnosticCollection? _collection;
  ForgeShellApi? _shell;
  final Map<String, ForgeWebworkEditor> _open = {};
  final List<StreamSubscription<Object?>> _subscriptions = [];

  /// The Webwork editor Forge has active, or null. The views, the status item
  /// and the config panel all follow it.
  final ValueNotifier<ForgeWebworkEditor?> activeEditor = ValueNotifier(null);

  final ValueNotifier<String> _status = ValueNotifier('');

  /// The documents open through this module, by locator.
  Map<String, ForgeWebworkEditor> get openEditors => Map.unmodifiable(_open);

  @override
  String get displayName => 'Webwork';

  @override
  List<ForgeEditor> get editors => const [];

  // ── Lifecycle (§4.3) ──

  @override
  void activate(ForgeShellApi shell) {
    _shell = shell;
    final collection = shell.diagnostics.createCollection('webwork');
    _collection = collection;
    _diagnostics = WebworkForgeDiagnostics(collection);
    _subscriptions
      ..add(shell.systemState.onEditorsChanged.listen(_onEditorsChanged))
      ..add(shell.systemState.onFocusChanged.listen((_) => _refreshActive()))
      ..add(shell.systemState.onDirtyStateChanged
          .listen((_) => _refreshActive()));
    _refreshActive();
  }

  /// Releases every document this module opened and its state. Nothing is
  /// saved here: a save is the user's act (§2.3), and Forge's own close
  /// prompt is what asks about unsaved tabs.
  @override
  void deactivate() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    for (final editor in _open.values) {
      _release(editor);
    }
    _open.clear();
    activeEditor.value = null;
    _status.value = '';
    _collection?.dispose();
    _collection = null;
    _diagnostics = const WebworkNullDiagnostics();
    _shell = null;
  }

  void _onEditorsChanged(EditorListChangeEvent event) {
    for (final closed in event.closed) {
      if (closed is ForgeWebworkEditor &&
          identical(_open[closed.documentLocator], closed)) {
        _open.remove(closed.documentLocator);
        _release(closed);
      }
    }
    _refreshActive();
  }

  void _release(ForgeWebworkEditor editor) {
    final app = editor.app;
    editor.dispose();
    app.dispose();
  }

  void _refreshActive() {
    final editor = _shell?.systemState.activeEditor;
    final webwork = editor is ForgeWebworkEditor ? editor : null;
    activeEditor.value = webwork;
    _status.value = webwork == null
        ? ''
        : '${webwork.title.value}'
            '${webwork.isDirty.value ? ' — unsaved changes' : ''}';
  }

  // ── Opening ──

  /// Claims a Webwork container — a `.webwork` directory, a `.webwork.zip`,
  /// a `.webwork.kdbx` — and opens it. A plain `*.kdbx` is not claimed, so a
  /// KeePass database stays TomPass's (§2.1).
  @override
  bool openUri(Uri uri, {int? middlePanelIndex}) {
    final locator = _locatorOf(uri);
    if (locator == null) return false;
    unawaited(openDocument(locator));
    return true;
  }

  static String? _locatorOf(Uri uri) {
    var path = uri.scheme == 'file' ? uri.toFilePath() : uri.path;
    if (path.endsWith('/') && path.length > 1) {
      path = path.substring(0, path.length - 1);
    }
    try {
      WebworkDocumentFormat.fromLocator(path);
      return path;
    } on FormatException {
      return null;
    }
  }

  /// Opens the document at [locator] into its own state and hands its editor
  /// to Forge, or activates it when it is already open. Null when it could not
  /// be opened; the shell's notifications say why.
  Future<ForgeWebworkEditor?> openDocument(String locator) async {
    final shell = _shell;
    if (shell == null) return null;
    final existing = _open[locator];
    if (existing != null) {
      shell.layout.openEditor(existing, existing.uri);
      return existing;
    }
    final app = _createApp(WebworkForgeHosting(
      keys: keys,
      keyProvider: _keyProvider,
      diagnostics: _diagnostics,
    ));
    try {
      final open = await _openWithKey(app, locator);
      if (open == null) {
        app.dispose();
        return null;
      }
      app.workspace.openDocument(open);
    } catch (error) {
      app.dispose();
      // One notice, two destinations, as in the standalone shell: the event to
      // the §6 log (and so to Forge's Problems panel), the sentence to the
      // user.
      final notice = webworkStorageFailureNotice(
        step: WebworkStorageStep.open,
        locator: locator,
        error: error,
      );
      _diagnostics.log(notice.event);
      await shell.notifications.showError(notice.message);
      return null;
    }
    final editor = ForgeWebworkEditor(app: app, documentLocator: locator);
    _open[locator] = editor;
    shell.layout.openEditor(editor, editor.uri);
    _refreshActive();
    return editor;
  }

  /// Opens [locator], asking for its P8 key whenever the store reports that no
  /// key it holds opens it (§5).
  ///
  /// The prompt is Webwork's own masked key dialog shown on the shell's
  /// navigator — the host's dialog surface — rather than Forge's generic input
  /// box, which would show a passphrase in clear. What the user enters goes
  /// straight to [keys]. Null when the user cancels, or when there is no
  /// navigator to ask on; the latter rethrows so the caller reports it.
  Future<WebworkOpenDocument?> _openWithKey(
      WebworkAppState app, String locator) async {
    while (true) {
      try {
        return await app.lifecycle.open(locator);
      } on WebworkKeyRequiredException catch (e) {
        final context = navigatorKey?.currentContext;
        if (context == null || !context.mounted) rethrow;
        final request = await showWebworkKeyDialog(
          context,
          locator: locator,
          reason: e.reason,
        );
        if (request == null) return null;
        await keys.registerOverride(
          locator,
          request.material,
          remember: request.remember,
        );
      }
    }
  }

  // ── Actions (§4.1) ──

  bool _hasActiveEditor() => activeEditor.value?.hostContext != null;

  /// Runs [flow] from the active Webwork editor's rendering.
  Future<Object?> _inActive(Future<Object?> Function(BuildContext) flow) async {
    final context = activeEditor.value?.hostContext;
    if (context == null) return null;
    return flow(context);
  }

  late final ForgeAction openDocumentAction = ForgeAction(
    id: 'webwork.openDocument',
    label: 'Open Webwork Document…',
    icon: Icons.folder_open_outlined,
    menu: ForgeMenuLocation.file,
    group: 'webwork',
    execute: (_) async {
      final picked = await FilePicker.platform.pickFiles(
        dialogTitle: 'Open a Webwork document (.webwork.zip / .webwork.kdbx)',
      );
      final path = picked?.files.single.path;
      return path == null ? null : openDocument(path);
    },
    isEnabled: () => _shell != null,
    isVisible: () => true,
    defaultShortcut: const ForgeShortcutKey(
        key: LogicalKeyboardKey.keyO, primaryModifier: true, alt: true),
  );

  late final ForgeAction openBundleAction = ForgeAction(
    id: 'webwork.openBundle',
    label: 'Open Webwork Folder Bundle…',
    icon: Icons.folder_outlined,
    menu: ForgeMenuLocation.file,
    group: 'webwork',
    execute: (_) async {
      final path = await FilePicker.platform.getDirectoryPath(
        dialogTitle: 'Open a Webwork folder bundle (.webwork)',
      );
      return path == null ? null : openDocument(path);
    },
    isEnabled: () => _shell != null,
    isVisible: () => true,
  );

  late final ForgeAction extractAction = ForgeAction(
    id: 'webwork.extract',
    label: 'Extract to Section…',
    icon: Icons.call_split,
    menu: ForgeMenuLocation.edit,
    group: 'webwork',
    execute: (_) => _inActive(runWebworkExtract),
    isEnabled: _hasActiveEditor,
    isVisible: () => true,
    defaultShortcut: const ForgeShortcutKey(
        key: LogicalKeyboardKey.keyE, primaryModifier: true, alt: true),
    showInContextMenu: true,
  );

  late final ForgeAction inlineAction = ForgeAction(
    id: 'webwork.inline',
    label: 'Inline Section…',
    icon: Icons.call_merge,
    menu: ForgeMenuLocation.edit,
    group: 'webwork',
    execute: (_) => _inActive(runWebworkInline),
    isEnabled: _hasActiveEditor,
    isVisible: () => true,
    defaultShortcut: const ForgeShortcutKey(
        key: LogicalKeyboardKey.keyI, primaryModifier: true, alt: true),
    showInContextMenu: true,
  );

  late final ForgeAction insertReferenceAction = ForgeAction(
    id: 'webwork.insertReference',
    label: 'Insert Section Reference…',
    icon: Icons.link,
    menu: ForgeMenuLocation.edit,
    group: 'webwork',
    execute: (_) => _inActive(runWebworkInsertReference),
    isEnabled: _hasActiveEditor,
    isVisible: () => true,
    defaultShortcut: const ForgeShortcutKey(
        key: LogicalKeyboardKey.keyR, primaryModifier: true, alt: true),
    showInContextMenu: true,
  );

  late final ForgeAction conflictsAction = ForgeAction(
    id: 'webwork.showConflicts',
    label: 'Show Merge Conflicts',
    icon: Icons.merge_type,
    menu: ForgeMenuLocation.view,
    group: 'webwork',
    execute: (_) => _inActive((context) => showWebworkMergeView(context,
        locator: activeEditor.value?.documentLocator)),
    isEnabled: _hasActiveEditor,
    isVisible: () => true,
  );

  @override
  List<ForgeAction> get actions => [
        openDocumentAction,
        openBundleAction,
        extractAction,
        inlineAction,
        insertReferenceAction,
        conflictsAction,
      ];

  @override
  List<ForgeShortcutBinding> get shortcuts => [
        for (final action in actions)
          if (action.defaultShortcut != null)
            ForgeShortcutBinding(action: action, key: action.defaultShortcut!),
      ];

  @override
  List<ForgeContextMenuContribution> get contextMenus => [
        for (final action in [extractAction, inlineAction, insertReferenceAction])
          ForgeContextMenuContribution(
            action: action,
            isApplicable: (state) => state.activeEditor is ForgeWebworkEditor,
          ),
      ];

  // ── Views, status, settings (§4.1, §4.2) ──

  /// D4's activity areas as Forge side-panel views, each following the
  /// active Webwork editor. Cross-document search is one of them — a module
  /// view, not the per-editor `supportsFind` (§3.2).
  @override
  late final List<ForgeView> views = [
    _WebworkPanelView(this, 'Webwork Explorer', Icons.account_tree_outlined,
        () => const WebworkExplorerPanel()),
    _WebworkPanelView(this, 'Webwork Search', Icons.search,
        () => const WebworkSearchPanel()),
    _WebworkPanelView(this, 'Webwork Outline', Icons.list_alt,
        () => const WebworkTocPanel()),
    _WebworkPanelView(this, 'Webwork Boards', Icons.view_kanban_outlined,
        () => const WebworkBoardsPanel()),
    _WebworkPanelView(this, 'Webwork Collaboration', Icons.forum_outlined,
        () => const WebworkCollaborationPanel()),
  ];

  @override
  List<StatusBarItem> get statusBarItems => [
        StatusBarItem(
          text: _status,
          icon: Icons.account_tree_outlined,
          alignment: StatusBarAlignment.right,
          tooltip: 'The active Webwork document',
          isActive: (state) => state.activeEditor is ForgeWebworkEditor,
        ),
      ];

  @override
  List<ForgeConfigPanel> get configPanels => [
        ForgeConfigPanel(
          id: 'webwork',
          title: 'Webwork',
          icon: Icons.account_tree_outlined,
          priority: 100,
          builder: (context) => _ActiveScope(
            module: this,
            // The panel is a list of its own; wrapping it in a scroll view
            // would hand it an unbounded height.
            child: () => const WebworkSettingsPanel(),
            empty: 'Open a Webwork document to see its settings.',
          ),
        ),
      ];
}

/// Renders [child] inside the active Webwork editor's [WebworkAppScope], and
/// [empty] when none is active.
class _ActiveScope extends StatelessWidget {
  const _ActiveScope({
    required this.module,
    required this.child,
    required this.empty,
  });

  final WebworkForgeModule module;
  final Widget Function() child;
  final String empty;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<ForgeWebworkEditor?>(
        valueListenable: module.activeEditor,
        builder: (context, editor, _) => editor == null
            ? Padding(padding: const EdgeInsets.all(16), child: Text(empty))
            : WebworkAppScope(state: editor.app, child: child()),
      );
}

/// One of D4's activity areas contributed as a Forge view (§4.1).
class _WebworkPanelView extends ForgeView {
  _WebworkPanelView(this.module, String title, this.icon, this.panel)
      : title = ValueNotifier<String>(title);

  final WebworkForgeModule module;
  final Widget Function() panel;

  @override
  final ValueNotifier<String> title;

  @override
  final ValueListenable<String?> titleExtension = ValueNotifier<String?>(null);

  @override
  final IconData icon;

  @override
  ForgeComponentSizeHints get sizeHints => const ForgeComponentSizeHints();

  @override
  Widget buildMain(BuildContext context) => _ActiveScope(
        module: module,
        child: panel,
        empty: 'No Webwork document is active.',
      );

  @override
  Widget buildCopy(BuildContext context) => buildMain(context);
}
