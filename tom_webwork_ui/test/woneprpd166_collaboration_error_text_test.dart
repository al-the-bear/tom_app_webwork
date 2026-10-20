/// woneprpd166 — a collaboration failure is said in a sentence and logged as
/// structure; its raw text reaches neither the user nor the log.
///
/// An exception's `toString()` was written for a developer, not a reader: a
/// `StateError` prints `Bad state: …`, and a sidecar parse error quotes the
/// file it failed on — which is where people's comments are. D3 §7.1 keeps
/// the log to structural fields for the second reason; the dialog renders a
/// sentence for the first.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// What a sidecar parse failure looks like: it quotes the comment it choked
/// on.
const _quotedComment = 'Alice: the Q3 numbers are wrong, do not ship';

/// A failure that can describe itself structurally, as the GitHub store's
/// exception does.
class _StatusFailure implements Exception, TomStructuredFailure {
  @override
  Map<String, Object> get diagnosticFields => const {'status': 404};

  @override
  String toString() => 'GitHub said: $_quotedComment';
}

final class _QuietStore extends WebworkAnnotationStoreBase {
  _QuietStore(this.scope);

  @override
  final WebworkAnnotationScope scope;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}

WebworkAnnotationController _controllerFailingWith(
  Object failure,
  TomDiagnostics diagnostics,
) => WebworkAnnotationController(
  settings: WebworkCollaborationSettings(),
  diagnostics: diagnostics,
  createStore: (scope, backend, form) => throw failure,
);

Future<void> _showErrors(
  WidgetTester tester,
  WebworkAnnotationController controller,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => reportWebworkAnnotationErrors(context, controller),
            child: const Text('report'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('report'));
  await tester.pumpAndSettle();
}

String _dialogText(WidgetTester tester) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(Text),
      ),
    )
    .map((t) => t.data ?? '')
    .join('\n');

void main() {
  group('the dialog', () {
    testWidgets(
      'WONEPRPD166-1: a StateError is said in its own words, without the '
      'type name [1001]',
      (tester) async {
        final controller = _controllerFailingWith(
          StateError('the folder is already being converted'),
          TomInMemoryDiagnostics(),
        );
        addTearDown(controller.dispose);
        await controller.retain('/docs/one.webwork.kdbx');

        await _showErrors(tester, controller);

        final text = _dialogText(tester);
        expect(text, contains('the folder is already being converted'));
        expect(text, isNot(contains('Bad state')));
        expect(text, isNot(contains('StateError')));
      },
    );

    testWidgets(
      'WONEPRPD166-2: a failure nobody wrote a sentence for shows a sentence, '
      'never the text it carries [1001]',
      (tester) async {
        final controller = _controllerFailingWith(
          FormatException('could not parse YAML near "$_quotedComment"'),
          TomInMemoryDiagnostics(),
        );
        addTearDown(controller.dispose);
        await controller.retain('/docs/one.webwork.kdbx');

        await _showErrors(tester, controller);

        final text = _dialogText(tester);
        expect(text, isNot(contains(_quotedComment)));
        expect(text, isNot(contains('FormatException')));
        expect(text, contains('diagnostics log'));
      },
    );
  });

  group('the log', () {
    test(
      'WONEPRPD166-3: a failure whose message quotes content logs none of it '
      '[1001]',
      () async {
        final diagnostics = TomInMemoryDiagnostics();
        final controller = _controllerFailingWith(
          FormatException('could not parse YAML near "$_quotedComment"'),
          diagnostics,
        );
        addTearDown(controller.dispose);
        await controller.retain('/docs/one.webwork.kdbx');

        final event = diagnostics.events.singleWhere(
          (e) => e.operation == 'collaboration.open.failed',
        );
        expect('${event.fields}', isNot(contains(_quotedComment)));
        expect(event.fields['error'], 'FormatException');
        expect(event.fields.containsKey('reason'), isFalse);
      },
    );

    test('WONEPRPD166-4: what a failure says about itself structurally is '
        'logged, and its text is not [1001]', () async {
      final diagnostics = TomInMemoryDiagnostics();
      final controller = _controllerFailingWith(_StatusFailure(), diagnostics);
      addTearDown(controller.dispose);
      await controller.retain('github:al-the-bear/docs/one.webwork.kdbx');

      final event = diagnostics.events.singleWhere(
        (e) => e.operation == 'collaboration.open.failed',
      );
      expect(event.fields['status'], 404);
      expect(event.fields['error'], '_StatusFailure');
      expect('${event.fields}', isNot(contains(_quotedComment)));
    });

    test('WONEPRPD166-5: a source probe that could not ask logs what failed as '
        'structure [1001]', () async {
      final diagnostics = TomInMemoryDiagnostics();
      // The first store opened is the folder's live one; every other backend
      // the probe asks fails with a message that quotes content.
      WebworkAnnotationBackend? live;
      final controller = WebworkAnnotationController(
        settings: WebworkCollaborationSettings(),
        diagnostics: diagnostics,
        createStore: (scope, backend, form) {
          live ??= backend;
          if (backend != live) {
            throw FormatException('unreadable near "$_quotedComment"');
          }
          return WebworkAnnotationStoreResult(_QuietStore(scope));
        },
      );
      addTearDown(controller.dispose);
      const doc = 'github:al-the-bear/docs/one.webwork.kdbx';
      await controller.retain(doc);
      final scope = controller.storeFor(doc)!.scope;

      final probe = await controller.probeSources(scope);

      expect(
        probe.unreachable,
        isNotEmpty,
        reason: 'precondition: the probe met the failure',
      );
      final asked = probe.unreachable.keys.first;
      final event = diagnostics.events.singleWhere(
        (e) => e.operation == 'collaboration.probe.failed',
      );
      expect(event.fields['backend'], asked.wire);
      expect(event.fields['error'], 'FormatException');
      expect('${event.fields}', isNot(contains(_quotedComment)));
    });
  });
}
