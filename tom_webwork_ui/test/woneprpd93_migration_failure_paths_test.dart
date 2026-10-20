/// woneprpd93 — the other two acts' failure paths, driven, and `abandon`
/// settled.
///
/// woneprpc74 measured the copy. This drives the retirement check's own
/// refusal (a report from the wrong backend), the panel over a converter that
/// fails, and an abandonment over a store whose retirement would refuse —
/// which cannot fail, and now says so where the missing catch is.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'support/durable_annotation_store.dart';

const _doc = 'github:al-the-bear/docs/handbook.webwork.kdbx';
const _idIntro = 'd9300000-0000-4000-8000-000000000001';
final _scope = WebworkAnnotationScope.forDocument(_doc);

WebworkComment _comment(String id, String body) => WebworkComment(
      id: id,
      created: DateTime.utc(2026, 9, 30),
      author: 'ada',
      body: body,
    );

Future<void> _press(WidgetTester tester, String key) async {
  await tester.runAsync(() async {
    await tester.tap(find.byKey(Key(key)));
    await Future<void>.delayed(Duration.zero);
  });
  await tester.pumpAndSettle();
}

void main() {
  group('the retirement check refuses a report from the wrong backend', () {
    test('D93-05: webworkRetireMigrationSource refuses, retires nothing, and the '
        'sentence is the refusal itself [0930]', () async {
      final durable = <String, Map<String, WebworkSectionAnnotations>>{};
      final source = FakeDurableAnnotationStore(
          _scope, WebworkAnnotationBackend.githubIssues, durable);
      final report = WebworkAnnotationMigrationReport(
        from: WebworkAnnotationBackend.sidecar,
        to: WebworkAnnotationBackend.githubIssues,
        bySection: const [],
      );
      Object? failure;
      try {
        await webworkRetireMigrationSource(
          source: source,
          sourceBackend: WebworkAnnotationBackend.githubIssues,
          report: report,
          heldSections: const {},
        );
      } catch (error) {
        failure = error;
      }
      expect(failure, isA<ArgumentError>());
      expect(source.retirements, 0, reason: 'refused before touching it');
      final said = webworkMigrationFailureMessage(
        failure!,
        step: WebworkMigrationStep.retire,
        active: WebworkAnnotationBackend.githubIssues,
      );
      expect(said, contains('Refusing to retire'));
      expect(said, contains('"sidecar"'));
      expect(said, isNot(contains('was not retired')),
          reason: 'the refusal names its own reason; the reassurance is for '
              'a transport that answered');
    });
  });

  group('the panel over a converter that fails', () {
    late List<FakeDurableAnnotationStore> built;
    late Map<String, Map<String, WebworkSectionAnnotations>> durable;
    WebworkCollaborationForm form = WebworkCollaborationForm.yaml;

    WebworkAnnotationController controller({required Object? convertError}) =>
        WebworkAnnotationController(
          settings: WebworkCollaborationSettings(),
          createStore: (scope, backend, configured) {
            final store = FakeDurableAnnotationStore(scope, backend, durable);
            built.add(store);
            return WebworkAnnotationStoreResult(
              store,
              container: WebworkCollaborationChoice(
                form: form,
                discovery: WebworkCollaborationDiscovery(
                    scope: scope, present: {form}),
              ),
            );
          },
          // A converter honouring the contract the real one now keeps: it
          // either completes or leaves the folder as it was.
          convertContainer: (scope, target) async {
            if (convertError != null) throw convertError;
            form = target;
            return target;
          },
        );

    WebworkAppState app(WebworkAnnotationController c) {
      final keys = WebworkKeyController(
        provider: WebworkKeyProvider(),
        collaborationProvider: WebworkKeyProvider(),
        store: TomInMemoryKeyStore(),
      );
      return WebworkAppState(
        workspace: WebworkWorkspaceController(),
        lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
        keys: keys,
        annotations: c,
      );
    }

    setUp(() {
      built = [];
      durable = {};
      form = WebworkCollaborationForm.yaml;
    });

    testWidgets('D93-06: the convert sentence is shown, the folder is still '
        'on its source form with a live store, and a later run clears it '
        '[0930]', (tester) async {
      final c = controller(convertError: StateError('disk is full'));
      addTearDown(c.dispose);
      await c.retain(_doc);
      await built.single.addComment(_idIntro, _comment('c1', 'first'));
      final state = app(c);
      await tester.pumpWidget(MaterialApp(
        home: WebworkAppScope(
          state: state,
          child: Scaffold(
            body: WebworkBackendMigrationPanel(
              controller: c,
              scope: _scope,
              heldSections: () => const {_idIntro},
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      await _press(tester, 'webwork-convert-run');
      await _press(tester, 'webwork-convert-confirm');

      final failure =
          tester.widget<Text>(find.byKey(const Key('webwork-migrate-failure')));
      expect(failure.data, contains('disk is full'),
          reason: 'a StateError is shown as its own sentence');
      expect(c.collaborationFormOf(_scope), WebworkCollaborationForm.yaml);
      expect(c.storeFor(_doc), isNotNull, reason: 'a live store, re-opened');
      // The panel's orphan probe builds a store of its own on appearance, so
      // the count is not the claim; the re-opened store is the live one.
      final live = c.storeFor(_doc)! as FakeDurableAnnotationStore;
      expect(identical(live, built.first), isFalse,
          reason: 'torn down, then rebuilt');
      expect(live.annotationsFor(_idIntro).comments, hasLength(1),
          reason: 'the re-opened store reads the untouched source');
    });

    testWidgets('D93-07: a failure that is not a refusal shows the convert '
        'reassurance, which the converter now honours [0930]', (tester) async {
      final c = controller(convertError: Exception('the disk went away'));
      addTearDown(c.dispose);
      await c.retain(_doc);
      final state = app(c);
      await tester.pumpWidget(MaterialApp(
        home: WebworkAppScope(
          state: state,
          child: Scaffold(
            body: WebworkBackendMigrationPanel(
              controller: c,
              scope: _scope,
              heldSections: () => const {_idIntro},
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await _press(tester, 'webwork-convert-run');
      await _press(tester, 'webwork-convert-confirm');
      final failure =
          tester.widget<Text>(find.byKey(const Key('webwork-migrate-failure')));
      expect(failure.data, contains('left as it was'));
      expect(failure.data, contains('says so when it re-opens'));
      expect(c.collaborationFormOf(_scope), WebworkCollaborationForm.yaml);
    });
  });

  group('abandon cannot fail', () {
    testWidgets('D93-08: abandoning over a source whose retirement would '
        'refuse settles cleanly — nothing is retired, nothing is shown '
        '[0930]', (tester) async {
      final built = <FakeDurableAnnotationStore>[];
      final durable = <String, Map<String, WebworkSectionAnnotations>>{};
      final c = WebworkAnnotationController(
        settings: WebworkCollaborationSettings(),
        createStore: (scope, backend, configured) {
          final store = FakeDurableAnnotationStore(scope, backend, durable);
          built.add(store);
          return WebworkAnnotationStoreResult(store);
        },
        persistSettings: (_) async => true,
      );
      addTearDown(c.dispose);
      await c.retain(_doc);
      await built.single.addComment(_idIntro, _comment('c1', 'first'));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: WebworkBackendMigrationPanel(
              controller: c,
              scope: _scope,
              heldSections: () => const {_idIntro},
            ),
        ),
      ));
      await _press(tester, 'webwork-migrate-run');
      final source = built.first..failRetireTimes = 5;

      await _press(tester, 'webwork-migrate-keep');

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('webwork-migrate-failure')), findsNothing);
      expect(source.retirements, 0, reason: 'abandon touches no transport');
      expect(c.pendingMigration(_scope), isNull, reason: 'the verdict is taken');
      expect(source.disposals, 1, reason: 'and the source store is let go');
    });
  });
}
