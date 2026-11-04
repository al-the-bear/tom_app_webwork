import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:tom_editors_shared/tom_editors_shared.dart';
import 'package:tom_forge_core/tom_forge_core.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';

import 'forge_context_target.dart';

/// The D12 §2 Forge adapter: one Webwork document presented to the Forge shell
/// as a `ForgeSchemaEditor`.
///
/// It **owns its model**. Forge's text-buffer `ForgeDocument` is not adopted,
/// [getContent] returns null, and the container is written by Webwork's own
/// store — so the KDBX serializer and its licence stay inside `tom_webwork_*`
/// (§2.2, §2.3).
///
/// ## Undo/redo is the seam this class exists for first
///
/// Forge has **two** undo entry points, and both now reach this class:
///
/// - `forge.edit.undo` — the standard editing action. `DefaultShellApi`
///   routes it to the active editor's `EditorActionProvider`, which is this
///   class, and **does not fall through** to the shell's own manager when the
///   editor declines it.
/// - `edit.undo` — the Forge application's Edit-menu action. With an editor
///   active it dispatches that editor's `forge.edit.undo` the same way; only
///   with no editor active does it use the shell's own manager.
///
/// This editor answers both against the hosted document's D2 §7
/// [WebworkUndoStack] — the *same* history the standalone shell's icon bar and
/// Ctrl-Z drive, reached the same way, through [WebworkAppState.undo]. The two
/// hosts therefore share a history implementation and not a history: each drives
/// its own `WebworkAppState` — in Forge the module's one session state — and
/// within one host there is exactly one stack per open document.
///
/// **Nothing is pushed into Forge's `DefaultUndoManager`:** Forge's manager
/// holds only shell actions, and every editor owns its document's history.
/// Webwork's history is per *document* and composite-grouped; one history with
/// one owner is the same rule Webwork applies to writes (S8). The Edit menu
/// asks the active editor, as the keystroke does.
class ForgeWebworkEditor extends ForgeSchemaEditor
    implements ForgeContextTargetProvider {
  ForgeWebworkEditor({required this.app, required this.documentLocator}) {
    _title = ValueNotifier<String>(_titleFor(documentLocator));
    _dirty.value = app.workspace.isDirty(documentLocator);
    app.addListener(_onAppChanged);
    FocusManager.instance.addListener(_onFocusChanged);
  }

  /// The editing surface the keyboard is in, inside this editor's rendering,
  /// or null when the focus is structural (D12 §3.1). Followed from the real
  /// focus rather than set by anyone.
  TomEditingSurface? _focused;

  void _onFocusChanged() {
    final next = tomFocusedEditingSurface(within: _mainKey.currentContext);
    if (next?.kind == _focused?.kind &&
        identical(next?.perform, _focused?.perform)) {
      return;
    }
    _focused = next;
    if (!_stateChanges.isClosed) _stateChanges.add(null);
  }

  /// The surface the clipboard set is offered for: a rich-text body or a cell
  /// editor that can perform it. A password field never is — its copy is a
  /// password-domain action with auto-clear, not a `forge.edit.*` one.
  TomEditingSurface? get _clipboardSurface {
    final surface = _focused;
    if (surface == null || surface.perform == null) return null;
    return surface.kind == TomEditingSurfaceKind.password ? null : surface;
  }

  static const _clipboardCommands = {
    StandardEditingActions.cutActionId: TomEditingCommand.cut,
    StandardEditingActions.copyActionId: TomEditingCommand.copy,
    StandardEditingActions.pasteActionId: TomEditingCommand.paste,
    StandardEditingActions.selectAllActionId: TomEditingCommand.selectAll,
  };

  /// The session state the module hosts every Webwork document in — the
  /// **same** object a standalone build assembles, and the same one every
  /// other Webwork editor of the session renders: this adapter chooses no
  /// implementations of its own and holds no state of its document's.
  final WebworkAppState app;

  /// Which open document this editor tab is bound to.
  final String documentLocator;

  late final ValueNotifier<String> _title;
  final ValueNotifier<String?> _titleExtension = ValueNotifier<String?>(
    'Webwork',
  );
  final ValueNotifier<bool> _dirty = ValueNotifier<bool>(false);
  final StreamController<void> _stateChanges =
      StreamController<void>.broadcast();

  /// The hosted document's D2 §7 history, or null when the document is not open.
  ///
  /// Read through [WebworkAppState.undoFor] on every access rather than cached,
  /// because the shell binds a new stack when the locator is re-opened with a
  /// new model — a cached handle would outlive the model its inverses were
  /// captured against. A §8.3 merge does not: it is an entry in this stack.
  @visibleForTesting
  WebworkUndoStack? get undoStack => app.undoFor(documentLocator);

  WebworkDocument? get _document => app.workspace.documents[documentLocator];

  static String _titleFor(String locator) {
    final trimmed = locator.endsWith('/')
        ? locator.substring(0, locator.length - 1)
        : locator;
    final slash = trimmed.lastIndexOf('/');
    return slash < 0 ? trimmed : trimmed.substring(slash + 1);
  }

  void _onAppChanged() {
    _dirty.value = app.workspace.isDirty(documentLocator);
    if (!_stateChanges.isClosed) _stateChanges.add(null);
  }

  /// Releases the listener this editor added to [app].
  ///
  /// The app state outlives the tab, so an editor that did not detach would
  /// keep being notified — and would keep a closed stream controller's `add`
  /// guarded only by the `isClosed` check above.
  void dispose() {
    FocusManager.instance.removeListener(_onFocusChanged);
    app.removeListener(_onAppChanged);
    unawaited(_stateChanges.close());
    _title.dispose();
    _titleExtension.dispose();
    _dirty.dispose();
  }

  // ── ForgeComponent ──

  @override
  ValueListenable<String> get title => _title;

  @override
  ValueListenable<String?> get titleExtension => _titleExtension;

  @override
  IconData get icon => Icons.account_tree_outlined;

  @override
  ForgeComponentSizeHints get sizeHints => const ForgeComponentSizeHints();

  /// The **same widget tree the standalone app renders** (§2.2): a Webwork
  /// editor pane over the session's [WebworkAppState], showing this
  /// document's section tabs and the one last in front. Forge supplies the
  /// tab, the status line and the menus, so the D4 shell chrome around the
  /// pane is deliberately not rendered here.
  @override
  Widget buildMain(BuildContext context) => WebworkAppScope(
    state: app,
    child: KeyedSubtree(
      key: _mainKey,
      child: WebworkEditorPane(paneIndex: 0, documentLocator: documentLocator),
    ),
  );

  /// A second rendering of the same pane. Unkeyed, because a key may be in
  /// the tree once; the save runs from the main one.
  @override
  Widget buildCopy(BuildContext context) => WebworkAppScope(
    state: app,
    child: WebworkEditorPane(paneIndex: 0, documentLocator: documentLocator),
  );

  /// Where a save's dialogs are raised from: the main rendering's context,
  /// which sits below the [WebworkAppScope] the save flow reads.
  final GlobalKey _mainKey = GlobalKey();

  /// Where a command that needs dialogs runs from: this editor's own
  /// rendering, below its [WebworkAppScope]. Null while it is not on screen —
  /// the §4 module disables such commands then, rather than raising a dialog
  /// from nowhere.
  BuildContext? get hostContext => _mainKey.currentContext;

  // ── ForgeEditor ──

  @override
  Uri get uri => Uri.parse(documentLocator);

  @override
  ValueListenable<bool> get isDirty => _dirty;

  /// Re-reads the indicator from the model and **clears nothing**.
  ///
  /// Forge calls `markClean` after *it* has written an editor's content. It
  /// never writes Webwork's — the container is written by Webwork's own store
  /// (§2.3), which clears the model's flag when its write lands — so a
  /// `markClean` that cleared it would report unsaved work as saved, and would
  /// be a second way to clear what the store clears (S8). The host is kept
  /// from calling this on a save by [supportedActionIds] carrying the save
  /// action; any other caller gets the truth rather than a clean tab.
  @override
  void markClean() => _dirty.value = app.workspace.isDirty(documentLocator);

  /// Null, deliberately (§2.2): a Webwork document is a multi-part container,
  /// not a single text buffer, so there is no string for Forge to persist.
  @override
  String? getContent() => null;

  // ── ForgeSchemaEditor ──

  @override
  String get schemaLabel => 'Webwork';

  /// D12 §2.1, phase 1: the directory form is claimed here, the two
  /// single-file forms are sent to [canHandleContent], and nothing else is.
  ///
  /// A `.webwork` directory bundle has no byte stream, so it could never pass
  /// a content probe; its suffix is the whole of the answer. The base class
  /// asks to inspect **every** file, which makes Forge read the bytes of each
  /// Markdown and YAML file only for this editor to refuse them — so a file
  /// that is none of the three forms is refused without being read.
  ///
  /// A directory **without** the suffix is not claimed even when it holds a
  /// `webwork.yaml`: every store resolves its form from the locator, so it
  /// could not be opened, and a claimed tab that cannot load is worse than a
  /// declined one.
  @override
  FileHandlingResult canHandle(Uri uri) {
    final path = uri.path.endsWith('/')
        ? uri.path.substring(0, uri.path.length - 1)
        : uri.path;
    final WebworkDocumentFormat format;
    try {
      format = WebworkDocumentFormat.fromLocator(path);
    } on FormatException {
      return FileHandlingResult.reject;
    }
    return format.isDirectory
        ? FileHandlingResult.accept
        : FileHandlingResult.inspect;
  }

  /// D12 §2.1, phase 2: the bytes must confirm what the extension claims
  /// ([WebworkDocumentFormat.probe]). A plain KeePass database is declined,
  /// so TomPass can open it.
  @override
  FileHandlingResult canHandleContent(Uri uri, List<int> bytes) =>
      WebworkDocumentFormat.probe(uri.path, bytes) == null
      ? FileHandlingResult.reject
      : FileHandlingResult.accept;

  // ── ForgeContextTargetProvider (D12 §3.3) ──

  /// The target under a secondary tap in this editor's area, for Forge's
  /// context menu: the active tab's **section**, when its body reports no
  /// finer unit — a text body, a calendar, a checklist. A grid cell and a
  /// board card are not answered here: those bodies know the unit under the
  /// pointer and report it themselves through the state's
  /// [WebworkAppState.contextMenuHost], which the module binds, so a
  /// right-click on them is one menu, not the shell's and the body's.
  @override
  ForgeContextTarget? contextTargetAt(Offset globalPosition) {
    final tab = app.workspace.latestTabFor(documentLocator);
    if (tab == null) return null;
    final focus = WebworkActionFocus.at(app, tab.target);
    if (focus.kind != WebworkFocusKind.section) return null;
    final context = hostContext;
    if (context == null) return null;
    app.setTreeFocus(null);
    return WebworkForgeContextTarget(
      editor: this,
      focus: focus,
      context: context,
    ).toForgeTarget();
  }

  // ── EditorActionProvider ──

  /// D12 §3.1, by what the keyboard is in. Structural focus — and a password
  /// field — gets undo, redo and save; a rich-text body or a cell editor adds
  /// the clipboard set, which the surface performs. Undo and redo reach the D2
  /// stack in every state, so structural and text edits share one history.
  ///
  /// The line actions of `standardActionIds` (delete / duplicate / move line,
  /// toggle comment) are never advertised: a block editor and a cell have no
  /// line to act on, and an advertised action the editor cannot perform is one
  /// the shell enables.
  @override
  Set<String> get supportedActionIds => {
    StandardEditingActions.undoActionId,
    StandardEditingActions.redoActionId,
    StandardEditingActions.saveActionId,
    if (_clipboardSurface != null) ..._clipboardCommands.keys,
  };

  /// §3.2: the same signal. Never a text buffer — a rich-text body is not one
  /// string and a cell is not the document.
  @override
  EditorCapabilities get capabilities => EditorCapabilities(
    hasTextBuffer: false,
    supportsUndoRedo: true,
    supportsClipboard: _clipboardSurface != null,
    supportsLineEditing: false,
    supportsSelection: _clipboardSurface != null,
  );

  /// Selection is not tracked per surface, so while a surface offers the
  /// clipboard set it is reported as selectable text: an advertised action is
  /// then enabled, and a cut with nothing selected does what the surface does
  /// with it — nothing.
  @override
  EditorStateSnapshot get stateSnapshot {
    final stack = undoStack;
    final text = _clipboardSurface != null;
    return EditorStateSnapshot(
      hasContent: _document != null,
      isEditable: true,
      canUndo: stack?.canUndo ?? false,
      canRedo: stack?.canRedo ?? false,
      hasSelection: text,
      hasFocus: _focused != null,
      isTextMode: text,
    );
  }

  @override
  bool executeAction(String actionId) {
    if (actionId == StandardEditingActions.saveActionId) return _save();
    final command = _clipboardCommands[actionId];
    if (command != null) {
      // Asked of the focus as it is now, not as it was when the menu opened.
      _onFocusChanged();
      return _clipboardSurface?.perform?.call(command) ?? false;
    }
    final stack = undoStack;
    if (stack == null) return false;
    switch (actionId) {
      case StandardEditingActions.undoActionId:
        if (!stack.canUndo) return false;
        unawaited(app.undo(documentLocator));
        return true;
      case StandardEditingActions.redoActionId:
        if (!stack.canRedo) return false;
        unawaited(app.redo(documentLocator));
        return true;
      default:
        return false;
    }
  }

  @override
  Stream<void> get onStateChanged => _stateChanges.stream;

  /// D12 §2.3: the whole container through the resolved store, by the
  /// standalone Save button's own flow — the strip warning, the key prompt,
  /// the conflict view and the refusal dialog all come with it. The store
  /// clears the model's flag when its write lands, and the shell's change
  /// notification clears this tab's indicator; nothing here clears either.
  ///
  /// False when there is nothing to save or no rendering to raise its dialogs
  /// from; true when the save was started.
  bool _save() {
    final context = hostContext;
    if (context == null || _document == null) return false;
    unawaited(runWebworkSaveDocument(context, documentLocator));
    return true;
  }

  // ── Undo history (§2.2) ──

  /// Null, **by decision**: the history is not handed to Forge.
  ///
  /// Forge calls this on shutdown to *persist* an editor's undo history as
  /// plain JSON under `.forge/undo/`, and calls [restoreUndoHistoryMetadata]
  /// with it on the next open; it has no live surface that shows the labels.
  /// So a projection here would do exactly one thing — write the history to
  /// disk — and D2 §7 keeps it **in-session only and never persisted**. It
  /// would also carry document content out of its container: an entry's label
  /// can name a section (`Run "<headline>"` is a script run's), and for an
  /// encrypted document that headline would land in a plaintext file beside
  /// it. The labels exist, and are Webwork's to show (D2 §7).
  @override
  List<Map<String, dynamic>>? getUndoHistoryMetadata() => null;

  /// Refused, for the reason [getUndoHistoryMetadata] is: D2 §7 makes the
  /// history in-session only, so there is nothing a previous session may put
  /// back. Webwork never writes an entry for this to read, and one written by
  /// something else is ignored rather than trusted.
  @override
  void restoreUndoHistoryMetadata(List<Map<String, dynamic>> entries) {}

  // ── View state (§2.2) ──

  /// The version of the map [saveState] writes.
  @visibleForTesting
  static const viewStateVersion = 1;

  /// D12 §2.2: the **view** only — which of this document's sections are open
  /// as tabs in the pane this editor renders, and which is active. Section ids
  /// and a position, never content: the content is in the container.
  @override
  Map<String, dynamic>? saveState() {
    final pane = app.workspace.panes.first;
    final ids = [
      for (final tab in pane.sectionTabs)
        if (tab.documentLocator == documentLocator) tab.sectionId,
    ];
    if (ids.isEmpty) return null;
    final active = app.workspace.latestTabFor(documentLocator);
    return {
      'version': viewStateVersion,
      'sections': ids,
      if (active != null && active.documentLocator == documentLocator)
        'active': active.sectionId,
    };
  }

  /// Reopens the sections [state] names that this document still has, and
  /// activates the one that was active. A section that no longer exists is
  /// skipped: the view is restored as far as the document now allows, and
  /// nothing about the document is changed by restoring it.
  @override
  void restoreState(Map<String, dynamic> state) {
    if (state['version'] != viewStateVersion) return;
    final document = _document;
    if (document == null) return;
    final ids = (state['sections'] as List?)?.whereType<String>() ?? const [];
    for (final id in ids) {
      if (document.sections.containsKey(id)) {
        app.workspace.openSection(
          locator: documentLocator,
          sectionId: id,
          paneIndex: 0,
        );
      }
    }
    final active = state['active'];
    if (active is String && document.sections.containsKey(active)) {
      app.workspace.openSection(
        locator: documentLocator,
        sectionId: active,
        paneIndex: 0,
      );
    }
  }
}

