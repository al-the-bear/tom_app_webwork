import 'package:flutter/widgets.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../content/content_view_registry.dart';
import '../controller/workspace_controller.dart';
import '../keys/key_controller.dart';
import '../lifecycle/lifecycle_controller.dart';
import '../navigation/tree.dart';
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

  /// The document-lifecycle command handlers (icon bar / overlay cluster). The
  /// standalone app sets these; when `null` the corresponding buttons disable.
  WebworkShellActions? actions;

  final Set<String> _indexed = {};

  WebworkAppState({
    required this.workspace,
    required this.lifecycle,
    required this.keys,
    this.actions,
    WebworkContentViewRegistry? registry,
    WebworkSearch? search,
    WebworkTreeBuilder? treeBuilder,
  })  : registry = registry ?? WebworkContentViewRegistry(),
        search = search ?? WebworkSearch(),
        treeBuilder = treeBuilder ?? const WebworkTreeBuilder() {
    workspace.addListener(_onWorkspaceChanged);
    _syncIndex();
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

  /// Adds newly opened documents to the index and drops closed ones.
  void _syncIndex() {
    final open = workspace.documents;
    for (final entry in open.entries) {
      if (_indexed.add(entry.key)) {
        search.addDocument(entry.key, entry.value);
      }
    }
    _indexed.removeWhere((locator) {
      if (open.containsKey(locator)) return false;
      search.removeDocument(locator);
      return true;
    });
  }

  @override
  void dispose() {
    workspace.removeListener(_onWorkspaceChanged);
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
