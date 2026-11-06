/// woneprpd118 — D4 §4.5 close & dirty handling, and §2.4 save-all.
///
/// Driven through the running shell: the tab's own close button, the icon
/// bar's save-all, and the platform's exit request. The branch a
/// straightforward implementation gets wrong is **cancel** — it has to leave
/// the tab open *and* the document exactly as it was — so it is asserted on
/// both halves.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'package:tom_core_storage/testing.dart';

const locatorA = 'mem:/vault/a.webwork';
const locatorB = 'mem:/vault/b.webwork';
const locatorC = 'mem:/vault/c.webwork';
const idRoot = 'd1180000-0000-4000-8000-000000000001';
const idChild = 'd1180000-0000-4000-8000-000000000002';

WebworkDocument _doc(String title) => WebworkDocument.of(rootId: idRoot, sections: [
  WebworkSection(
    id: idRoot,
    headline: title,
    type: WebworkSectionType.container,
    children: const [WebworkChild(ref: WebworkRef(sectionId: idChild))],
  ),
  WebworkSection(
    id: idChild,
    headline: 'Chapter',
    type: WebworkSectionType.text,
  ),
]);

/// A sync controller reporting [pending] undelivered commits, as the journal
/// would after an offline stretch.
class _PendingSync extends WebworkSyncController {
  _PendingSync(this.pending)
    : super(
        scheduler: TomSyncScheduler(),
        journal: TomMemoryCommitJournal(),
      );

  final int pending;

  @override
  WebworkAggregateSyncStatus get aggregate => WebworkAggregateSyncStatus(
    documentCount: 1,
    state: TomSyncState.dirty,
    dirtyDocuments: 0,
    conflictCount: 0,
    pendingCount: pending,
    offline: true,
    keyRequiredDocuments: 0,
    rateLimitKind: null,
    rateLimitedUntil: null,
    lastSyncedAt: null,
  );
}

/// A shell over an in-memory remote, with every document in [locators]
/// already stored once — so a save is an ordinary save.
Future<WebworkAppState> _state(
  List<String> locators, {
  WebworkSyncController? sync,
}) async {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final lifecycle = WebworkLifecycleController(
    keys: keys,
    backends: [TomMemoryStorage(TomMemoryRemote())],
    codecs: const [WebworkBundleDocumentCodec()],
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: lifecycle,
    keys: keys,
    sync: sync,
  );
  for (final locator in locators) {
    final open = WebworkOpenDocument(locator: locator, document: _doc(locator));
    await lifecycle.save(open);
    app.workspace.openDocument(open);
  }
  return app;
}

Widget _host(WebworkAppState state) => MaterialApp(
  home: WebworkAppScope(
    state: state,
    child: const Scaffold(body: SafeArea(child: WebworkShell())),
  ),
);

Future<void> _pump(WidgetTester tester, WebworkAppState state) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_host(state));
  await tester.pumpAndSettle();
}

int _tabsOn(WebworkAppState state, String locator) => state.workspace.panes
    .expand((p) => p.sectionTabs)
    .where((t) => t.documentLocator == locator)
    .length;

Finder get _dialog => find.text('Unsaved changes');

