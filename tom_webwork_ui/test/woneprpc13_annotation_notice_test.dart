/// woneprpc13 — the §4.1 discovery warning has to reach a person.
///
/// The warning is the only output of discovery that is not a store: a folder
/// holding both collaboration files is served by the encrypted one and the
/// plaintext one is ignored, which means annotations somebody wrote are not
/// being shown and new ones will not join them. Computing that and dropping it
/// — which is what the factory did before this todo — leaves the user with two
/// files, one of them silently dead.
///
/// It is a snack bar and not the dialog `errors` gets, because the store
/// *opened*; and it is consumed on display, because a warning re-raised on
/// every rebuild is one a user learns to dismiss unread.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = '00000000-0000-4000-8000-000000000001';
const _locator = '/docs/handbook.webwork.kdbx';
const _warning = 'Folder /docs holds both collaboration files.';

/// A §4.1-shaped finding: a sentence to show and a payload to log.
TomDiagnosticNotice _finding([String message = _warning]) =>
    TomDiagnosticNotice(
      operation: webworkCollaborationDiscoveryOperation,
      fields: const {'folder': '/docs', 'using': 'kdbx'},
      message: message,
    );

final class _EmptyStore extends WebworkAnnotationStoreBase {
  _EmptyStore(this.scope);

  @override
  final WebworkAnnotationScope scope;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}

WebworkDocument _doc() {
  final d = WebworkDocument.of(rootId: _idRoot, sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ),
  ]);
  return d;
}

WebworkAnnotationController _controller({
  List<TomDiagnosticNotice> warnings = const [],
  TomDiagnostics? diagnostics,
}) =>
    WebworkAnnotationController(
      settings: WebworkCollaborationSettings(),
      diagnostics: diagnostics ?? const TomNullDiagnostics(),
      createStore: (scope, backend, form) =>
          WebworkAnnotationStoreResult(_EmptyStore(scope), warnings: warnings),
    );

WebworkAppState _state(WebworkAnnotationController annotations) {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    annotations: annotations,
  );
}

Widget _host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

void main() {
  testWidgets('WONEPRPC13-11: a discovery warning reaches the shell',
      (tester) async {
    final app = _state(_controller(warnings: [_finding()]));
    await tester.pumpWidget(_host(app));

    app.workspace.openDocument(
      WebworkOpenDocument(locator: _locator, document: _doc()),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('webwork-annotation-notice')), findsOneWidget);
    expect(find.text(_warning), findsOneWidget);
    expect(find.byKey(const Key('webwork-annotation-error')), findsNothing,
        reason: 'the store opened — this is a warning, not a failure');
    app.dispose();
  });

  testWidgets('WONEPRPC13-12: and is consumed, not re-raised on every rebuild',
      (tester) async {
    final controller = _controller(warnings: [_finding()]);
    final app = _state(controller);
    await tester.pumpWidget(_host(app));

    app.workspace.openDocument(
      WebworkOpenDocument(locator: _locator, document: _doc()),
    );
    await tester.pumpAndSettle();
    expect(controller.notices, isEmpty, reason: 'taken on display');

    // Dismiss it and make the controller notify again for an unrelated reason.
    ScaffoldMessenger.of(tester.element(find.byType(WebworkShell)))
        .removeCurrentSnackBar();
    await tester.pumpAndSettle();
    controller.refresh();
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('webwork-annotation-notice')), findsNothing);
    app.dispose();
  });

  testWidgets('WONEPRPC13-13: a folder opened before the shell mounts is '
      'still reported', (tester) async {
    final controller = _controller(warnings: [_finding()]);
    final app = _state(controller);
    // The retain happens with no shell in the tree at all — the case a restored
    // workspace produces, and the one a listener attached in
    // `didChangeDependencies` cannot see.
    await controller.retain(_locator);
    expect(controller.notices, hasLength(1));

    await tester.pumpWidget(_host(app));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('webwork-annotation-notice')), findsOneWidget);
    app.dispose();
  });

  testWidgets('WONEPRPC13-14: a folder with nothing to report shows nothing',
      (tester) async {
    final app = _state(_controller());
    await tester.pumpWidget(_host(app));

    app.workspace.openDocument(
      WebworkOpenDocument(locator: _locator, document: _doc()),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('webwork-annotation-notice')), findsNothing);
    app.dispose();
  });
}
