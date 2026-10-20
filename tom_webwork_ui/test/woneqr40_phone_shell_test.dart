/// woneqr40 — the D4 §3 phone shell (W6–W9).
///
/// * 1 — §3.1: the drawer carries all six activity areas (plus the TOC tab),
///   so Settings and Categories are reachable on a phone; the compact strip
///   shows a dirty dot.
/// * 2 — §3.2 / W8: the cluster is hamburger / switch / create; hold-then-move
///   snaps it to a corner, a 2 s hold toggles row ↔ column, 3 s idle dims it
///   to 40 %, and corner and arrangement persist as device settings.
/// * 3 — W7: the details sheet carries key state, short id, conflicts with
///   "Resolve…", the saved time and the view toggle.
/// * 4 — W9: the shell's one document switcher, with dirty, lock and pending
///   badges and an "open another document…" row through the host.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _root = '00000000-0000-4000-8000-0000000000b1';
const _notes = '00000000-0000-4000-8000-0000000000b2';
const _other = '00000000-0000-4000-8000-0000000000c1';

const _kdbx = '/data/handbook.webwork.kdbx';
const _plain = 'mem:/data/notes.webwork';

const _phone = Size(360, 800);

WebworkDocument _handbook() => WebworkDocument.of(
  rootId: _root,
  sections: [
    WebworkSection(
      id: _root,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: [WebworkChild(ref: const WebworkRef(sectionId: _notes))],
    ),
    WebworkSection(
      id: _notes,
      headline: 'Overview',
      type: WebworkSectionType.text,
      content: {'text': 'Body.'},
    ),
  ],
);

WebworkDocument _notesDocument() => WebworkDocument.of(
  rootId: _other,
  sections: [
    WebworkSection(
      id: _other,
      headline: 'Notes',
      type: WebworkSectionType.text,
      content: {'text': 'Other.'},
    ),
  ],
);

/// A sync controller that reports [pending] queued changes for [_plain] and
/// nothing for anything else — the W9 ⚠ badge's input, without an engine.
class _PendingSync extends WebworkSyncController {
  final int pending;

  _PendingSync(this.pending)
    : super(
        scheduler: TomSyncScheduler(),
        journal: TomMemoryCommitJournal(),
      );

  @override
  TomSyncStatus? statusFor(String locator) => locator != _plain
      ? super.statusFor(locator)
      : TomSyncStatus(
          locator: locator,
          state: TomSyncState.dirty,
          pendingCount: pending,
          conflicts: const [],
          offline: true,
          lastSyncedAt: null,
          lastError: null,
        );
}

class _Actions implements WebworkShellActions {
  int opens = 0;
  int creates = 0;

  @override
  Future<void> newDocument(BuildContext context) async => creates++;

  @override
  Future<void> openDocument(BuildContext context) async => opens++;

  @override
  Future<void> saveDocumentAs(BuildContext context, {String? locator}) async {}

  @override
  Future<void> importICalendar(BuildContext context) async {}

  @override
  Future<void> exportICalendar(BuildContext context) async {}

  @override
  Future<void> printSection(BuildContext context, {String? sectionId}) async {}

  @override
  Future<void> copyWithFormatting(
    BuildContext context, {
    String? sectionId,
  }) async {}
}

WebworkAppState _state({WebworkShellActions? actions, int pending = 0}) {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: [MemoryStorage(MemoryRemote())],
      codecs: const [WebworkBundleDocumentCodec()],
    ),
    keys: keys,
    actions: actions,
    sync: _PendingSync(pending),
  );
}

Widget _host(WebworkAppState state) => MaterialApp(
  home: WebworkAppScope(
    state: state,
    child: const Scaffold(body: SafeArea(child: WebworkShell())),
  ),
);

/// Pumps the phone shell with the handbook open on its Overview section.
Future<(WebworkAppState, WebworkDocument)> _phoneShell(
  WidgetTester tester, {
  WebworkShellActions? actions,
  int pending = 0,
  bool second = false,
}) async {
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  expect(WebworkShell.layoutFor(_phone), WebworkLayoutMode.phone);
  final state = _state(actions: actions, pending: pending);
  addTearDown(state.dispose);
  final handbook = _handbook();
  await tester.pumpWidget(_host(state));
  state.workspace.openDocument(
    WebworkOpenDocument(locator: _kdbx, document: handbook),
  );
  if (second) {
    state.workspace.openDocument(
      WebworkOpenDocument(locator: _plain, document: _notesDocument()),
    );
  }
  state.workspace.openSection(locator: _kdbx, sectionId: _notes);
  await tester.pump();
  expect(find.byType(WebworkPhoneShell), findsOneWidget);
  return (state, handbook);
}

