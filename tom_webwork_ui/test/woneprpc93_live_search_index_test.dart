/// woneprpc93 — the Search panel finds an edit without a close and reopen.
///
/// The D2 §5 index is specified as a **function of the §8.2 stream**, and seam
/// S4 forbids the coarse "document changed" event precisely so an index can
/// converge incrementally. The shell collected none of that: it indexed a
/// document when it opened, dropped the index when it closed, and in between
/// relied on every mutating surface calling a `reindexDocument` method by hand
/// — which rebuilt the whole document to absorb one keystroke, and was wrong
/// for every surface that did not call it.
///
/// This is the first consumer that proves the stream is worth having, so what
/// it pins is the lifecycle the three index follow-ups will copy: **follow on
/// bind, cancel on close, cancel on dispose, and never twice for one locator.**
///
/// The end-to-end test drives the real Search panel rather than asking the
/// index directly. An index that converged while the panel did not repaint is
/// indistinguishable, from the user's seat, from an index that did not
/// converge — and the repaint moved onto the same stream in the same change.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000000101';
const idChild = '00000000-0000-4000-8000-000000000102';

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
      id: idChild, type: WebworkSectionType.text, headline: 'Untouched');
  d.markClean();
  return d;
}

Widget host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

/// How many index entries the search holds for [locator].
int indexedUnder(WebworkAppState state, String locator) => state.search
    .query(const WebworkSearchQuery(type: WebworkSectionType.text))
    .where((e) => e.documentLocator == locator)
    .length;

void main() {
  group('WONEPRPC93 the search index follows the change stream', () {
    testWidgets(
        'WONEPRPC93-1: an edit is findable with no close and reopen [0922]',
        (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));

      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: doc()));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('webwork-activity-search')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('webwork-search-field')), 'Pumpernickel');
      await tester.pumpAndSettle();
      expect(find.text('Pumpernickel'), findsOneWidget,
          reason: 'only the query field should carry the word so far');

      // The edit, through the §2.3 mutation API and nothing else — no
      // re-index call, no close, no reopen.
      state.workspace.documents['a.webwork']!
          .updateHeadline(idChild, 'Pumpernickel');
      await tester.pumpAndSettle();

      // Twice: the field and the hit.
      expect(find.text('Pumpernickel'), findsNWidgets(2),
          reason: 'the Search panel must show the section that was just '
              'renamed. Before this it stayed invisible until the document '
              'was closed and reopened.');
    });

    testWidgets('WONEPRPC93-2: a deleted section stops being a hit [0922]',
        (tester) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));

      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: doc()));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-activity-search')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('webwork-search-field')), 'Untouched');
      await tester.pumpAndSettle();
      expect(find.text('Untouched'), findsNWidgets(2));

      state.workspace.documents['a.webwork']!.deleteSection(idChild);
      await tester.pumpAndSettle();

      // Convergence has two directions, and an index that only ever gains
      // entries would pass the test above while answering searches from text
      // the document no longer contains.
      expect(find.text('Untouched'), findsOneWidget);
    });

    test('WONEPRPC93-3: closing a document stops its convergence [0922]', () {
      final state = buildState();
      addTearDown(state.dispose);

      final document = doc();
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: document));
      expect(indexedUnder(state, 'a.webwork'), 1);

      state.workspace.closeDocument('a.webwork');
      expect(indexedUnder(state, 'a.webwork'), 0);

      // The document is still alive and still emitting; nothing must be
      // listening. A leaked subscription would re-index a closed document —
      // and, because the shell's repaint rides the same stream, would notify a
      // state nobody is showing.
      document.updateHeadline(idChild, 'After the close');
      expect(indexedUnder(state, 'a.webwork'), 0,
          reason: 'a closed document that keeps converging is a subscription '
              'nobody cancelled');
    });

    test('WONEPRPC93-4: a replaced model is followed instead of as well [0922]',
        () {
      // "Opened twice" is not the hazard: the bind is keyed on model identity
      // and returns early when it has not changed, so reopening the same
      // instance cannot follow it twice. The reachable case is a model
      // *replacement* — which is exactly what a §8.3 merge does, from a save
      // or a D28 sync cycle — and there the previous subscription has to be
      // cancelled or the superseded document keeps writing into the index of
      // the locator that moved on.
      final state = buildState();
      addTearDown(state.dispose);

      final first = doc();
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: first));
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: first));
      expect(indexedUnder(state, 'a.webwork'), 1);

      final merged = doc();
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: merged));
      expect(identical(state.workspace.documents['a.webwork'], merged), isTrue,
          reason: 'this test is about the replacement, so the replacement has '
              'to have happened');

      // The superseded model still emits. Nothing must be listening to it.
      first.createSection(
          id: '00000000-0000-4000-8000-000000000104',
          type: WebworkSectionType.text,
          headline: 'From the model nobody is editing');
      expect(indexedUnder(state, 'a.webwork'), 1,
          reason: 'a surviving subscription on the superseded model answers '
              'searches from text the converged document does not contain');

      // And the new one is followed.
      merged.updateHeadline(idChild, 'Converged');
      expect(
        state.search
            .query(const WebworkSearchQuery(text: 'Converged'))
            .map((e) => e.sectionId),
        [idChild],
      );
    });

    test('WONEPRPC93-5: disposing leaves no live subscription [0922]', () {
      final state = buildState();
      final document = doc();
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: document));

      final before = indexedUnder(state, 'a.webwork');
      expect(before, 1);

      state.dispose();

      // Two subscriptions, two observables, because they fail differently.
      // The repaint feed makes itself known — a `ChangeNotifier` throws when
      // notified after disposal — while the *index* feed would leak in
      // silence, so it is caught by the entry it would add.
      expect(
          () => document.createSection(
              id: '00000000-0000-4000-8000-000000000103',
              type: WebworkSectionType.text,
              headline: 'After disposal'),
          returnsNormally);
      expect(indexedUnder(state, 'a.webwork'), before,
          reason: 'the index kept converging after the state that owned its '
              'subscription was disposed');
    });
  });
}
