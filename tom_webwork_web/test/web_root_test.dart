/// wonecodeprpc6 — the web composition root says what a browser build is.
///
/// A composition root's whole job is to pick concrete implementations, so its
/// tests are about *which* it picked. Three claims matter here, and each is one
/// D3 §5 sentence made executable:
///
/// 1. **Remote backends only.** Web has no local filesystem, so a
///    filesystem locator must not resolve — and must fail as an address this
///    build does not handle, not as a file that happens to be missing.
/// 2. **KDBX is registered** (kpass2): every document form has a codec, and
///    the formats Save as and New offer are the store's, KDBX included.
/// 3. **The same content views as the desktop root.** The todo that asked for
///    this root said registering them is the point: a content view that does
///    not build for web is the finding a web build exists to produce.
///
/// What these deliberately do **not** do is reach the network. A root test that
/// needed a GitHub token would assert a property of the machine.
///
/// woneqrc5 adds the fourth claim, D3 §5's web sign-in: the Account area's
/// "Sign in" raises the shell's token dialog, the answer lands in the session's
/// in-memory source and — while the settings are locked — nowhere else, the
/// item then names the signed-in host and that a reload signs it out, and
/// "Sign out" empties it again. Still no network: what is driven is the dialog
/// and the source it fills. What a token does once the settings passphrase is
/// typed is `kpass2_browser_settings_test.dart`'s.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_script_editor/tom_webwork_script_editor.dart';
import 'package:tom_webwork_web/main.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

/// The app under test, with the two things a browser supplies replaced.
Widget app({
  AgentAuditLog? auditLog,
  WebworkScriptEditorOpening? scriptEditor,
  TomInMemoryTokenSource? tokens,
}) => WebworkWebApp(
  auditLog: auditLog ?? AgentMemoryAuditLog(),
  scriptEditor: scriptEditor,
  tokens: tokens,
);

/// The composition root's own [WebworkAppState], reached the way the shell
/// reaches it.
WebworkAppState stateOf(WidgetTester tester) =>
    WebworkAppState.of(tester.element(find.byType(WebworkShell)));

