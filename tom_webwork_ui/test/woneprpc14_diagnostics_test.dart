/// woneprpc14 — the shell's transient surfaces now leave a record.
///
/// Every one of the three facts this controller reports has exactly one
/// destination, and each of those destinations is a widget that goes away: a
/// §4.1 finding is a snack bar consumed on display, an unopenable folder is a
/// dialog the user dismisses, a D13 §8 unavailability is a snack bar consumed
/// the same way. All three were correct as *interfaces* and useless as
/// *records* — after the widget went, the fact was gone from the process, and a
/// user who says "it stopped showing my annotations" had nothing to attach to a
/// bug report.
///
/// The fix is not a second display. It is the D3 §7 port, which core already
/// ships with a null-object default, bound by the composition root. So the two
/// destinations fill at the same moment and empty at different ones — and that
/// asymmetry is what every test here is about.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _folder = '/docs';
const _locator = '$_folder/handbook.webwork.kdbx';

final class _Store extends WebworkAnnotationStoreBase {
  _Store(this.scope);

  @override
  final WebworkAnnotationScope scope;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}

TomDiagnosticNotice _finding([String message = 'both files are here']) =>
    TomDiagnosticNotice(
      operation: webworkCollaborationDiscoveryOperation,
      fields: const {'folder': _folder, 'using': 'kdbx'},
      message: message,
    );

List<TomDiagnosticEvent> _of(TomInMemoryDiagnostics sink, String op) =>
    sink.events.where((event) => event.operation == op).toList();

void main() {
  late TomInMemoryDiagnostics sink;

  setUp(() => sink = TomInMemoryDiagnostics());

  group('woneprpc14 a finding is shown once and recorded once', () {
    test('WONEPRPC14-6: it reaches BOTH destinations, and the record outlives '
        'the display [0918]', () async {
      final controller = WebworkAnnotationController(
        settings: WebworkCollaborationSettings(),
        diagnostics: sink,
        createStore: (scope, backend, form) => WebworkAnnotationStoreResult(
          _Store(scope),
          warnings: [_finding()],
        ),
      );
      await controller.retain(_locator);

      expect(controller.notices, hasLength(1));
      final logged = _of(sink, webworkCollaborationDiscoveryOperation);
      expect(logged, hasLength(1));
      expect(logged.single.level, TomDiagnosticLevel.warn);
      expect(logged.single.fields['folder'], _folder);

      // The asymmetry. Showing it empties the queue and touches nothing else.
      controller.takeNotices();
      expect(controller.notices, isEmpty);
      expect(_of(sink, webworkCollaborationDiscoveryOperation), hasLength(1),
          reason: 'the record is what a bug report is built from');
      controller.dispose();
    });

    test('WONEPRPC14-7: a build that binds no sink behaves identically [0918]',
        () async {
      // The null object earning its place: forgetting to bind a sink must lose
      // records and never change what the program does.
      final controller = WebworkAnnotationController(
        settings: WebworkCollaborationSettings(),
        createStore: (scope, backend, form) => WebworkAnnotationStoreResult(
          _Store(scope),
          warnings: [_finding()],
        ),
      );
      await controller.retain(_locator);
      expect(controller.notices, hasLength(1));
      controller.dispose();
    });

    test('WONEPRPC14-8: an unopenable folder is logged as an error, with a '
        'locator and no content [0918]', () async {
      final controller = WebworkAnnotationController(
        settings: WebworkCollaborationSettings(),
        diagnostics: sink,
        createStore: (scope, backend, form) => throw
            WebworkAnnotationBackendUnavailable(
          scope: scope,
          requested: backend,
          reason: 'no GitHub token is configured',
        ),
      );
      await controller.retain(_locator);

      expect(controller.errors, hasLength(1));
      final logged = _of(sink, 'collaboration.open.failed');
      expect(logged, hasLength(1));
      expect(logged.single.level, TomDiagnosticLevel.error);
      expect(logged.single.fields['folder'], _folder);
      expect(logged.single.fields['error'],
          'WebworkAnnotationBackendUnavailable');
      // Structure, not the failure's text (woneprpd166): which backend was
      // asked for, and no `reason`.
      expect(
        logged.single.fields['requested'],
        isIn(WebworkAnnotationBackend.values.map((b) => b.wire)),
      );
      expect(logged.single.fields.containsKey('reason'), isFalse);

      // Dismissing the dialog is not deleting the evidence.
      controller.dismiss(controller.errors.single);
      expect(controller.errors, isEmpty);
      expect(_of(sink, 'collaboration.open.failed'), hasLength(1));
      controller.dispose();
    });

    test('WONEPRPC14-9: a migration logs its target\'s findings without '
        'showing them [0918]', () async {
      final controller = WebworkAnnotationController(
        settings: WebworkCollaborationSettings(),
        diagnostics: sink,
        createStore: (scope, backend, form) => WebworkAnnotationStoreResult(
          _Store(scope),
          // On the target only: a `github:` folder resolves to the Issues
          // backend by default, so the sidecar is the destination here.
          warnings: backend == WebworkAnnotationBackend.sidecar
              ? [_finding('the target folder has something to say')]
              : const [],
        ),
      );
      const document = 'github:acme/docs/handbook.webwork.kdbx';
      await controller.retain(document);
      await controller.beginMigration(
        scope: WebworkAnnotationScope.forDocument(document),
        to: WebworkAnnotationBackend.sidecar,
      );

      // Declining to interrupt an operator reading a report is not the same as
      // declining to record — which is only expressible because the two
      // destinations are separate.
      expect(controller.notices, isEmpty);
      expect(_of(sink, webworkCollaborationDiscoveryOperation), hasLength(1));
      controller.dispose();
    });
  });

  group('woneprpc14 the D13 §8 notice is recorded too', () {
    test('WONEPRPC14-10: an unavailability episode survives clearNotice '
        '[0918]', () async {
      final notices = Stream<String>.value('No AI server could be reached.');
      final controller = WebworkAiController(
        notices: notices,
        diagnostics: sink,
      );
      await Future<void>.delayed(Duration.zero);

      expect(controller.pendingNotice, isNotNull);
      controller.clearNotice();
      expect(controller.pendingNotice, isNull);

      final logged = _of(sink, 'ai.unavailable');
      expect(logged, hasLength(1));
      expect(logged.single.level, TomDiagnosticLevel.warn);
      expect('${logged.single.fields['reason']}', contains('AI server'));
      controller.dispose();
    });
  });
}