Finder _key(String key) => find.byKey(Key(key));

double _opacity(WidgetTester tester) =>
    tester.widget<AnimatedOpacity>(_key('webwork-overlay-cluster')).opacity;

void main() {
  group('WONEQR40-1 §3.1 the drawer and the compact strip', () {
    testWidgets('WONEQR40-1a: the drawer carries every activity area — '
        'Categories and Settings included', (tester) async {
      await _phoneShell(tester);

      await tester.tap(_key('webwork-overlay-menu'));
      await tester.pumpAndSettle();
      expect(find.byType(Drawer), findsOneWidget);

      for (final id in [
        'explorer',
        'search',
        'toc',
        'categories',
        'boards',
        'collaboration',
        'settings',
      ]) {
        expect(_key('webwork-drawer-tab-$id'), findsOneWidget, reason: id);
      }

      await tester.tap(_key('webwork-drawer-tab-categories'));
      await tester.pumpAndSettle();
      expect(find.byType(WebworkCategoriesPanel), findsOneWidget);

      await tester.ensureVisible(_key('webwork-drawer-tab-settings'));
      await tester.pumpAndSettle();
      await tester.tap(_key('webwork-drawer-tab-settings'));
      await tester.pumpAndSettle();
      // D4 §5: the drawer holds the Settings page's contents; choosing one
      // opens the page full screen and closes the drawer.
      expect(find.byType(WebworkSettingsContents), findsOneWidget);
      await tester.tap(_key('webwork-settings-contents-identity'));
      await tester.pumpAndSettle();
      expect(find.byType(Drawer), findsNothing);
      expect(find.byType(WebworkSettingsPanel), findsOneWidget);

      // Full screen leaves no scrim, so the drawer closes from its own button.
      await tester.tap(_key('webwork-overlay-menu'));
      await tester.pumpAndSettle();
      await tester.tap(_key('webwork-drawer-close'));
      await tester.pumpAndSettle();
      expect(find.byType(Drawer), findsNothing);
    });

    testWidgets('WONEQR40-1b: the compact strip shows a dirty dot exactly '
        'while the document has unsaved work', (tester) async {
      final (_, handbook) = await _phoneShell(tester);
      expect(_key('webwork-compact-dirty'), findsNothing);

      handbook.updateHeadline(_notes, 'Overview, edited');
      await tester.pump();
      expect(_key('webwork-compact-dirty'), findsOneWidget);
      expect(find.text('Overview, edited'), findsWidgets);
    });

    testWidgets('WONEQR40-1c: the reduced row carries no hamburger of its '
        'own — the cluster is the drawer\'s way in (W6)', (tester) async {
      await _phoneShell(tester);
      expect(find.byIcon(Icons.menu), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(WebworkOverlayCluster),
          matching: find.byIcon(Icons.menu),
        ),
        findsOneWidget,
      );
    });
  });

  group('WONEQR40-2 §3.2 / W8 the overlay cluster', () {
    testWidgets('WONEQR40-2a: hamburger, switch and create, lower right, a '
        'column; a tap activates the button', (tester) async {
      final actions = _Actions();
      final (state, _) = await _phoneShell(tester, actions: actions);

      final menu = tester.getCenter(_key('webwork-overlay-menu'));
      final switcher = tester.getCenter(_key('webwork-overlay-switch'));
      final create = tester.getCenter(_key('webwork-overlay-new'));
      expect(menu.dx, switcher.dx);
      expect(switcher.dx, create.dx);
      expect(menu.dy, lessThan(switcher.dy));
      expect(switcher.dy, lessThan(create.dy));
      expect(create.dx, greaterThan(_phone.width / 2));
      expect(create.dy, greaterThan(_phone.height / 2));
      expect(_key('webwork-overlay-save'), findsNothing);
      expect(state.workspace.overlayCorner, WebworkOverlayCorner.bottomRight);
      expect(
        state.workspace.overlayArrangement,
        WebworkOverlayArrangement.column,
      );

      await tester.tap(_key('webwork-overlay-new'));
      await tester.pump();
      expect(actions.creates, 1);
    });

    testWidgets('WONEQR40-2b: hold, then move, carries the cluster and snaps '
        'it to the nearest corner on release — without activating the button '
        'it started on', (tester) async {
      final actions = _Actions();
      final (state, _) = await _phoneShell(tester, actions: actions);

      final start = tester.getCenter(_key('webwork-overlay-new'));
      final gesture = await tester.startGesture(start);
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      // Carried part of the way: the cluster follows the finger.
      await gesture.moveTo(const Offset(200, 300));
      await tester.pump();
      final carried = tester.getCenter(_key('webwork-overlay-new'));
      expect(carried.dx, closeTo(200, 1));
      expect(carried.dy, closeTo(300, 1));

      await gesture.moveTo(const Offset(60, 120));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(state.workspace.overlayCorner, WebworkOverlayCorner.topLeft);
      final menu = tester.getTopLeft(_key('webwork-overlay-menu'));
      expect(menu.dx, lessThan(_phone.width / 4));
      expect(menu.dy, lessThan(_phone.height / 4));
      expect(actions.creates, 0, reason: 'a drag is not a tap');
      // Moving on hold cancels the 2 s toggle.
      expect(
        state.workspace.overlayArrangement,
        WebworkOverlayArrangement.column,
      );
    });

    testWidgets('WONEQR40-2c: a hold past 2 s without moving toggles row ↔ '
        'column; a shorter hold does not', (tester) async {
      final actions = _Actions();
      final (state, _) = await _phoneShell(tester, actions: actions);

      Future<void> hold(Duration duration) async {
        final gesture = await tester.startGesture(
          tester.getCenter(_key('webwork-overlay-switch')),
        );
        await tester.pump(kLongPressTimeout);
        await tester.pump(duration - kLongPressTimeout);
        await gesture.up();
        await tester.pumpAndSettle();
      }

      await hold(const Duration(milliseconds: 1500));
      expect(
        state.workspace.overlayArrangement,
        WebworkOverlayArrangement.column,
        reason: 'held for less than 2 s',
      );

      await hold(const Duration(milliseconds: 2100));
      expect(state.workspace.overlayArrangement, WebworkOverlayArrangement.row);
      final menu = tester.getCenter(_key('webwork-overlay-menu'));
      final create = tester.getCenter(_key('webwork-overlay-new'));
      expect(menu.dy, create.dy, reason: 'a row');
      expect(menu.dx, lessThan(create.dx));
      expect(state.workspace.overlayCorner, WebworkOverlayCorner.bottomRight);

      await hold(const Duration(milliseconds: 2100));
      expect(
        state.workspace.overlayArrangement,
        WebworkOverlayArrangement.column,
      );
      expect(actions.opens + actions.creates, 0, reason: 'holds are not taps');
    });

    testWidgets('WONEQR40-2d: three idle seconds dim the cluster to 40 %; a '
        'touch restores it and still activates', (tester) async {
      final actions = _Actions();
      await _phoneShell(tester, actions: actions);
      expect(_opacity(tester), 1);

      await tester.pump(const Duration(milliseconds: 2900));
      expect(_opacity(tester), 1, reason: 'not yet three seconds');

      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(_opacity(tester), WebworkOverlayCluster.dimmedOpacity);
      expect(WebworkOverlayCluster.dimmedOpacity, 0.4);

      await tester.tap(_key('webwork-overlay-new'));
      await tester.pump();
      expect(_opacity(tester), 1);
      expect(actions.creates, 1);

      // And the idle clock starts again from that touch.
      await tester.pump(WebworkOverlayCluster.idleDim);
      await tester.pumpAndSettle();
      expect(_opacity(tester), WebworkOverlayCluster.dimmedOpacity);
    });

    testWidgets('WONEQR40-2e: corner and arrangement are written as device '
        'settings and restored from them', (tester) async {
      final (state, _) = await _phoneShell(tester);
      final written = <WebworkWorkspaceLayout>[];
      state.layoutPersistence
        ..write = (layout) async {
          written.add(layout);
          return true;
        }
        ..arm();

      state.workspace
        ..setOverlayCorner(WebworkOverlayCorner.topRight)
        ..setOverlayArrangement(WebworkOverlayArrangement.row);
      await state.layoutPersistence.flush();
      expect(written.last.overlayCorner, WebworkOverlayCorner.topRight);
      expect(written.last.overlayArrangement, WebworkOverlayArrangement.row);

      // The composition root writes the enum names to the two device keys and
      // reads them back through `named`; a value naming nothing states nothing.
      expect(WebworkDeviceKeys.overlayClusterCorners, {
        for (final c in WebworkOverlayCorner.values) c.name,
      });
      expect(WebworkDeviceKeys.overlayClusterArrangements, {
        for (final a in WebworkOverlayArrangement.values) a.name,
      });
      expect(WebworkOverlayCorner.named('middle'), isNull);

      final fresh = WebworkWorkspaceController();
      addTearDown(fresh.dispose);
      fresh.restoreLayout(
        const [],
        WebworkWorkspaceLayout.decode(
          null,
          overlayCorner: WebworkOverlayCorner.named('topRight'),
          overlayArrangement: WebworkOverlayArrangement.named('row'),
        ),
      );
      expect(fresh.overlayCorner, WebworkOverlayCorner.topRight);
      expect(fresh.overlayArrangement, WebworkOverlayArrangement.row);
      expect(
        fresh.layout.sameAs(WebworkWorkspaceController().layout),
        isFalse,
        reason: 'a moved cluster is a layout change worth writing',
      );
    });
  });

  group('WONEQR40-3 W7 the details sheet', () {
    Future<void> openSheet(WidgetTester tester) async {
      await tester.tap(_key('webwork-compact-details'));
      await tester.pumpAndSettle();
    }

    testWidgets('WONEQR40-3a: key state, short id, saved time with the '
        'modified dot, and a view toggle that switches the tab', (
      tester,
    ) async {
      final (state, handbook) = await _phoneShell(tester);
      handbook.updateHeadline(_notes, 'Overview, edited');
      final open = state.workspace.handleFor(_kdbx)!;
      await tester.pump();

      await openSheet(tester);
      expect(
        find.descendant(
          of: _key('webwork-details-key'),
          matching: find.textContaining('Locked'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _key('webwork-details-section'),
          matching: find.textContaining(webworkStatusShortId(_notes)),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _key('webwork-details-document'),
          matching: find.text('handbook (kdbx)'),
        ),
        findsOneWidget,
      );
      expect(open.savedAt, isNull);
      expect(
        find.descendant(
          of: _key('webwork-details-saved'),
          matching: find.text('Not saved since it was opened'),
        ),
        findsOneWidget,
      );
      expect(_key('webwork-details-modified'), findsOneWidget);
      expect(
        find.descendant(
          of: _key('webwork-details-conflicts'),
          matching: find.text('None'),
        ),
        findsOneWidget,
      );
      expect(_key('webwork-details-resolve'), findsNothing);

      // Rendered ⇄ source only: a phone has no split (§1.3).
      expect(_key('webwork-details-view-split'), findsNothing);
      await tester.tap(_key('webwork-details-view-source'));
      await tester.pumpAndSettle();
      expect(state.workspace.activeTab!.viewMode, WebworkViewMode.source);
    });

    testWidgets('WONEQR40-3b: the saved time is the last save\'s clock time', (
      tester,
    ) async {
      final (state, _) = await _phoneShell(tester);
      final saved = DateTime(2026, 10, 3, 12, 41);
      state.workspace.handleFor(_kdbx)!.savedAt = saved;
      state.workspace.documentSaved(_kdbx);
      await tester.pump();

      await openSheet(tester);
      expect(
        find.descendant(
          of: _key('webwork-details-saved'),
          matching: find.text('12:41'),
        ),
        findsOneWidget,
      );
      expect(_key('webwork-details-modified'), findsNothing);
    });

    testWidgets('WONEQR40-3c: a conflicted document shows its count and '
        '"Resolve…" opens the merge view over the shell', (tester) async {
      final (state, _) = await _phoneShell(tester);
      WebworkSection side(String body) => WebworkSection(
        id: _notes,
        headline: 'Overview',
        type: WebworkSectionType.text,
        content: {'text': body},
      );
      state.sync.recordConflicts(_kdbx, [
        TomMergeConflict<WebworkSection>(
          key: _notes,
          base: side('Body.'),
          ours: side('Ours.'),
          theirs: side('Theirs.'),
          chosen: side('Theirs.'),
        ),
      ]);
      await tester.pump();

      await openSheet(tester);
      expect(
        find.descendant(
          of: _key('webwork-details-conflicts'),
          matching: find.text('1'),
        ),
        findsOneWidget,
      );
      await tester.tap(_key('webwork-details-resolve'));
      await tester.pumpAndSettle();
      expect(find.byType(WebworkMergeView), findsOneWidget);
      expect(
        _key('webwork-details-conflicts'),
        findsNothing,
        reason: 'the sheet closed before the merge view opened',
      );
    });
  });

  group('WONEQR40-4 W9 the document switcher', () {
    testWidgets('WONEQR40-4a: every open document, with its dirty dot, lock '
        'and pending badges; choosing one brings it forward', (tester) async {
      final (state, handbook) = await _phoneShell(
        tester,
        pending: 3,
        second: true,
      );
      handbook.updateHeadline(_notes, 'Overview, edited');
      await tester.pump();

      await tester.tap(_key('webwork-overlay-switch'));
      await tester.pumpAndSettle();

      expect(_key('webwork-switcher-row-$_kdbx'), findsOneWidget);
      expect(_key('webwork-switcher-row-$_plain'), findsOneWidget);
      expect(find.text('handbook.webwork.kdbx'), findsOneWidget);
      expect(find.text('notes.webwork'), findsOneWidget);

      expect(_key('webwork-switcher-dirty-$_kdbx'), findsOneWidget);
      expect(_key('webwork-switcher-dirty-$_plain'), findsNothing);
      expect(_key('webwork-switcher-locked-$_kdbx'), findsOneWidget);
      expect(_key('webwork-switcher-locked-$_plain'), findsNothing);
      expect(_key('webwork-switcher-pending-$_plain'), findsOneWidget);
      expect(_key('webwork-switcher-pending-$_kdbx'), findsNothing);
      expect(
        tester.widget<ListTile>(_key('webwork-switcher-row-$_kdbx')).selected,
        isTrue,
        reason: 'the active document is marked',
      );

      final tabs = state.workspace.activePane.tabs.length;
      await tester.tap(_key('webwork-switcher-row-$_plain'));
      await tester.pumpAndSettle();
      expect(state.workspace.activeTab!.documentLocator, _plain);
      expect(state.workspace.activeTab!.sectionId, _other);

      // Back to the handbook: its most recent tab comes forward (Overview,
      // not the root tab opening it made), and no tab is added either way.
      await tester.tap(_key('webwork-overlay-switch'));
      await tester.pumpAndSettle();
      await tester.tap(_key('webwork-switcher-row-$_kdbx'));
      await tester.pumpAndSettle();
      expect(state.workspace.activeTab!.sectionId, _notes);
      expect(state.workspace.activePane.tabs, hasLength(tabs));
    });

    testWidgets('WONEQR40-4b: "open another document…" goes through the '
        'host\'s open flow, and is disabled with no host', (tester) async {
      final actions = _Actions();
      await _phoneShell(tester, actions: actions);

      await tester.tap(_key('webwork-overlay-switch'));
      await tester.pumpAndSettle();
      await tester.tap(_key('webwork-switcher-open'));
      await tester.pumpAndSettle();
      expect(actions.opens, 1);
      expect(_key('webwork-switcher'), findsNothing);
    });

    testWidgets('WONEQR40-4c: with no host the switcher still switches, and '
        'its open row is disabled', (tester) async {
      await _phoneShell(tester);

      await tester.tap(_key('webwork-overlay-switch'));
      await tester.pumpAndSettle();
      expect(_key('webwork-switcher'), findsOneWidget);
      expect(
        tester.widget<ListTile>(_key('webwork-switcher-open')).enabled,
        isFalse,
      );
    });
  });
}
