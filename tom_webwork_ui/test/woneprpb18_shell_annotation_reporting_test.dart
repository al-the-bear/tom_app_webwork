/// woneprpb18 — the shell end of D11 §5: an unopenable collaboration store is
/// *reported*, never silently swapped for the other backend.
///
/// The distinction is the whole point of the section. A user who configured the
/// Issues backend and is writing review comments must not have those comments
/// land in a file beside the document because a token expired — they would
/// believe they had filed them, and nobody would ever see them. So the failure
/// has to reach a dialog.
///
/// Reaching it is not free, which is why these tests exist at the shell rather
/// than at the controller: the open is asynchronous and nobody initiated it
/// from a button, so there is no call site holding a `BuildContext`. The shell
/// listens to the controller instead, and that listener is what is exercised
/// here.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';

final class _EmptyStore extends WebworkAnnotationStoreBase {
  _EmptyStore(this.scope);

  @override
  final WebworkAnnotationScope scope;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  /// Nothing to retire: an in-memory store has no durable source.
  @override
  Future<void> retireSource() async {}
}

WebworkDocument _doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ),
  ]);
  return d;
}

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
  testWidgets('a folder that cannot be opened raises a dialog', (tester) async {
    final controller = WebworkAnnotationController(
      settings: WebworkCollaborationSettings(),
      createStore: (scope, backend, form) => throw WebworkAnnotationBackendUnavailable(
        scope: scope,
        requested: backend,
        reason: 'no GitHub token is configured',
      ),
    );
    final app = _state(controller);
    await tester.pumpWidget(_host(app));

    app.workspace.openDocument(
      WebworkOpenDocument(
        locator: 'github:acme/handbook/docs/x.webwork.kdbx',
        document: _doc(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('webwork-annotation-error')), findsOneWidget);
    // The reason has to be *in* the dialog: "annotations are unavailable" with
    // no cause leaves the user nothing to act on, and the one actionable case
    // (§5) is precisely a missing credential.
    expect(find.textContaining('no GitHub token'), findsOneWidget);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-annotation-error')), findsNothing);
    app.dispose();
  });

  testWidgets('the dialog is raised once, not on every rebuild', (tester) async {
    var attempts = 0;
    final controller = WebworkAnnotationController(
      settings: WebworkCollaborationSettings(),
      createStore: (scope, backend, form) {
        attempts++;
        throw WebworkAnnotationBackendUnavailable(
          scope: scope,
          requested: backend,
          reason: 'unreachable',
        );
      },
    );
    final app = _state(controller);
    await tester.pumpWidget(_host(app));

    app.workspace.openDocument(WebworkOpenDocument(
      locator: 'github:acme/handbook/docs/x.webwork.kdbx',
      document: _doc(),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    // A second document in the SAME folder does not re-attempt the open. One
    // folder failed once; reporting it once per document would raise ten
    // identical dialogs when a workspace of ten documents in one unreachable
    // repository is restored.
    app.workspace.openDocument(WebworkOpenDocument(
      locator: 'github:acme/handbook/docs/y.webwork.kdbx',
      document: _doc(),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('webwork-annotation-error')), findsNothing);
    expect(attempts, 1, reason: 'one folder, one attempt, one dialog');
    app.dispose();
  });

  testWidgets('closing the last document in a failed folder re-arms the open',
      (tester) async {
    var attempts = 0;
    final controller = WebworkAnnotationController(
      settings: WebworkCollaborationSettings(),
      createStore: (scope, backend, form) {
        attempts++;
        throw WebworkAnnotationBackendUnavailable(
          scope: scope,
          requested: backend,
          reason: 'unreachable',
        );
      },
    );
    final app = _state(controller);
    await tester.pumpWidget(_host(app));

    const locator = 'github:acme/handbook/docs/x.webwork.kdbx';
    app.workspace.openDocument(
      WebworkOpenDocument(locator: locator, document: _doc()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    // Reopening after the folder emptied is a *gesture*, not a side effect of
    // opening another file — so it tries again, and reports again.
    app.workspace.closeDocument(locator);
    await tester.pumpAndSettle();
    app.workspace.openDocument(
      WebworkOpenDocument(locator: locator, document: _doc()),
    );
    await tester.pumpAndSettle();

    expect(attempts, 2);
    expect(find.byKey(const Key('webwork-annotation-error')), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    app.dispose();
  });

  testWidgets('a folder that opens raises nothing', (tester) async {
    final controller = WebworkAnnotationController(
      settings: WebworkCollaborationSettings(),
      createStore: (scope, backend, form) =>
          WebworkAnnotationStoreResult(_EmptyStore(scope)),
    );
    final app = _state(controller);
    await tester.pumpWidget(_host(app));

    app.workspace.openDocument(WebworkOpenDocument(
      locator: '/docs/local.webwork.kdbx',
      document: _doc(),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('webwork-annotation-error')), findsNothing);
    expect(
      controller.storeFor('/docs/local.webwork.kdbx'),
      isNotNull,
      reason: 'and the store is live, so the section editor can reach it',
    );
    app.dispose();
  });
}
