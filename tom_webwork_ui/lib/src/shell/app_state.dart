import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../ai/ai_controller.dart';
import '../collaboration/annotation_controller.dart';
import '../collaboration/annotation_editors.dart';
import '../content/content_view_registry.dart';
import '../controller/workspace_controller.dart';
import '../keys/key_controller.dart';
import '../lifecycle/lifecycle_controller.dart';
import '../navigation/tree.dart';
import '../sync/sync_controller.dart';
import 'shell_actions.dart';

/// The composition root the shell widgets read from: the workspace state, the
/// document lifecycle, the key flow, the content-view registry, and the derived
/// navigation services (tree builder, search index) kept in step with the set
/// of open documents.
///
/// It listens to the [WebworkWorkspaceController] and mirrors document
/// open/close into the [WebworkSearch] index so the Search panel and Explorer
/// always reflect exactly the open set.
class WebworkAppState extends ChangeNotifier {
  final WebworkWorkspaceController workspace;
  final WebworkLifecycleController lifecycle;
  final WebworkKeyController keys;
  final WebworkContentViewRegistry registry;
  final WebworkSearch search;
  final WebworkTreeBuilder treeBuilder;

  /// The D28 §8 sync surface.
  ///
  /// Always present, and empty rather than absent for a local-only workspace —
  /// the shell asks it whether to render an indicator instead of every call
  /// site null-checking a controller.
  final WebworkSyncController sync;

  /// The D13 AI surface: the §8 gate every AI affordance reads, and the one
  /// place a model answer is asked for.
  ///
  /// Non-null for the same reason [sync] is, and unavailable by default: "no AI
  /// is wired" is a state the surface can describe truthfully — the action
  /// disables — whereas a nullable controller would push a null check into
  /// every call site on the way to the same answer.
  final WebworkAiController ai;

  /// The D11 collaboration registry, or null when the composition root wired no
  /// annotation backend.
  ///
  /// Nullable where [sync] is not, and the difference is real rather than
  /// stylistic: an empty sync controller is a truthful description of a
  /// local-only workspace, whereas an annotation controller with no store
  /// factory could only ever fail every folder it was asked for. A build that
  /// has not wired collaboration says so by having none.
  final WebworkAnnotationController? annotations;

  /// The two editors the D11 §8 annotation panel borrows from the content-type
  /// packages (S26).
  ///
  /// Non-nullable where [annotations] is nullable, and the asymmetry is the
  /// same one [sync] already has: an empty registry is a truthful description
  /// of a build that wired no editors, and the panel degrades per slot. A null
  /// registry would only force every call site to null-check its way to the
  /// same answer.
  final WebworkAnnotationEditorRegistry annotationEditors;

  /// The document-lifecycle command handlers (icon bar / overlay cluster). The
  /// standalone app sets these; when `null` the corresponding buttons disable.
  WebworkShellActions? actions;

  /// The block a content-type editor last reported as selected (D2 §4.1), or
  /// null for a section-level anchor. See [setBlockSelection].
  WebworkBlockSelection? get blockSelection => _blockSelection;
  WebworkBlockSelection? _blockSelection;

  final Set<String> _indexed = {};

  WebworkAppState({
    required this.workspace,
    required this.lifecycle,
    required this.keys,
    this.actions,
    this.annotations,
    WebworkContentViewRegistry? registry,
    WebworkAnnotationEditorRegistry? annotationEditors,
    WebworkSearch? search,
    WebworkTreeBuilder? treeBuilder,
    WebworkSyncController? sync,
    WebworkAiController? ai,
  })  : registry = registry ?? WebworkContentViewRegistry(),
        annotationEditors =
            annotationEditors ?? WebworkAnnotationEditorRegistry(),
        search = search ?? WebworkSearch(),
        treeBuilder = treeBuilder ?? const WebworkTreeBuilder(),
        sync = sync ?? WebworkSyncController(),
        ai = ai ?? WebworkAiController() {
    workspace.addListener(_onWorkspaceChanged);
    this.sync.addListener(_onSyncChanged);
    annotations?.addListener(_onSyncChanged);
    this.ai.addListener(_onSyncChanged);
    _syncIndex();
  }