/// One **section** of a Webwork document presented to Forge as a tab of its
/// own (D37 §2.3): the section frame and its registered body, as the
/// standalone shell's tab draws it, in any Forge application's panels.
///
/// Its URI is `<locator>#<sectionId>`. It is the document editor narrowed to
/// one section, not a second editor: the sections of one document share the
/// session's one document state and its one D2 §7 history, so undo and redo
/// (Forge's `forge.edit.*`), the dirty indicator and an explicit save act on
/// the document, exactly as the document editor's do, and nothing is pushed
/// into Forge's manager. [getUndoHistoryMetadata] stays null (D2 §7).
///
/// Its view state is the view mode it shows and the block last selected in
/// it — ids, never content.
class ForgeWebworkSectionEditor extends ForgeWebworkEditor {
  ForgeWebworkSectionEditor({
    required super.app,
    required super.documentLocator,
    required this.sectionId,
  }) {
    _sectionTitle = ValueNotifier<String>(_headline());
    _sectionExtension = ValueNotifier<String?>(
      ForgeWebworkEditor._titleFor(documentLocator),
    );
  }

  /// The section this tab shows.
  final String sectionId;

  /// The section as a frame and its host name it.
  WebworkSectionTarget get target =>
      WebworkSectionTarget(documentLocator, sectionId);

