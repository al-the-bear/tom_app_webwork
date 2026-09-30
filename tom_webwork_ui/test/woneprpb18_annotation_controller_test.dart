/// woneprpb18 — the shell half of "reach the annotation store from the app".
///
/// The controller exists because D11 §1.1 scopes a collaboration store to a
/// **folder** while the shell opens **documents**. Nothing else in the shell has
/// that mismatch: search, sync and the tree are all per document, so a plain
/// per-document map would have been enough for every one of them and is wrong
/// for exactly this one. Two documents in one repository must see one store —
/// otherwise each holds half the issue cache and a comment added through one is
/// invisible in the other until a reload.
///
/// The store is also the only object the shell holds that genuinely needs
/// disposing (D11 §3: a broadcast controller, and an HTTP client on the GitHub
/// backend). Refcounting is therefore not an optimisation here — releasing on
/// the first document's close would tear the store out from under the second.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// A store that records its own lifecycle, so the tests can assert on *how
/// many* were built and disposed rather than only on what they returned.
final class _RecordingStore extends WebworkAnnotationStoreBase {
  _RecordingStore(this.scope, this.backend);

  @override
  final WebworkAnnotationScope scope;

  final WebworkAnnotationBackend backend;

  int loads = 0;
  int disposals = 0;
  int retirements = 0;

  /// Set to have [loadAll] fail — the "the folder is there but unreadable"
  /// case, which must not be confused with a backend the scope cannot serve.
  Object? loadError;

  @override
  Future<void> loadAll() async {
    loads++;
    final failure = loadError;
    if (failure != null) throw failure;
  }

  @override
  Future<void> persist(Set<String> sections) async {}

  /// Nothing to retire — but counted, because the D11 §5 migration tests
  /// assert that retirement is a *second*, separate act.
  @override
  Future<void> retireSource() async {
    retirements++;
  }

  @override
  Future<void> dispose() async {
    disposals++;
    await super.dispose();
  }
}

