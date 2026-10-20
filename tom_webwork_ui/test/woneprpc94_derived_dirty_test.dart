/// woneprpc94 — the shell's dirty view is the document's own flag.
///
/// It used to be a set the workspace controller kept, with a public
/// `markDirty` that four unrelated surfaces remembered to call. D2 §8.2 says
/// there is **no other change-propagation channel**, and that was one: a
/// notification path maintained by convention, whose failure is silent and
/// asymmetric. A fifth mutating surface that forgot the call would lose the
/// user's work at close time with no warning, and nothing could catch it,
/// because "did not call a method" has no compile-time shape.
///
/// The test that matters here is the one with **no UI at all**. Every surface
/// that could forget the call is a widget, so a suite that only ever drives
/// widgets can be fully green while the property is false for the next writer
/// — a D32 script run, a D28 merge, a D35 agent tool. Mutating a document
/// nobody is looking at and asking the shell is the whole point.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000000201';
const idChild = '00000000-0000-4000-8000-000000000202';

WebworkAppState buildState() {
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
  );
}

WebworkDocument doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
    id: idRoot, headline: 'Root', type: WebworkSectionType.container),
  ]);
  d.createSection(
      id: idChild, type: WebworkSectionType.text, headline: 'Child');
  d.markClean();
  return d;
}

Widget host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

/// The tab strip's unsaved dot, matched on the widget the pane actually
/// builds rather than on a label — the marker is an icon, and a text matcher
/// for it would pass whatever the pane drew.
Finder unsavedMarkers() => find.byWidgetPredicate(
      (w) => w is Icon && w.icon == Icons.circle && w.size == 8,
    );

void main() {
  group('WONEPRPC94 the dirty view is derived', () {
    test('WONEPRPC94-1: a mutation with no UI involved shows as dirty [0922]',
        () {
      // No widget, no editor, no callback — the shape of a D32 script run, a
      // D28 merge or a D35 agent tool. Each of those is a writer that never
      // existed when the shell kept its own set, and none of them could have
      // been expected to call a method on a workspace controller.
      final state = buildState();
      addTearDown(state.dispose);

      final document = doc();
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: document));
      expect(state.workspace.isDirty('a.webwork'), isFalse);

      document.updateHeadline(idChild, 'Edited by nobody in particular');

      expect(state.workspace.isDirty('a.webwork'), isTrue);
      expect(state.workspace.hasDirtyDocuments, isTrue);
      expect(state.workspace.dirtyDocuments, {'a.webwork'});
    });

    test('WONEPRPC94-2: a write that changes nothing leaves it clean [0922]',
        () {
      // §2.3 decides this, and the projection inherits the decision for free.
      // A shell-kept set had to be told separately, and the surface doing the
      // telling did not always know.
      final state = buildState();
      addTearDown(state.dispose);

      final document = doc();
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: document));

      document.updateHeadline(idChild, 'Child');

      expect(state.workspace.isDirty('a.webwork'), isFalse,
          reason: 'rewriting a headline to itself is a keystroke, not an edit');
    });

    test('WONEPRPC94-3: cleaning the document cleans the view [0922]', () {
      // What a save does: the stores call `markClean` on the document, and the
      // projection has nothing of its own to retire.
      final state = buildState();
      addTearDown(state.dispose);

      final document = doc();
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: document));
      document.updateHeadline(idChild, 'Edited');
      expect(state.workspace.isDirty('a.webwork'), isTrue);

      document.markClean();

      expect(state.workspace.isDirty('a.webwork'), isFalse);
      expect(state.workspace.hasDirtyDocuments, isFalse);
    });

    test('WONEPRPC94-4: dirt is per document, and closing drops it [0922]', () {
      final state = buildState();
      addTearDown(state.dispose);

      final a = doc();
      final b = doc();
      state.workspace
          .openDocument(WebworkOpenDocument(locator: 'a.webwork', document: a));
      state.workspace
          .openDocument(WebworkOpenDocument(locator: 'b.webwork', document: b));

      a.updateHeadline(idChild, 'Only a');
      expect(state.workspace.dirtyDocuments, {'a.webwork'});

      // The close is the whole of the bookkeeping: the document leaves the open
      // set, so the projection stops reporting it. Its model is still dirty,
      // which is the right answer about the model and the wrong one about the
      // workspace.
      state.workspace.closeDocument('a.webwork');
      expect(a.dirty, isTrue);
      expect(state.workspace.hasDirtyDocuments, isFalse);
    });

    testWidgets('WONEPRPC94-6: a save clears the marker, not just the flag '
        '[0922]', (tester) async {
      // The state half of this ("isDirty goes false after a save") is already
      // covered, and covering only that is how the *notification* went
      // untested: the stores clear `WebworkDocument.dirty` inside the save
      // without emitting, because "was persisted" is not a §8.2 change to the
      // document. So the projection is correct the instant the save returns
      // and the screen still shows the dot until something notifies.
      //
      // Saved through the shell's own button rather than by calling the flow,
      // because the thing under test is the wiring.
      final dir = Directory.systemTemp.createTempSync('webwork_c94_save');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));

      final locator = '${dir.path}/saved.webwork';
      final open = await state.lifecycle.create(locator, doc());
      state.workspace.openDocument(open);
      open.document.updateHeadline(idChild, 'Edited');
      await tester.pumpAndSettle();
      expect(unsavedMarkers(), findsWidgets);

      await tester.tap(find.byKey(const Key('webwork-action-save')));
      await tester.pumpAndSettle();

      expect(state.workspace.isDirty(locator), isFalse);
      expect(unsavedMarkers(), findsNothing,
          reason: 'the save cleaned the document; without a notification the '
              'screen would keep showing the dot until something else '
              'happened to repaint');
    });

    testWidgets('WONEPRPC94-5: the tab shows it without the editor saying so '
        '[0922]', (tester) async {
      // End to end, because "the controller returns true" and "the user can
      // see it" are different claims, and the notification that joins them now
      // rides the §8.2 stream too.
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));

      final document = doc();
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: document));
      await tester.pumpAndSettle();
      expect(unsavedMarkers(), findsNothing,
          reason: 'a freshly opened document is not unsaved, or this test '
              'cannot tell the marker appearing from it always being there');

      document.updateContent(idRoot, {'blocks': <Object?>[]});
      await tester.pumpAndSettle();

      // The unsaved dot. Nothing told the shell; it read the document.
      //
      // Not a count: three surfaces render this marker from the same
      // projection — the tab strip, the Explorer row and the status line —
      // and pinning the number would make adding a fourth a failure. The
      // discrimination is done by the precondition above, which is the half
      // that can distinguish "appeared" from "was always there".
      expect(unsavedMarkers(), findsWidgets,
          reason: 'the open tab must show the unsaved marker after a mutation '
              'no widget reported');
      expect(state.workspace.isDirty('a.webwork'), isTrue);
    });
  });
}