  late final ValueNotifier<String> _sectionTitle;
  late final ValueNotifier<String?> _sectionExtension;

  /// What the tab shows: rendered, source or side by side (D4 §1.3).
  WebworkViewMode get viewMode => _viewMode;
  set viewMode(WebworkViewMode mode) => _setViewMode(mode);
  WebworkViewMode _viewMode = WebworkViewMode.rendered;

  /// The section's headline, falling back to its id.
  String _headline() =>
      app.workspace.sectionAt(target)?.headline ?? sectionId;

  @override
  void _onAppChanged() {
    _sectionTitle.value = _headline();
    super._onAppChanged();
  }

  @override
  void dispose() {
    super.dispose();
    _sectionTitle.dispose();
    _sectionExtension.dispose();
    _rebuild.dispose();
  }

  @override
  ValueListenable<String> get title => _sectionTitle;

  /// The document the section is in.
  @override
  ValueListenable<String?> get titleExtension => _sectionExtension;

  @override
  IconData get icon => Icons.article_outlined;

  @override
  Uri get uri => Uri.parse('$documentLocator#$sectionId');

  void _setViewMode(WebworkViewMode mode) {
    if (_viewMode == mode) return;
    _viewMode = mode;
    if (!_stateChanges.isClosed) _stateChanges.add(null);
    _rebuild.value++;
  }

