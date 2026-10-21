/// wonecodeprpc6 — the web composition root says what a browser build is.
///
/// A composition root's whole job is to pick concrete implementations, so its
/// tests are about *which* it picked. Three claims matter here, and each is one
/// D3 §5 sentence made executable:
///
/// 1. **GitHub is the only backend.** Web has no local filesystem, so a
///    filesystem locator must not resolve — and must fail as an address this
///    build does not handle, not as a file that happens to be missing.
/// 2. **KDBX is not registered.** `package:kdbx` links under dart2js and then
///    throws on the first container it touches, in both directions, so a
///    browser build that offered it would offer a document it cannot open. The
///    actions refuse it in front of the dialog; the store refuses it behind.
/// 3. **The same content views as the desktop root.** The todo that asked for
///    this root said registering them is the point: a content view that does
///    not build for web is the finding a web build exists to produce.
///
/// What these deliberately do **not** do is reach the network. A root test that
/// needed a GitHub token would assert a property of the machine.
///
/// woneqrc5 adds the fourth claim, D3 §5's web sign-in: the status line's
/// "Sign in" raises the shell's token dialog, the answer lands in the session's
/// in-memory source and nowhere else, the line then names the signed-in host
/// and that a reload signs it out, and "Sign out" empties it again. Still no
/// network: what is driven is the dialog and the source it fills.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_web/main.dart';
import 'package:tom_webwork_web/src/github_actions.dart';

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
    'WONEPRPD143-W2: a failed opening leaves the §3.7 editor and logs why',
    (tester) async {
      await tester.pumpWidget(
        app(
          scriptEditor: (editor: null, unavailableReason: 'no summaries here'),
        ),
      );
      await tester.pump();
      final state = stateOf(tester);
      expect(state.scriptSourceEditor, isNull);
      final logged = (state.diagnostics as TomInMemoryDiagnostics).events.where(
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

  testWidgets('WONECODEPRPC6-2: no KDBX codec is registered, so an encrypted '
      'locator is refused rather than half-read [0917]', (tester) async {
    await tester.pumpWidget(app());
    await tester.pump();
    final state = stateOf(tester);

    expect(
      () => state.lifecycle.store.codecFor('github:o/r/doc.webwork.kdbx'),
      throwsA(isA<TomStorageException>()),
      reason:
          'package:kdbx links under dart2js but throws Uint64 on the '
          'first container it touches — a browser build must not offer it',
    );
    // The two plaintext bundle forms are the ones that work, and both do.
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
      WebworkSectionType.text,
      WebworkSectionType.todo,
      WebworkSectionType.kanban,
      WebworkSectionType.spreadsheet,
      WebworkSectionType.calendar,
    ]) {
      expect(
        registry.hasBuilderFor(type),
        isTrue,
        reason: '${type.name} must render in the browser build too',
      );
    }
  });

  testWidgets(
    'WONEQRC5-1: the root boots signed out with "Sign in" on the status '
    'line; the dialog driven puts the token in the session source and '
    'nowhere else, and the line says who is signed in and for how long '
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
            'the status line, the storage prompt and Settings share one '
            'keeper',
      );
      expect(signIn.keepsBeyondSession, isFalse);
      expect(signIn.signedIn, isNull);
      expect(find.byKey(const Key('tom-sign-in')), findsOneWidget);
      expect(find.byKey(const Key('tom-signed-in')), findsNothing);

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
      // nowhere: the keeper answers false, and the only settings posture this
      // root has is "not persisted".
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
        WebworkSettingsStorageState.notPersisted,
      );
      final github =
          state.lifecycle.store.storageFor('github:owner/repo/doc.webwork')
              as TomGitHubStorage;
      await github.authenticate(); // from the session source, without asking

      expect(find.byKey(const Key('tom-signed-in')), findsOneWidget);
      expect(find.text('octocat@github.com'), findsOneWidget);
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
    'WONEQRC5-2: "Sign out" empties the session source, the line reads '
    '"Sign in" again, and a github: locator needs a token again [1006]',
    (tester) async {
      final tokens = TomInMemoryTokenSource(const [
        TomToken(host: 'github.com', secret: 'ghp_held'),
      ]);
      await tester.pumpWidget(app(tokens: tokens));
      await tester.pump();
      final state = stateOf(tester);
      expect(find.byKey(const Key('tom-signed-in')), findsOneWidget);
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

  test('WONECODEPRPC6-4: the supported-format set is the plaintext pair, and '
      'says so in one place [0917]', () {
    // The actions and the store must agree about what this build carries. This
    // is the set the actions check before opening a dialog; WONECODEPRPC6-2
    // asserts the store's half, and a disagreement between them would show up
    // as a dialog that accepts a document the store then refuses.
    expect(webSupportedFormats, {
      WebworkDocumentFormat.folderBundle,
      WebworkDocumentFormat.zipBundle,
    });
    expect(webSupportedFormats.contains(WebworkDocumentFormat.kdbx), isFalse);
  });
}