void main() {
  group('WONEPRPD118 closing a dirty tab', () {
    testWidgets(
      'WONEPRPD118-1: cancel leaves the tab open and the document untouched '
      '[0930]',
      (tester) async {
        final state = await tester.runAsync(() => _state([locatorA]));
        addTearDown(state!.dispose);
        await _pump(tester, state);
        final document = state.workspace.documents[locatorA]!;
        document.updateHeadline(idChild, 'Chapter, revised');
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.close).first);
        await tester.pumpAndSettle();
        expect(_dialog, findsOneWidget);
        expect(
          find.text('• Chapter, revised'),
          findsOneWidget,
          reason: 'the prompt lists the section with unsaved changes',
        );

        await tester.tap(find.byKey(const Key('webwork-dirty-cancel')));
        await tester.pumpAndSettle();

        expect(_dialog, findsNothing);
        expect(_tabsOn(state, locatorA), 1, reason: 'the tab stays open');
        expect(
          identical(state.workspace.documents[locatorA], document),
          isTrue,
          reason: 'the document stays open, the same model',
        );
        expect(document.dirty, isTrue, reason: 'nothing was saved');
        expect(
          document.sections[idChild]!.headline,
          'Chapter, revised',
          reason: 'nothing was discarded',
        );
      },
    );

    testWidgets('WONEPRPD118-2: discard closes the document [0930]', (
      tester,
    ) async {
      final state = await tester.runAsync(() => _state([locatorA]));
      addTearDown(state!.dispose);
      await _pump(tester, state);
      state.workspace.documents[locatorA]!.updateHeadline(idChild, 'Gone');
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-dirty-discard')));
      await tester.pumpAndSettle();

      expect(state.workspace.documents.containsKey(locatorA), isFalse);
      expect(_tabsOn(state, locatorA), 0);
    });

    testWidgets('WONEPRPD118-3: save stores the document, then closes the tab '
        '[0930]', (tester) async {
      final state = await tester.runAsync(() => _state([locatorA]));
      addTearDown(state!.dispose);
      await _pump(tester, state);
      final document = state.workspace.documents[locatorA]!;
      document.updateHeadline(idChild, 'Kept');
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('webwork-dirty-save')));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();

      expect(document.dirty, isFalse, reason: 'the save happened');
      expect(_tabsOn(state, locatorA), 0, reason: 'then the tab closed');
      expect(
        state.workspace.documents.containsKey(locatorA),
        isTrue,
        reason: 'a saved document stays open in the Explorer',
      );
    });

    testWidgets('WONEPRPD118-4: closing one of several tabs on a document asks '
        'nothing [0930]', (tester) async {
      final state = await tester.runAsync(() => _state([locatorA]));
      addTearDown(state!.dispose);
      state.workspace.openSection(locator: locatorA, sectionId: idChild);
      await _pump(tester, state);
      state.workspace.documents[locatorA]!.updateHeadline(idChild, 'Edited');
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pumpAndSettle();
      expect(
        _dialog,
        findsNothing,
        reason: 'another tab still shows the document; nothing is lost',
      );
      expect(_tabsOn(state, locatorA), 1);
    });

    testWidgets('WONEPRPD118-5: a clean tab closes without a prompt [0930]', (
      tester,
    ) async {
      final state = await tester.runAsync(() => _state([locatorA]));
      addTearDown(state!.dispose);
      await _pump(tester, state);
      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(_tabsOn(state, locatorA), 0);
    });
  });

  group('WONEPRPD118 closing a document from the Explorer', () {
    testWidgets('WONEPRPD118-11: "Close document" is guarded; cancel keeps it, '
        'discard closes it [0930]', (tester) async {
      final state = await tester.runAsync(() => _state([locatorA]));
      addTearDown(state!.dispose);
      await _pump(tester, state);
      state.workspace.documents[locatorA]!.updateHeadline(idChild, 'Draft');
      await tester.pumpAndSettle();

      Future<void> closeFromMenu() async {
        final row = find.descendant(
          of: find.byKey(const Key('webwork-explorer')),
          matching: find.text('Draft'),
        );
        await tester.tapAt(
          tester.getCenter(row.first),
          buttons: kSecondaryButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('webwork-tree-close-document')));
        await tester.pumpAndSettle();
      }

      await closeFromMenu();
      expect(_dialog, findsOneWidget);
      await tester.tap(find.byKey(const Key('webwork-dirty-cancel')));
      await tester.pumpAndSettle();
      expect(state.workspace.documents.containsKey(locatorA), isTrue);

      await closeFromMenu();
      await tester.tap(find.byKey(const Key('webwork-dirty-discard')));
      await tester.pumpAndSettle();
      expect(state.workspace.documents.containsKey(locatorA), isFalse);
    });
  });

  group('WONEPRPD118 save-all', () {
    testWidgets('WONEPRPD118-6: saves exactly the dirty documents [0930]', (
      tester,
    ) async {
      final state = await tester.runAsync(
        () => _state([locatorA, locatorB, locatorC]),
      );
      addTearDown(state!.dispose);
      await _pump(tester, state);
      final a = state.workspace.documents[locatorA]!;
      final b = state.workspace.documents[locatorB]!;
      final c = state.workspace.documents[locatorC]!;
      a.updateHeadline(idChild, 'A2');
      c.updateHeadline(idChild, 'C2');
      await tester.pumpAndSettle();
      final bSaves = b.saveCount;

      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('webwork-action-save-all')));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();

      expect(a.dirty, isFalse);
      expect(c.dirty, isFalse);
      expect(b.saveCount, bSaves, reason: 'a clean document is not saved');
      final button = tester.widget<IconButton>(
        find.byKey(const Key('webwork-action-save-all')),
      );
      expect(
        button.onPressed,
        isNull,
        reason: 'with nothing dirty, save-all is disabled',
      );
    });
  });

  group('WONEPRPD118 exiting', () {
    testWidgets(
      'WONEPRPD118-7: a dirty document holds the exit until answered, and '
      'cancel stays [0930]',
      (tester) async {
        final state = await tester.runAsync(() => _state([locatorA]));
        addTearDown(state!.dispose);
        await _pump(tester, state);
        state.workspace.documents[locatorA]!.updateHeadline(idChild, 'Unsaved');
        await tester.pumpAndSettle();

        final response = tester.binding.handleRequestAppExit();
        await tester.pumpAndSettle();
        expect(_dialog, findsOneWidget);
        await tester.tap(find.byKey(const Key('webwork-dirty-cancel')));
        await tester.pumpAndSettle();
        expect(await response, AppExitResponse.cancel);
        expect(state.workspace.documents[locatorA]!.dirty, isTrue);
      },
    );

    testWidgets(
      'WONEPRPD118-8: pending commits warn in their own dialog, and quitting '
      'anyway is allowed [0930]',
      (tester) async {
        final state = await tester.runAsync(
          () => _state([locatorA], sync: _PendingSync(3)),
        );
        addTearDown(state!.dispose);
        await _pump(tester, state);

        final response = tester.binding.handleRequestAppExit();
        await tester.pumpAndSettle();
        expect(
          _dialog,
          findsNothing,
          reason: 'nothing is unsaved; this is not the lose-work prompt',
        );
        expect(
          find.byKey(const Key('webwork-pending-on-exit')),
          findsOneWidget,
        );
        expect(find.textContaining('3 saved changes'), findsOneWidget);
        await tester.tap(find.byKey(const Key('webwork-pending-quit')));
        await tester.pumpAndSettle();
        expect(await response, AppExitResponse.exit);
      },
    );

    testWidgets('WONEPRPD118-9: "Stay" on the pending warning stays [0930]', (
      tester,
    ) async {
      final state = await tester.runAsync(
        () => _state([locatorA], sync: _PendingSync(1)),
      );
      addTearDown(state!.dispose);
      await _pump(tester, state);

      final response = tester.binding.handleRequestAppExit();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-pending-stay')));
      await tester.pumpAndSettle();
      expect(await response, AppExitResponse.cancel);
    });

    test(
      'WONEPRPD118-12: work at risk is unsaved OR undelivered [0930]',
      () async {
        final clean = await _state([locatorA]);
        addTearDown(clean.dispose);
        expect(webworkWorkAtRisk(clean), isFalse);
        clean.workspace.documents[locatorA]!.updateHeadline(idChild, 'x');
        expect(webworkWorkAtRisk(clean), isTrue, reason: 'an unsaved document');

        final pending = await _state([locatorA], sync: _PendingSync(2));
        addTearDown(pending.dispose);
        expect(
          webworkWorkAtRisk(pending),
          isTrue,
          reason: 'saved, but not yet delivered',
        );
      },
    );

    test(
      'WONEPRPD118-13: the reason names each kind of work at risk, and is null '
      'when none is (qim_none-2: what Tom Forge\'s quit shows for Webwork)',
      () async {
        final state = await _state([locatorA], sync: _PendingSync(2));
        addTearDown(state.dispose);
        expect(
          webworkWorkAtRiskReason(state),
          '2 saved changes are not yet sent to the remote.',
        );
        state.workspace.documents[locatorA]!.updateHeadline(idChild, 'x');
        expect(
          webworkWorkAtRiskReason(state),
          'One document has unsaved changes. 2 saved changes are not yet '
          'sent to the remote.',
        );

        final clean = await _state([locatorA]);
        addTearDown(clean.dispose);
        expect(webworkWorkAtRiskReason(clean), isNull);
      },
    );

    testWidgets('WONEPRPD118-10: nothing unsaved or pending exits at once '
        '[0930]', (tester) async {
      final state = await tester.runAsync(() => _state([locatorA]));
      addTearDown(state!.dispose);
      await _pump(tester, state);
      final response = tester.binding.handleRequestAppExit();
      await tester.pumpAndSettle();
      expect(await response, AppExitResponse.exit);
    });
  });
}