  /// Bumped when the view mode changes, so both renderings redraw.
  final ValueNotifier<int> _rebuild = ValueNotifier(0);

  Widget _section() => ValueListenableBuilder<int>(
    valueListenable: _rebuild,
    builder: (context, _, _) => WebworkSectionEditor(
      target: target,
      viewMode: _viewMode,
      onViewMode: _setViewMode,
    ),
  );

  @override
  Widget buildMain(BuildContext context) => WebworkAppScope(
    state: app,
    child: KeyedSubtree(key: _mainKey, child: _section()),
  );

  @override
  Widget buildCopy(BuildContext context) =>
      WebworkAppScope(state: app, child: _section());

  /// The section, when its body reports no finer unit.
  @override
  ForgeContextTarget? contextTargetAt(Offset globalPosition) {
    final focus = WebworkActionFocus.at(app, target);
    if (focus.kind != WebworkFocusKind.section) return null;
    final context = hostContext;
    if (context == null) return null;
    app.setTreeFocus(null);
    return WebworkForgeContextTarget(
      editor: this,
      focus: focus,
      context: context,
    ).toForgeTarget();
  }

  /// The view mode and the block last selected in the section.
  @override
  Map<String, dynamic>? saveState() {
    final selection = app.blockSelection;
    return {
      'version': ForgeWebworkEditor.viewStateVersion,
      'viewMode': _viewMode.name,
      if (selection != null && selection.appliesTo(documentLocator, sectionId))
        'block': selection.blockId,
    };
  }

  /// Restores the view mode, and the selected block as the anchor an
  /// annotation is written against (D2 §4.1).
  @override
  void restoreState(Map<String, dynamic> state) {
    if (state['version'] != ForgeWebworkEditor.viewStateVersion) return;
    final mode = WebworkViewMode.values.asNameMap()[state['viewMode']];
    if (mode != null) _setViewMode(mode);
    final block = state['block'];
    if (block is String) {
      app.setBlockSelection(
        WebworkBlockSelection(
          documentLocator: documentLocator,
          sectionId: sectionId,
          blockId: block,
        ),
      );
    }
  }
}
