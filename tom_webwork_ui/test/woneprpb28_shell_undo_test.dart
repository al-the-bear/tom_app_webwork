/// woneprpb28 — the D2 §7 undo history as the shell surfaces it.
///
/// The core suite (`woneprpb28_undo_stack_test.dart`) proves the stack itself.
/// What this file proves is the three things the shell adds on top, none of
/// which the core stack can be responsible for:
///
/// * a history **per open document**, so Ctrl-Z in one tab cannot undo an edit
///   in another;
/// * the §8.1 re-dirty mirrored into the workspace's own dirty set, which is
///   still maintained by hand;
/// * a history **dropped when the model is replaced** — that is what a §8.3
///   merge does, and inverses captured against the superseded model may name
///   sections the converged one does not have.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';

WebworkAppState buildState() {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: InMemoryWebworkKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [LocalFileSystemStorage()],
    ),
    keys: keys,
  );
}

WebworkDocument doc() {
  final d = WebworkDocument(rootId: idRoot);
  d.adoptSection(WebworkSection(
      id: idRoot, headline: 'Root', type: WebworkSectionType.container));
  d.markClean();
  return d;
}

WebworkOpenDocument opened(String locator, [WebworkDocument? document]) =>
    WebworkOpenDocument(locator: locator, document: document ?? doc());

Widget host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

/// The enablement of an icon-bar button, by key.
bool enabled(WidgetTester tester, String key) =>
    tester.widget<IconButton>(find.byKey(Key(key))).onPressed != null;

void main() {
  group('WONEPRPB28 shell — one history per document', () {
    test('WONEPRPB28-16: each open document gets its own stack [0810]', () {
      final state = buildState();
      addTearDown(state.dispose);

      state.workspace.openDocument(opened('a.webwork'));
      state.workspace.openDocument(opened('b.webwork'));

      final a = state.undoFor('a.webwork');
      final b = state.undoFor('b.webwork');
      expect(a, isNotNull);
      expect(b, isNotNull);
      expect(a, isNot(same(b)));

      state.workspace.documents['a.webwork']!.updateHeadline(idRoot, 'Edited');
      expect(a!.canUndo, isTrue);
      expect(b!.canUndo, isFalse,
          reason: 'an undo that crossed documents would not be an undo but a '
              'surprise');
    });

    test('WONEPRPB28-17: closing a document drops its history [0810]', () {
      final state = buildState();
      addTearDown(state.dispose);

      state.workspace.openDocument(opened('a.webwork'));
      expect(state.undoFor('a.webwork'), isNotNull);

      state.workspace.closeDocument('a.webwork');
      expect(state.undoFor('a.webwork'), isNull);
    });

    test('WONEPRPB28-18: replacing the model rebinds the history [0810]', () {
      // What a §8.3 merge does: the handle keeps its locator and gets a
      // converged document. A history that survived would hold inverses
      // against a model nobody is editing any more.
      final state = buildState();
      addTearDown(state.dispose);

      state.workspace.openDocument(opened('a.webwork'));
      state.workspace.documents['a.webwork']!.updateHeadline(idRoot, 'Edited');
      final before = state.undoFor('a.webwork');
      expect(before!.canUndo, isTrue);

      final merged = doc();
      state.workspace.openDocument(opened('a.webwork', merged));

      final after = state.undoFor('a.webwork');
      expect(after, isNot(same(before)));
      expect(after!.document, same(merged));
      expect(after.canUndo, isFalse,
          reason: 'an empty history after a merge is truthful; a stale one is '
              'a crash waiting for a keypress');
    });
  });

  group('WONEPRPB28 shell — undo re-dirties and re-indexes', () {
    test('WONEPRPB28-19: undoing past a save re-dirties the tab [0810]',
        () async {
      final state = buildState();
      addTearDown(state.dispose);

      state.workspace.openDocument(opened('a.webwork'));
      final document = state.workspace.documents['a.webwork']!;
      document.updateHeadline(idRoot, 'Edited');
      state.workspace.markClean('a.webwork');
      document.markClean();
      expect(state.workspace.isDirty('a.webwork'), isFalse);

      await state.undo('a.webwork');

      expect(document.root.headline, 'Root');
      expect(state.workspace.isDirty('a.webwork'), isTrue,
          reason: '§8.1: undoing past a save makes the document unsaved again');
    });

    test('WONEPRPB28-20: undo on an unknown locator is a no-op [0810]',
        () async {
      final state = buildState();
      addTearDown(state.dispose);
      await state.undo('nothing-open.webwork');
      await state.redo('nothing-open.webwork');
    });
  });

  group('WONEPRPB28 shell — the icon-bar buttons', () {
    testWidgets('WONEPRPB28-21: disabled with an empty history [0810]',
        (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));

      state.workspace.openDocument(opened('a.webwork'));
      await tester.pump();

      expect(enabled(tester, 'webwork-action-undo'), isFalse);
      expect(enabled(tester, 'webwork-action-redo'), isFalse);
    });

    testWidgets('WONEPRPB28-22: an edit enables undo, undoing enables redo '
        '[0810]', (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));

      state.workspace.openDocument(opened('a.webwork'));
      state.workspace.documents['a.webwork']!.updateHeadline(idRoot, 'Edited');
      // The document's change stream does not drive the shell; the editor that
      // made the edit reports it. Mirror that here.
      state.reindexDocument('a.webwork');
      await tester.pump();

      expect(enabled(tester, 'webwork-action-undo'), isTrue);
      expect(enabled(tester, 'webwork-action-redo'), isFalse);

      await tester.tap(find.byKey(const Key('webwork-action-undo')));
      await tester.pumpAndSettle();

      expect(state.workspace.documents['a.webwork']!.root.headline, 'Root');
      expect(enabled(tester, 'webwork-action-undo'), isFalse);
      expect(enabled(tester, 'webwork-action-redo'), isTrue);

      await tester.tap(find.byKey(const Key('webwork-action-redo')));
      await tester.pumpAndSettle();

      expect(state.workspace.documents['a.webwork']!.root.headline, 'Edited');
      expect(enabled(tester, 'webwork-action-undo'), isTrue);
      expect(enabled(tester, 'webwork-action-redo'), isFalse);
    });

    testWidgets('WONEPRPB28-23: the keyboard reaches the same history [0810]',
        (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));

      state.workspace.openDocument(opened('a.webwork'));
      final document = state.workspace.documents['a.webwork']!;
      document.updateHeadline(idRoot, 'Edited');
      state.reindexDocument('a.webwork');
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.pumpAndSettle();
      expect(document.root.headline, 'Root');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      await tester.pumpAndSettle();
      expect(document.root.headline, 'Edited',
          reason: 'Ctrl-Shift-Z is the redo spelling on the platforms that do '
              'not use Ctrl-Y');
    });
  });
}