void main() {
  testWidgets('WONEPRPD143-W1: the root binds the script editor it was given', (
    tester,
  ) async {
    const editor = WebworkDartScriptEditor();
    await tester.pumpWidget(
      app(scriptEditor: (editor: editor, unavailableReason: null)),
    );
    await tester.pump();
    expect(identical(stateOf(tester).scriptSourceEditor, editor), isTrue);
  });

  testWidgets(
    'WONEPRPD143-W2: a failed opening leaves the D33 §3.7 editor and logs why',
    (tester) async {
      await tester.pumpWidget(
        app(
          scriptEditor: (editor: null, unavailableReason: 'no summaries here'),
        ),
      );
      await tester.pump();
      final state = stateOf(tester);
      expect(state.scriptSourceEditor, isNull);
      final logged = (state.diagnostics as WebworkSessionLog).ring.events.where(
        (e) => e.operation == 'script.editor.unavailable',
      );
      expect(logged.single.fields['reason'], 'no summaries here');
    },
  );

  testWidgets('WONEPRPD139-W1: the root binds the audit trail it was given', (
    tester,
  ) async {
    final log = AgentMemoryAuditLog();
    await tester.pumpWidget(app(auditLog: log));
    await tester.pump();
    final state = stateOf(tester);
    expect(identical(state.audit, log), isTrue);
    expect(identical(state.scripts.audit, log), isTrue);
  });

  testWidgets('WONEB9-W1: the browser root has no AI tab and no AI command: '
      'absent, not disabled (D4 §2.11)', (tester) async {
    await tester.pumpWidget(app());
    await tester.pump();
    final state = stateOf(tester);
    expect(state.aiTrail.isAvailable, isFalse);
    expect(
      [for (final tab in state.areaLayout.activeArea.bottomTabs) tab.id],
      contains(webworkAiTabId),
      reason: 'the Documents area declares it',
    );
    expect(
      [for (final tab in state.areaLayout.bottomTabs) tab.id],
      isNot(contains(webworkAiTabId)),
    );
    expect(
      [for (final action in webworkFrameActions(state)) action.id],
      isNot(contains('webwork.toggleAi')),
    );
  });

  testWidgets('WONECODEPRPC6-1: the shell boots with GitHub as the only '
      'backend [0917]', (tester) async {
    await tester.pumpWidget(app());
    await tester.pump();

    expect(find.byType(WebworkShell), findsOneWidget);
    final state = stateOf(tester);

    // A filesystem path is not an address this build knows. Asserted through
    // the store rather than by inspecting a backend list, because "handles it"
    // is the question a locator actually asks.
    expect(
      () => state.lifecycle.store.storageFor('/tmp/doc.webwork'),
      throwsA(isA<TomStorageException>()),
      reason: 'D3 §5: web has no local-filesystem backend',
    );
    // And a GitHub one is.
    expect(
      state.lifecycle.store.storageFor('github:owner/repo/doc.webwork'),
      isNotNull,
    );
  });

  testWidgets('KPASS2-R1: the KDBX codec is registered beside the bundle one, '
      'so every document form opens here [1113]', (tester) async {
    await tester.pumpWidget(app());
    await tester.pump();
    final state = stateOf(tester);

    expect(
      state.lifecycle.store.codecFor('github:o/r/doc.webwork.kdbx'),
      isA<WebworkKdbxDocumentCodec>(),
    );
    expect(state.lifecycle.store.codecFor('github:o/r/doc.webwork'), isNotNull);
    expect(
      state.lifecycle.store.codecFor('github:o/r/doc.webwork.zip'),
      isNotNull,
    );
  });

  testWidgets('WONECODEPRPC6-3: the same content views as the desktop root are '
      'registered [0917]', (tester) async {
    await tester.pumpWidget(app());
    await tester.pump();
    final registry = stateOf(tester).registry;

    // Named individually rather than as a count: a count passes when a type is
    // swapped for another, which is the change worth catching.
    for (final type in const [
      WebworkBodyKind.richtext,
      WebworkBodyKind.list,
      WebworkBodyKind.kanban,
      WebworkBodyKind.spreadsheet,
      WebworkBodyKind.calendar,
    ]) {
      expect(
        registry.hasBuilderFor(type.bodyType),
        isTrue,
        reason: '${type.name} must render in the browser build too',
      );
    }
  });

  testWidgets(
    'WONEQRC5-1: the root boots signed out with "Sign in" in the Account '
    'area; the dialog driven puts the token in the session source and '
    'nowhere else, and the item says who is signed in and for how long '
    '[1006]',
    (tester) async {
      final tokens = TomInMemoryTokenSource();
      await tester.pumpWidget(app(tokens: tokens));
      await tester.pump();
      final state = stateOf(tester);
      final signIn = state.signIn!;
      expect(signIn.host, TomGitHubStorage.host);
      expect(
        identical(state.tokens, signIn),
        isTrue,
        reason:
            'the Account area, the storage prompt and Configuration share '
            'one keeper',
      );
      expect(signIn.keepsBeyondSession, isFalse);
      expect(signIn.signedIn, isNull);
      // The sign-in is the Account area's (D4 §2.1).
      state.areaLayout.showPinned(TomPinnedAreaKind.account);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tom-sign-in')), findsOneWidget);
      expect(find.byKey(const Key('tom-signed-in')), findsNothing);

      // Below the Account tiles: scrolled into view first.
      await tester.ensureVisible(find.byKey(const Key('tom-sign-in')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tom-sign-in')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tom-token-prompt')), findsOneWidget);
      expect(find.text('Access token for github.com'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('tom-token-secret')),
        'ghp_session',
      );
      await tester.enterText(
        find.byKey(const Key('tom-token-account')),
        'octocat',
      );
      await tester.tap(find.byKey(const Key('tom-token-confirm')));
      await tester.pumpAndSettle();

      // In the session source — the one the backend reads — and recorded
      // nowhere: the settings are locked until their passphrase is typed, so
      // the keeper answers false.
      expect(tokens.listings, const [
        TomTokenListing(host: 'github.com', account: 'octocat'),
      ]);
      expect(
        await signIn.storeToken(
          const TomToken(host: 'github.com', secret: 'ghp_session'),
        ),
        isFalse,
      );
      expect(
        state.settingsStorage!.state,
        WebworkSettingsStorageState.passphraseRequired,
      );
      final github =
          state.lifecycle.store.storageFor('github:owner/repo/doc.webwork')
              as TomGitHubStorage;
      await github.authenticate(); // from the session source, without asking

      expect(find.byKey(const Key('tom-signed-in')), findsOneWidget);
      expect(find.text('octocat@github.com'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('tom-signed-in')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tom-signed-in')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Kept for this tab only; a reload signs you out.'),
        findsOneWidget,
      );
      expect(find.textContaining('ghp_session'), findsNothing);
    },
  );

  testWidgets(
    'WONEQRC5-2: "Sign out" empties the session source, the item reads '
    '"Sign in" again, and a github: locator needs a token again [1006]',
    (tester) async {
      final tokens = TomInMemoryTokenSource(const [
        TomToken(host: 'github.com', secret: 'ghp_held'),
      ]);
      await tester.pumpWidget(app(tokens: tokens));
      await tester.pump();
      final state = stateOf(tester);
      state.areaLayout.showPinned(TomPinnedAreaKind.account);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tom-signed-in')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('tom-signed-in')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tom-signed-in')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tom-sign-out')));
      await tester.pumpAndSettle();
      expect(tokens.listings, isEmpty);
      expect(find.byKey(const Key('tom-sign-in')), findsOneWidget);
      final github =
          state.lifecycle.store.storageFor('github:owner/repo/doc.webwork')
              as TomGitHubStorage;
      await expectLater(
        github.authenticate(),
        throwsA(isA<TomTokenRequiredException>()),
      );
    },
  );

  testWidgets('KPASS2-R2: New and Save as offer the formats of the store, the '
      'encrypted one included [1113]', (tester) async {
    await tester.pumpWidget(app());
    await tester.pump();
    expect(
      webworkWritableFormats(stateOf(tester).lifecycle.store),
      contains(WebworkDocumentFormat.kdbx),
    );
  });
}
