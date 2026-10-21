/// The shell's side of D36: the seam a Workspace browser plugs into, the
/// file-editor registry and the pane-view registry.
///
/// The shell names no workspace package (S26). It declares what it needs —
/// a side panel to show, a way to draw a file tab, a way to know whether a
/// remembered file still exists — and a composition root that wants the
/// Workspace area registers a [WebworkWorkspaceHost] for it. A root that
/// registers none (the browser root, the Forge host) has no Workspace area
/// at all (D36 §12).
library;

import 'package:flutter/widgets.dart';

import '../controller/workspace_controller.dart';
import 'file_kind.dart';

/// What a composition root registers to have a Workspace area (D36 §1.3).
abstract interface class WebworkWorkspaceHost {
  /// The Workspace area's side panel (D36 §3, W18).
  Widget buildArea(BuildContext context);

  /// The body of a file tab: the file read and handed to its kind's editor,
  /// or the reason it cannot be shown (D36 §5.3).
  Widget buildFileTab(BuildContext context, WebworkFileTab tab);

  /// Whether the file or folder [path] of [root] still exists — what decides
  /// whether a remembered tab is restored (D36 §5.4).
  Future<bool> exists(String root, String path);

  /// Notifies whenever a file's unsaved state or history changes, so the tab
  /// row, the icon bar and the status line can redraw.
  Listenable get changes;

  /// Whether [tab] holds unsaved changes — the tab row's dirty dot.
  bool isDirty(WebworkFileTab tab);

  /// One tab for each open file with unsaved changes — what save-all and the
  /// quit prompt cover (D36 §6.2).
  List<WebworkFileTab> get dirtyFiles;

  /// Saves [tab]'s file (D36 §6.2). True when the file is saved — or had
  /// nothing to save; false when the save did not happen (a refusal, a
  /// change on disk the user has to settle first, a declined confirmation).
  Future<bool> save(BuildContext context, WebworkFileTab tab);

  /// Settles [tab]'s unsaved changes the way D4 §4.5 settles a document's:
  /// asks save / discard / cancel and acts on the answer. True when the
  /// caller may go ahead.
  Future<bool> settle(BuildContext context, WebworkFileTab tab);

  /// Whether [tab] may close now — settling it first when it is the last
  /// tab on a dirty file (D36 §6.2). False keeps the tab open.
  Future<bool> mayClose(BuildContext context, WebworkFileTab tab);

  /// [tab]'s own history (D36 §6.4), which the shell's Undo and Redo act on
  /// while it is the active tab.
  bool canUndo(WebworkFileTab tab);
  bool canRedo(WebworkFileTab tab);
  Future<void> undo(BuildContext context, WebworkFileTab tab);
  Future<void> redo(BuildContext context, WebworkFileTab tab);
}

/// Draws a file of one kind (D36 §5.3).
typedef WebworkFileEditorBuilder = Widget Function(
  BuildContext context,
  WebworkFileTab tab,
);

/// The D36 §5.3 file-editor registry: one editor per file kind.
///
/// A total map in intent and a partial one in any given build: a kind with no
/// editor is drawn by the host's fallback — the plain text, read-only, with the
/// sentence saying so — and [WebworkFileKind.binary] has none by definition.
class WebworkFileEditorRegistry {
  final Map<WebworkFileKind, WebworkFileEditorBuilder> _builders = {};

  /// Registers [builder] for [kind], replacing any earlier one.
  void register(WebworkFileKind kind, WebworkFileEditorBuilder builder) {
    assert(
      kind != WebworkFileKind.binary && kind != WebworkFileKind.document,
      'a binary file has no editor, and a document opens through the lifecycle',
    );
    _builders[kind] = builder;
  }

  /// The editor for [kind], or null when this build has none.
  WebworkFileEditorBuilder? builderFor(WebworkFileKind kind) => _builders[kind];
}

/// A view a host draws over a folder, opened as a [WebworkViewTab] (D36 §11).
class WebworkPaneView {
  /// The id a [WebworkViewTab] names it by.
  final String id;

  /// The tab title for a view over [tab]'s folder.
  final String Function(WebworkViewTab tab) title;

  /// The view's body.
  final Widget Function(BuildContext context, WebworkViewTab tab) build;

  const WebworkPaneView({
    required this.id,
    required this.title,
    required this.build,
  });
}

/// The registered pane views, by id.
class WebworkPaneViewRegistry {
  final Map<String, WebworkPaneView> _views = {};

  void register(WebworkPaneView view) => _views[view.id] = view;

  WebworkPaneView? operator [](String id) => _views[id];

  bool has(String id) => _views.containsKey(id);
}