  /// The annotation store serving [locator]'s folder, if one is open.
  ///
  /// The one place the shell resolves a document to its store, so the content
  /// views, the panels and the status line all read the same answer.
  WebworkAnnotationStore? annotationsFor(String locator) =>
      annotations?.storeFor(locator);

  /// Reports the block a content-type editor has selected, or clears the
  /// selection with null.
  ///
  /// The shell keeps exactly **one** selection rather than one per open
  /// document, because there is exactly one focused editor: a selection in a
  /// background tab is not a selection the user is annotating against. Callers
  /// therefore do not have to clear a stale entry when a tab loses focus —
  /// the next report overwrites it, and [WebworkBlockSelection.appliesTo]
  /// makes a selection from elsewhere invisible to a panel it does not belong
  /// to.
  void setBlockSelection(WebworkBlockSelection? selection) {
    if (_blockSelection == selection) return;
    _blockSelection = selection;
    notifyListeners();
  }

  /// Re-indexes a document after an in-place edit (a body editor mutated a
  /// section). Call after marking the document dirty.
  void reindexDocument(String locator) {
    final doc = workspace.documents[locator];
    if (doc != null) search.addDocument(locator, doc);
    notifyListeners();
  }

  void _onWorkspaceChanged() {
    _syncIndex();
    notifyListeners();
  }

  void _onSyncChanged() => notifyListeners();

  /// Mirrors the open set into the derived services: the search index, the sync
  /// loop and the D11 collaboration registry.
  ///
  /// All three are driven from the same place because all three answer the same
  /// question — *which documents are open right now* — and letting them drift
  /// is how a closed document keeps costing sync requests, or how a folder's
  /// store outlives the last document that needed it.
  void _syncIndex() {
    final open = workspace.documents;
    for (final entry in open.entries) {
      if (_indexed.add(entry.key)) {
        search.addDocument(entry.key, entry.value);
        final handle = workspace.handleFor(entry.key);
        if (handle != null) sync.track(handle);
        unawaited(annotations?.retain(entry.key) ?? Future.value());
      }
    }
    _indexed.removeWhere((locator) {
      if (open.containsKey(locator)) return false;
      search.removeDocument(locator);
      unawaited(sync.untrack(locator));
      unawaited(annotations?.release(locator) ?? Future.value());
      return true;
    });
  }

  @override
  void dispose() {
    workspace.removeListener(_onWorkspaceChanged);
    sync.removeListener(_onSyncChanged);
    annotations?.removeListener(_onSyncChanged);
    ai.removeListener(_onSyncChanged);
    super.dispose();
  }

  /// Looks up the nearest [WebworkAppState] from the widget tree.
  static WebworkAppState of(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<_WebworkAppScope>();
    assert(scope != null, 'No WebworkAppScope found in the widget tree.');
    return scope!.state;
  }
}

/// Provides a [WebworkAppState] to the subtree and rebuilds dependents when it
/// (or the workspace it forwards) notifies.
class WebworkAppScope extends StatelessWidget {
  final WebworkAppState state;
  final Widget child;

  const WebworkAppScope({super.key, required this.state, required this.child});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: state,
        builder: (context, _) => _WebworkAppScope(state: state, child: child),
      );
}

class _WebworkAppScope extends InheritedWidget {
  final WebworkAppState state;

  const _WebworkAppScope({required this.state, required super.child});

  // The [ListenableBuilder] above only rebuilds this widget when [state]
  // actually notified, so a rebuild always means the state changed — even
  // though the (mutable, in-place) [WebworkAppState] instance is identical.
  // Always re-notify dependents.
  @override
  bool updateShouldNotify(_WebworkAppScope oldWidget) => true;
}