void main() {
  late List<_RecordingStore> built;

  WebworkAnnotationController controllerFor({
    WebworkCollaborationSettings? settings,
    WebworkAnnotationStoreFactory? createStore,
  }) =>
      WebworkAnnotationController(
        settings: settings ?? WebworkCollaborationSettings(),
        createStore: createStore ??
            (scope, backend, form) {
              final store = _RecordingStore(scope, backend);
              built.add(store);
              return WebworkAnnotationStoreResult(store);
            },
      );

  setUp(() => built = []);

  group('woneprpb18 one store per FOLDER (D11 §1.1)', () {
    test('two documents in one folder share a single store', () async {
      final controller = controllerFor();
      await controller.retain('/docs/one.webwork.kdbx');
      await controller.retain('/docs/two.webwork.zip');

      expect(built, hasLength(1), reason: 'one folder, one store');
      expect(
        controller.storeFor('/docs/one.webwork.kdbx'),
        same(controller.storeFor('/docs/two.webwork.zip')),
      );
      expect(built.single.loads, 1, reason: 'and loaded exactly once');
      controller.dispose();
    });

    test('documents in different folders get different stores', () async {
      final controller = controllerFor();
      await controller.retain('/docs/a.webwork.kdbx');
      await controller.retain('/other/b.webwork.kdbx');
      expect(built, hasLength(2));
      expect(
        controller.storeFor('/docs/a.webwork.kdbx'),
        isNot(same(controller.storeFor('/other/b.webwork.kdbx'))),
      );
      controller.dispose();
    });

    test('releasing one of two documents keeps the store alive', () async {
      final controller = controllerFor();
      await controller.retain('/docs/one.webwork.kdbx');
      await controller.retain('/docs/two.webwork.zip');

      await controller.release('/docs/one.webwork.kdbx');
      expect(built.single.disposals, 0);
      expect(controller.storeFor('/docs/two.webwork.zip'), isNotNull);

      await controller.release('/docs/two.webwork.zip');
      expect(built.single.disposals, 1, reason: 'exactly one, exactly once');
      expect(controller.storeFor('/docs/two.webwork.zip'), isNull);
      controller.dispose();
    });

    test('releasing a document that was never retained is a no-op', () async {
      final controller = controllerFor();
      await controller.release('/docs/ghost.webwork.kdbx');
      expect(built, isEmpty);
      controller.dispose();
    });

    test('a second retain of the SAME document still refcounts', () async {
      // Two panes on one document is a normal shell state; the second close
      // must not dispose a store the first pane is still reading.
      final controller = controllerFor();
      await controller.retain('/docs/one.webwork.kdbx');
      await controller.retain('/docs/one.webwork.kdbx');
      expect(built, hasLength(1));

      await controller.release('/docs/one.webwork.kdbx');
      expect(built.single.disposals, 0);
      await controller.release('/docs/one.webwork.kdbx');
      expect(built.single.disposals, 1);
      controller.dispose();
    });

    test('dispose tears down every remaining store', () async {
      final controller = controllerFor();
      await controller.retain('/docs/a.webwork.kdbx');
      await controller.retain('/other/b.webwork.kdbx');
      controller.dispose();
      await pumpEventQueue();
      expect(built.map((s) => s.disposals), everyElement(1));
    });
  });

  group('woneprpb18 backend selection reaches the factory (D11 §5)', () {
    test('a github folder with no setting gets the issues backend', () async {
      final controller = controllerFor();
      await controller.retain('github:al-the-bear/docs/handbook.webwork.kdbx');
      expect(built.single.backend, WebworkAnnotationBackend.githubIssues);
      expect(built.single.scope.folder, 'github:al-the-bear/docs');
      controller.dispose();
    });

    test('a local folder gets the sidecar', () async {
      final controller = controllerFor();
      await controller.retain('/docs/handbook.webwork.kdbx');
      expect(built.single.backend, WebworkAnnotationBackend.sidecar);
      controller.dispose();
    });

    test('the per-location setting overrides the default', () async {
      final controller = controllerFor(
        settings: WebworkCollaborationSettings().withBackend(
          'github:al-the-bear/docs',
          WebworkAnnotationBackend.sidecar,
        ),
      );
      await controller.retain('github:al-the-bear/docs/handbook.webwork.kdbx');
      expect(built.single.backend, WebworkAnnotationBackend.sidecar);
      controller.dispose();
    });

    test('a setting the scope cannot serve is an ERROR, never a fallback',
        () async {
      final controller = controllerFor(
        settings: WebworkCollaborationSettings().withBackend(
          '/docs',
          WebworkAnnotationBackend.githubIssues,
        ),
      );
      await controller.retain('/docs/handbook.webwork.kdbx');

      expect(built, isEmpty, reason: 'no silent sidecar substitute');
      expect(controller.storeFor('/docs/handbook.webwork.kdbx'), isNull);
      expect(controller.errors, hasLength(1));
      expect(
        controller.errors.single.error,
        isA<WebworkAnnotationBackendUnavailable>(),
      );
      controller.dispose();
    });

    test('a factory that refuses the backend surfaces the same way', () async {
      final controller = controllerFor(
        createStore: (scope, backend, form) => throw
            WebworkAnnotationBackendUnavailable(
          scope: scope,
          requested: backend,
          reason: 'no GitHub token is configured',
        ),
      );
      await controller.retain('github:al-the-bear/docs/handbook.webwork.kdbx');
      expect(controller.storeFor('github:al-the-bear/docs/handbook.webwork.kdbx'),
          isNull);
      expect(controller.errors, hasLength(1));
      controller.dispose();
    });

    test('a failed LOAD is reported and the store torn down', () async {
      final controller = controllerFor(
        createStore: (scope, backend, form) {
          final store = _RecordingStore(scope, backend)
            ..loadError = StateError('sidecar is corrupt');
          built.add(store);
          return WebworkAnnotationStoreResult(store);
        },
      );
      await controller.retain('/docs/handbook.webwork.kdbx');
      expect(controller.errors, hasLength(1));
      expect(controller.errors.single.error, isA<StateError>());
      expect(built.single.disposals, 1,
          reason: 'a store that never loaded must not leak');
      expect(controller.storeFor('/docs/handbook.webwork.kdbx'), isNull);
      controller.dispose();
    });

    test('an error is dismissible, so the dialog shows once', () async {
      final controller = controllerFor(
        settings: WebworkCollaborationSettings()
            .withBackend('/docs', WebworkAnnotationBackend.githubIssues),
      );
      await controller.retain('/docs/handbook.webwork.kdbx');
      final error = controller.errors.single;
      controller.dismiss(error);
      expect(controller.errors, isEmpty);
      controller.dispose();
    });
  });

  group('woneprpb18 offline failures are visible (D11 §7.3)', () {
    test('aggregated across folders, because flush() SUCCEEDED', () async {
      final controller = controllerFor();
      await controller.retain('/a/one.webwork.kdbx');
      await controller.retain('/b/two.webwork.kdbx');

      expect(controller.offlineFailureCount, 0);
      built[0].offlineFailures['sec-1'] = 'connection refused';
      built[1].offlineFailures['sec-2'] = 'host lookup failed';
      built[1].offlineFailures['sec-3'] = 'timed out';

      expect(controller.offlineFailureCount, 3);
      expect(
        controller.offlineFailures.keys.map((s) => s.folder),
        containsAll(<String>['/a', '/b']),
      );
      controller.dispose();
    });

    test('a released folder stops contributing', () async {
      final controller = controllerFor();
      await controller.retain('/a/one.webwork.kdbx');
      built.single.offlineFailures['sec-1'] = 'connection refused';
      expect(controller.offlineFailureCount, 1);
      await controller.release('/a/one.webwork.kdbx');
      expect(controller.offlineFailureCount, 0);
      controller.dispose();
    });
  });

  group('woneprpb18 the status line shows the failures', () {
    testWidgets('the indicator is silent while everything is delivered',
        (tester) async {
      final controller = controllerFor();
      await controller.retain('/a/one.webwork.kdbx');
      await tester.pumpWidget(_host(controller));
      expect(find.byType(WebworkAnnotationIndicator), findsOneWidget);
      expect(find.textContaining('undelivered'), findsNothing);
      controller.dispose();
    });

    testWidgets('and names the count once a write has been journalled',
        (tester) async {
      final controller = controllerFor();
      await controller.retain('/a/one.webwork.kdbx');
      await tester.pumpWidget(_host(controller));

      built.single.offlineFailures['sec-1'] = 'connection refused';
      built.single.offlineFailures['sec-2'] = 'timed out';
      controller.refresh();
      await tester.pump();

      expect(find.textContaining('2'), findsWidgets);
      expect(find.textContaining('undelivered'), findsOneWidget);
      controller.dispose();
    });
  });

  // The factory is `FutureOr`-returning because the §4.2 container form is a
  // storage read and the GitHub backend needs a client: neither can be decided
  // synchronously. That opens a window between "a folder was asked for" and "a
  // folder has a store", and the window is not hypothetical — a restored
  // workspace re-opens every document in one tick.
  group('woneprpb18 an open in flight is joined, not duplicated', () {
    /// A factory that hands back its store only when [release] is called, so a
    /// test can put two retains inside the open window deliberately.
    ({
      WebworkAnnotationStoreFactory factory,
      void Function() releaseStore,
    }) gatedFactory() {
      final gate = Completer<void>();
      return (
        factory: (scope, backend, form) async {
          await gate.future;
          final store = _RecordingStore(scope, backend);
          built.add(store);
          return WebworkAnnotationStoreResult(store);
        },
        releaseStore: gate.complete,
      );
    }

    test('two documents opened in one tick build ONE store', () async {
      final gated = gatedFactory();
      final controller = controllerFor(createStore: gated.factory);

      final first = controller.retain('/docs/one.webwork.kdbx');
      final second = controller.retain('/docs/two.webwork.zip');
      gated.releaseStore();
      await Future.wait([first, second]);

      expect(built, hasLength(1), reason: 'the second retain joined the first');
      expect(
        controller.storeFor('/docs/one.webwork.kdbx'),
        same(controller.storeFor('/docs/two.webwork.zip')),
      );
      expect(built.single.loads, 1);
      controller.dispose();
    });

    test('a store both joiners released mid-open is disposed, not kept',
        () async {
      final gated = gatedFactory();
      final controller = controllerFor(createStore: gated.factory);

      final first = controller.retain('/docs/one.webwork.kdbx');
      final second = controller.retain('/docs/two.webwork.zip');
      await controller.release('/docs/one.webwork.kdbx');
      await controller.release('/docs/two.webwork.zip');
      gated.releaseStore();
      await Future.wait([first, second]);

      expect(built.single.disposals, 1, reason: 'nobody is waiting for it');
      expect(controller.storeFor('/docs/one.webwork.kdbx'), isNull);
      controller.dispose();
    });

    test('a release mid-open still leaves the remaining holder served',
        () async {
      final gated = gatedFactory();
      final controller = controllerFor(createStore: gated.factory);

      final first = controller.retain('/docs/one.webwork.kdbx');
      final second = controller.retain('/docs/two.webwork.zip');
      await controller.release('/docs/one.webwork.kdbx');
      gated.releaseStore();
      await Future.wait([first, second]);

      expect(built.single.disposals, 0);
      expect(controller.storeFor('/docs/two.webwork.zip'), isNotNull);

      await controller.release('/docs/two.webwork.zip');
      expect(built.single.disposals, 1);
      controller.dispose();
    });
  });
}

Widget _host(WebworkAnnotationController controller) => MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomLeft,
          child: WebworkAnnotationIndicator(controller: controller),
        ),
      ),
    );
