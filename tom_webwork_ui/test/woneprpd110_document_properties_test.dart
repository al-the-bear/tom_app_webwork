/// woneprpd110 — a user can set a document's preferences.
///
/// Two groups live in document preferences — the D13 §4.2 AI opt-out and the
/// D32 §4.3.2 scripting narrowing — and nothing in the shell could read or
/// write either. The D4 §5.1 document-properties dialog, opened from the
/// Explorer's row menu, does both, and shows a group this build does not know
/// as present and read-only, as §5.7 requires it be kept.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_testkit/fake_ai_run.dart';
import 'package:tom_core_llm/tom_core_llm.dart';

const _locator = '/docs/handbook.webwork';
const _idRoot = '11111111-1111-4111-8111-111111111111';
const _idText = '22222222-2222-4222-8222-222222222222';

class _Available extends LlmProvider {
  @override
  String get id => 'available';

  @override
  bool get isAvailable => true;
  @override
  String? get unavailableReason => null;
  @override
  LlmCapabilities get capabilities => const LlmCapabilities(
        canComplete: true,
        canEmbed: false,
        canUseTools: false,
        maxContextTokens: 8000,
      );
  @override
  Stream<LlmEvent> run(LlmRequest request) =>
      fakeAiRun(request, _answer(request));

  Stream<String> _answer(LlmRequest request) => Stream.value('x');
  @override
  Future<List<double>> embed(String text) async => const [];
}

WebworkDocument _doc() {
  final d = WebworkDocument(
    rootId: _idRoot,
    // A group from a newer build: kept verbatim, never editable here.
    preferences: WebworkPreferences.fromMap(const {
      'review': {'reviewers': 2},
    }),
  );
  d.attachSection(WebworkSection(
    id: _idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    children: const [WebworkChild(ref: WebworkRef(sectionId: _idText))],
  ));
  d.attachSection(WebworkSection(
    id: _idText,
    headline: 'Introduction',
    type: WebworkSectionType.text,
    content: const {'blocks': <Object?>[]},
  ));
  return d;
}

Future<WebworkAppState> _shell(WidgetTester tester) async {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    ai: WebworkAiController(provider: _Available()),
  );
  addTearDown(app.dispose);
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: app,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    ),
  ));
  app.workspace
      .openDocument(WebworkOpenDocument(locator: _locator, document: _doc()));
  app.workspace.openSection(locator: _locator, sectionId: _idText);
  await tester.pumpAndSettle();
  return app;
}

Future<void> _openProperties(WidgetTester tester) async {
  final row = find.descendant(
    of: find.byKey(const Key('webwork-explorer')),
    matching: find.text('Introduction'),
  );
  await tester.tapAt(tester.getCenter(row), buttons: kSecondaryButton);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('webwork-tree-document-properties')));
  await tester.pumpAndSettle();
}

Future<void> _close(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('webwork-docprefs-close')));
  await tester.pumpAndSettle();
}

void main() {
  group('woneprpd110 the document-properties dialog', () {
    testWidgets(
        'D110-01: offered from the row menu even with no host bound [0930]',
        (tester) async {
      await _shell(tester);
      await _openProperties(tester);
      expect(find.byKey(const Key('webwork-document-properties')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-tree-print')), findsNothing,
          reason: 'host commands are absent without a host; properties are not');
    });

    testWidgets(
        'D110-02: switching AI off for the document takes effect — the AI '
        'action goes grey with the document\'s reason — and is one undo '
        'entry [0930]', (tester) async {
      final app = await _shell(tester);
      await _openProperties(tester);
      await tester.tap(find.byKey(const Key('webwork-docprefs-ai')));
      await tester.pumpAndSettle();
      await _close(tester);

      final document = app.workspace.documents[_locator]!;
      expect(document.preferences.aiEnabled, isFalse);
      final button = tester.widget<PopupMenuButton<WebworkAiAction>>(
          find.byKey(const Key('webwork-action-ai')));
      expect(button.enabled, isFalse);
      expect(button.tooltip, 'This document has AI switched off.');
      expect(app.undoFor(_locator)!.undoCount, 1);

      await _openProperties(tester);
      await tester.tap(find.byKey(const Key('webwork-docprefs-ai')));
      await tester.pumpAndSettle();
      expect(document.preferences[WebworkPreferences.aiGroup], isNull,
          reason: 'allowing again removes the group: absent means allowed');
    });

    testWidgets(
        'D110-03: the scripting narrowing is editable, and only narrows '
        '[0930]', (tester) async {
      final app = await _shell(tester);
      final document = app.workspace.documents[_locator]!;
      await _openProperties(tester);

      final dcli = find.byKey(const Key('webwork-docprefs-full-dcliBridges'));
      await tester.ensureVisible(dcli);
      await tester.tap(dcli);
      await tester.pumpAndSettle();
      expect(
          document.scriptingPermissions
              .forProfile(ScriptProfile.full)
              .dcliBridges,
          isFalse);

      final timeout = find.byKey(const Key('webwork-docprefs-full-timeout'));
      await tester.ensureVisible(timeout);
      await tester.enterText(timeout, '5');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(
          document.scriptingPermissions.forProfile(ScriptProfile.full).timeout,
          const Duration(seconds: 5));

      await tester.ensureVisible(dcli);
      await tester.tap(dcli);
      await tester.pumpAndSettle();
      expect(
          document.scriptingPermissions
              .forProfile(ScriptProfile.full)
              .dcliBridges,
          isNull,
          reason: 'on states nothing — a document cannot store a grant');
    });

    testWidgets(
        'D110-04: a group this build does not know is shown read-only and '
        'survives the edits around it [0930]', (tester) async {
      final app = await _shell(tester);
      final document = app.workspace.documents[_locator]!;
      await _openProperties(tester);

      final unknown = find.byKey(const Key('webwork-docprefs-unknown-review'));
      await tester.ensureVisible(unknown);
      expect(unknown, findsOneWidget);
      expect(find.textContaining('reviewers: 2'), findsOneWidget);
      expect(
          find.descendant(of: unknown, matching: find.byType(Switch)),
          findsNothing);

      await tester.tap(find.byKey(const Key('webwork-docprefs-ai')));
      await tester.pumpAndSettle();
      expect(document.preferences['review'], {'reviewers': 2});
    });
  });
}
