/// woneqr39 items 3 and 4, and three leftovers of the earlier items — the D4
/// §2.1 Categories area and side panel, the §2.2 panes, and W3's chip editing.
///
/// Ids: B1–B10 here; B11 is core's device-key round trip.
///
/// What these pin:
///
/// - the Categories area lists the open documents' **effective** category
///   tree, ancestors included, each with the sections it holds; its filter
///   narrows the Explorer and the Search area alike (B1, B2);
/// - the side panel's separator drags, within bounds (B3);
/// - an Explorer node dragged onto a pane opens there, onto a pane's edge in a
///   new pane, and the tree's own reorder still takes what it took (B4);
/// - a tab dropped on an edge splits, and at four panes the edge refuses so
///   the drop lands in the pane (B5);
/// - pane separators drag, and never squeeze a pane below its floor (B6);
/// - one section in two panes is one model: an edit made in one pane repaints
///   the other (B7);
/// - the arrangement is written to device settings and restored on start
///   through the lifecycle, skipping — with a notice and without a prompt — a
///   document that cannot be opened unasked (B8);
/// - W3's `×` and `+add` edit the section's categories, one undo entry each
///   (B9);
/// - a location forgotten in the picker leaves the Explorer at once (B10).
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_core_storage/testing.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const a0 = '39b00000-0000-4000-9000-0000000000a0';
const a1 = '39b00000-0000-4000-9000-0000000000a1';
const a2 = '39b00000-0000-4000-9000-0000000000a2';
const a3 = '39b00000-0000-4000-9000-0000000000a3';
const a4 = '39b00000-0000-4000-9000-0000000000a4';
const a5 = '39b00000-0000-4000-9000-0000000000a5';
const b0 = '39b00000-0000-4000-9000-0000000000b0';
const b1 = '39b00000-0000-4000-9000-0000000000b1';
const k0 = '39b00000-0000-4000-9000-0000000000c0';

const locA = 'mem:/w/a/handbook.webwork';
const locB = 'mem:/w/a/notes.webwork';
const locK = 'mem:/w/a/vault.webwork.kdbx';
const locGone = 'mem:/w/a/gone.webwork';
const deviceFile = 'mem:/device/device.webwork.yaml';
const passphrase = 'correct horse';

Map<String, Object?> body(String text) => {
      'blocks': [
        {
          'id': 'blk-1',
          'type': 'paragraph',
          'data': {
            'delta': [
              {'insert': text},
            ],
          },
        },
      ],
    };

/// Handbook ▸ Intro, Guide [guide] (▸ Pricing [docs/api], Terms [docs],
/// Figure — inheriting `guide`), Appendix.
WebworkDocument handbook() => WebworkDocument.of(rootId: a0, sections: [
      WebworkSection(
        id: a0,
        headline: 'Handbook',
        type: WebworkSectionType.container,
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: a1)),
          WebworkChild(ref: WebworkRef(sectionId: a2)),
          WebworkChild(ref: WebworkRef(sectionId: a5)),
        ],
      ),
      WebworkSection(
        id: a1,
        headline: 'Intro',
        type: WebworkSectionType.text,
        content: body('Welcome.'),
      ),
      WebworkSection(
        id: a2,
        headline: 'Guide',
        type: WebworkSectionType.container,
        categories: const ['guide'],
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: a3)),
          WebworkChild(ref: WebworkRef(sectionId: a4)),
        ],
      ),
      WebworkSection(
        id: a3,
        headline: 'Pricing',
        type: WebworkSectionType.text,
        categories: const ['docs/api'],
        content: body('Prices.'),
      ),
      WebworkSection(
        id: a4,
        headline: 'Terms',
        type: WebworkSectionType.text,
        // Modify mode: keeps `guide`, adds `docs`.
        categories: const ['+docs'],
        content: body('Thirty days.'),
      ),
      WebworkSection(
        id: a5,
        headline: 'Appendix',
        type: WebworkSectionType.text,
        content: body('Tables.'),
      ),
    ]);

WebworkDocument notes() => WebworkDocument.of(rootId: b0, sections: [
      WebworkSection(
        id: b0,
        headline: 'Notes',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef(sectionId: b1))],
      ),
      WebworkSection(
        id: b1,
        headline: 'Ideas',
        type: WebworkSectionType.text,
        categories: const ['work'],
        content: body('Draft.'),
      ),
    ]);

WebworkDocument vault() => WebworkDocument.of(rootId: k0, sections: [
      WebworkSection(
        id: k0,
        headline: 'Vault',
        type: WebworkSectionType.container,
      ),
    ]);

/// A device: its key controller over the KDBX provider and its lifecycle over
/// one in-memory remote, as a desktop root wires them.
class _Device {
  final TomMemoryRemote remote;
  late final provider = TomKdbxKeyProvider();
  late final keys =
      WebworkKeyController(provider: provider, store: TomInMemoryKeyStore());
  late final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: [TomMemoryStorage(remote)],
      codecs: [
        const WebworkBundleDocumentCodec(),
        WebworkKdbxDocumentCodec(keys: provider),
      ],
    ),
    keys: keys,
  );

  _Device([TomMemoryRemote? remote]) : remote = remote ?? TomMemoryRemote();

  void open(String locator, WebworkDocument document) => app.workspace
      .openDocument(WebworkOpenDocument(locator: locator, document: document));

  WebworkDocument get a => app.workspace.documents[locA]!;
}

class _Host implements WebworkShellActions, WebworkLocationBrowser {
  final List<TomStorageLocation> locations = [
    const TomStorageLocation(displayName: 'Team', locator: 'mem:/w/a'),
    const TomStorageLocation(displayName: 'Old', locator: 'mem:/w/old'),
  ];

  @override
  List<TomStorageLocation> get registeredLocations =>
      List.of(locations);

  @override
  Future<void> openFrom(BuildContext context, String locator) async {}

  /// Drops the location from the registry, as a D3 §6 forget does.
  @override
  Future<bool> forgetLocation(BuildContext context, String locator) async {
    locations.removeWhere((l) => l.locator == locator);
    return true;
  }

  @override
  Future<bool> registerLocation(TomStorageLocation location) async {
    locations
      ..removeWhere((l) => l.locator == location.locator)
      ..add(location);
    return true;
  }

  /// The host's open: its location picker, whose Forget is [forgetLocation].
  @override
  Future<void> openDocument(BuildContext context) async {
    await showWebworkLocationPicker(
      context,
      locations: registeredLocations,
      onForget: forgetLocation,
      tiers: const [WebworkStorageTier.localFolder],
    );
  }

  @override
  Future<void> newDocument(BuildContext context) async {}

  @override
  Future<void> saveDocumentAs(BuildContext context, {String? locator}) async {}

  @override
  Future<void> importICalendar(BuildContext context) async {}

  @override
  Future<void> exportICalendar(BuildContext context) async {}

  @override
  Future<void> printSection(BuildContext context, {String? sectionId}) async {}

  @override
  Future<void> copyWithFormatting(BuildContext context,
      {String? sectionId}) async {}
}

Widget shell(WebworkAppState app) => MaterialApp(
      home: WebworkAppScope(
        state: app,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

void surface(WidgetTester tester, [Size size = const Size(1400, 900)]) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Finder row(String id) => find.byKey(Key('webwork-tree-row-$id'));
Finder pane(int i) => find.byKey(Key('webwork-pane-drop-$i'));
Finder tabChip(String title) => find.descendant(
      of: find.byType(Draggable<WebworkTabDrag>),
      matching: find.text(title),
    );

/// Drags from [from] to [to] with a mouse, through a first small move so the
/// drag has started before it travels.
Future<void> drag(WidgetTester tester, Offset from, Offset to) async {
  final gesture =
      await tester.startGesture(from, kind: PointerDeviceKind.mouse);
  await gesture.moveBy(const Offset(6, 0));
  await tester.pump();
  await gesture.moveTo(to);
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

/// Drags a separator sideways by [dx], in two moves: a small one that wins
/// the gesture, then the rest.
Future<void> dragSeparator(WidgetTester tester, Finder separator, double dx) async {
  final gesture = await tester.startGesture(tester.getCenter(separator),
      kind: PointerDeviceKind.mouse);
  await gesture.moveBy(const Offset(4, 0));
  await tester.pump();
  await gesture.moveBy(Offset(dx - 4, 0));
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

/// The tabs of every pane, by section id.
List<List<String>> arrangement(WebworkWorkspaceController workspace) => [
      for (final pane in workspace.panes)
        [for (final tab in pane.sectionTabs) tab.sectionId],
    ];

final desktop = TargetPlatformVariant.only(TargetPlatform.macOS);

void main() {
  group('WONEQR39 item 3 — the Categories area and the side panel (D4 §2.1)',
      () {
    testWidgets('WONEQR39-B1: the area lists the effective category tree of '
        'the open documents, each with the sections it holds', (tester) async {
      surface(tester);
      final d = _Device()
        ..open(locA, handbook())
        ..open(locB, notes());
      addTearDown(d.app.dispose);
      d.app.workspace.setActivityArea(WebworkActivityArea.categories);
      await tester.pumpWidget(shell(d.app));

      Finder category(String name) =>
          find.byKey(Key('webwork-category-row-$name'));
      String count(String name) => tester
          .widget<Text>(find.byKey(Key('webwork-category-count-$name')))
          .data!;

      // `docs` is `docs/api`'s ancestor and Terms' `+docs`; `guide` is set
      // on Guide and inherited by Terms, but not by Pricing, which replaces.
      for (final name in ['docs', 'docs/api', 'guide', 'work']) {
        expect(category(name), findsOneWidget, reason: name);
      }
      expect(count('docs'), '2', reason: 'Pricing (docs/api) and Terms');
      expect(count('docs/api'), '1');
      expect(count('guide'), '2',
          reason: 'Guide itself and Terms, which keeps it; Pricing replaces '
              'its list and so does not');
      expect(count('work'), '1');
      // A tree: a child under its parent, indented.
      final docs = tester.getRect(category('docs'));
      final api = tester.getRect(category('docs/api'));
      expect(api.top, greaterThan(docs.top));
      expect(
        tester.getTopLeft(find.descendant(
            of: category('docs/api'), matching: find.text('api'))).dx,
        greaterThan(tester.getTopLeft(find.descendant(
            of: category('docs'), matching: find.text('docs'))).dx),
      );

      // A tap lists what the category holds; a listed section opens.
      await tester.tap(category('docs'));
      await tester.pump();
      expect(find.byKey(const Key('webwork-category-section-docs-$a3')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-category-section-docs-$a4')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-category-section-docs-$a1')),
          findsNothing);
      await tester.tap(find.byKey(const Key('webwork-category-section-docs-$a4')));
      await tester.pump();
      expect(d.app.workspace.activeTab?.sectionId, a4);

      // A category edit reaches the area through the index.
      d.a.updateCategories(a5, const ['legal']);
      await tester.pump();
      expect(category('legal'), findsOneWidget);
    }, variant: desktop);

    testWidgets('WONEQR39-B2: a category filter narrows the Explorer and the '
        'search results alike, and lifts from either', (tester) async {
      surface(tester);
      final d = _Device()
        ..open(locA, handbook())
        ..open(locB, notes());
      addTearDown(d.app.dispose);
      d.app.workspace.setActivityArea(WebworkActivityArea.categories);
      await tester.pumpWidget(shell(d.app));

      await tester.tap(find.byKey(const Key('webwork-category-filter-docs')));
      await tester.pump();
      expect(d.app.categoryFilter, 'docs');

      // The Explorer: the sections in `docs` and the path down to them; the
      // document with none is left out.
      d.app.workspace.setActivityArea(WebworkActivityArea.explorer);
      await tester.pump();
      expect(find.byKey(const Key('webwork-explorer-category-filter')),
          findsOneWidget);
      for (final shown in [a0, a2, a3, a4]) {
        expect(row(shown), findsOneWidget, reason: shown);
      }
      for (final hidden in [a1, a5, b0, b1]) {
        expect(row(hidden), findsNothing, reason: hidden);
      }

      // Search: the same filter, with no text typed.
      d.app.workspace.setActivityArea(WebworkActivityArea.search);
      await tester.pump();
      expect(find.byKey(const Key('webwork-search-hit-$a3')), findsOneWidget);
      expect(find.byKey(const Key('webwork-search-hit-$a4')), findsOneWidget);
      expect(find.byKey(const Key('webwork-search-hit-$b1')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('webwork-search-category')),
          matching: find.text('docs'),
        ),
        findsOneWidget,
      );

      // Lifted from the Explorer's bar, everything is back everywhere.
      d.app.workspace.setActivityArea(WebworkActivityArea.explorer);
      await tester.pump();
      await tester
          .tap(find.byKey(const Key('webwork-explorer-category-filter-clear')));
      await tester.pump();
      expect(d.app.categoryFilter, isNull);
      for (final id in [a0, a1, a2, a3, a4, a5, b0, b1]) {
        expect(row(id), findsOneWidget, reason: id);
      }

      // The toggle turns it off where it turned it on.
      d.app.setCategoryFilter('work');
      d.app.workspace.setActivityArea(WebworkActivityArea.categories);
      await tester.pump();
      await tester.tap(find.byKey(const Key('webwork-category-filter-work')));
      await tester.pump();
      expect(d.app.categoryFilter, isNull);
    }, variant: desktop);

    testWidgets('WONEQR39-B3: the side panel separator drags the panel '
        'wider and narrower, within bounds', (tester) async {
      surface(tester);
      final d = _Device()..open(locA, handbook());
      addTearDown(d.app.dispose);
      await tester.pumpWidget(shell(d.app));

      double width() =>
          tester.getSize(find.byKey(const Key('webwork-side-panel'))).width;
      expect(width(), WebworkWorkspaceController.defaultSidePanelWidth);

      final separator = find.byKey(const Key('webwork-side-panel-separator'));
      await dragSeparator(tester, separator, 100);
      expect(d.app.workspace.sidePanelWidth, closeTo(360, 1));
      expect(width(), closeTo(360, 1));

      await dragSeparator(tester, separator, -1000);
      expect(width(), WebworkWorkspaceController.minSidePanelWidth);

      // Never more than half the window, whatever is stored.
      d.app.workspace.setSidePanelWidth(640);
      await tester.pump();
      surface(tester, const Size(1000, 900));
      await tester.pump();
      expect(width(), 500);
    }, variant: desktop);
  });

  group('WONEQR39 item 4 — panes (D4 §2.2)', () {
    testWidgets('WONEQR39-B4: an Explorer node dragged onto a pane opens '
        'there, onto its edge in a new pane; the tree still reorders',
        (tester) async {
      surface(tester);
      final d = _Device()..open(locA, handbook());
      addTearDown(d.app.dispose);
      await tester.pumpWidget(shell(d.app));
      expect(arrangement(d.app.workspace), [
        [a0],
      ]);

      await drag(tester, tester.getCenter(row(a3)), tester.getCenter(pane(0)));
      expect(arrangement(d.app.workspace), [
        [a0, a3],
      ]);
      expect(d.app.workspace.activeTab?.sectionId, a3);

      // Onto the right edge: a new pane on that side.
      final right = tester.getRect(pane(0));
      await drag(tester, tester.getCenter(row(a4)),
          Offset(right.right - 8, right.center.dy));
      expect(arrangement(d.app.workspace), [
        [a0, a3],
        [a4],
      ]);
      expect(d.app.workspace.activePaneIndex, 1);

      // The root, which the tree never moves, opens in a pane too — and a
      // drop of it on a tree row does nothing, with nothing to refuse.
      final childrenBefore = [
        for (final c in d.a.sections[a0]!.children) c.ref.sectionId,
      ];
      await drag(tester, tester.getCenter(row(a0)), tester.getCenter(row(a1)));
      expect(find.byKey(const Key('webwork-tree-move-refused')), findsNothing);
      expect([for (final c in d.a.sections[a0]!.children) c.ref.sectionId],
          childrenBefore);
      await drag(tester, tester.getCenter(row(a0)), tester.getCenter(pane(1)));
      expect(arrangement(d.app.workspace)[1], [a4, a0]);

      // The tree's own drag is untouched: above a sibling still reorders.
      final top = tester.getRect(row(a1));
      await drag(tester, tester.getCenter(row(a5)),
          Offset(top.center.dx, top.top + top.height * 0.1));
      expect([for (final c in d.a.sections[a0]!.children) c.ref.sectionId],
          [a5, a1, a2]);
      expect(arrangement(d.app.workspace).length, 2,
          reason: 'a drop on the tree opens nothing');
    }, variant: desktop);

    testWidgets('WONEQR39-B5: a tab dropped on a pane edge splits there; at '
        'four panes the edge refuses and the drop lands in the pane',
        (tester) async {
      surface(tester, const Size(1800, 900));
      final d = _Device()..open(locA, handbook());
      addTearDown(d.app.dispose);
      d.app.workspace
        ..openSection(locator: locA, sectionId: a5)
        ..openSection(locator: locA, sectionId: a1);
      await tester.pumpWidget(shell(d.app));
      expect(arrangement(d.app.workspace), [
        [a0, a5, a1],
      ]);

      // Onto the left edge of its own pane: a new pane on the left.
      final left = tester.getRect(pane(0));
      await drag(tester, tester.getCenter(tabChip('Intro')),
          Offset(left.left + 8, left.center.dy));
      expect(arrangement(d.app.workspace), [
        [a1],
        [a0, a5],
      ]);
      // Back, so the first pane keeps a tab when Intro leaves it below.
      d.app.workspace.openSection(locator: locA, sectionId: a2, paneIndex: 0);

      // Fill to four panes, then drop on an edge: no fifth.
      d.app.workspace
        ..openSection(locator: locA, sectionId: a3, paneIndex: 1, split: true)
        ..openSection(locator: locA, sectionId: a4, paneIndex: 2, split: true);
      await tester.pump();
      expect(d.app.workspace.panes.length, 4);
      final last = tester.getRect(pane(3));
      await drag(tester, tester.getCenter(tabChip('Intro')),
          Offset(last.right - 8, last.center.dy));
      expect(d.app.workspace.panes.length, 4);
      expect(arrangement(d.app.workspace).last, [a4, a1],
          reason: 'the edge refused, so the pane took the tab');
    }, variant: desktop);

    testWidgets('WONEQR39-B6: a pane separator trades width between its two '
        'panes and leaves each at least its floor', (tester) async {
      surface(tester);
      final d = _Device()..open(locA, handbook());
      addTearDown(d.app.dispose);
      d.app.workspace.openSection(locator: locA, sectionId: a1, split: true);
      await tester.pumpWidget(shell(d.app));

      double width(int i) => tester.getSize(pane(i)).width;
      expect(width(0), closeTo(width(1), 1));
      final before = width(0);

      final separator = find.byKey(const Key('webwork-pane-separator-1'));
      await dragSeparator(tester, separator, 120);
      expect(width(0), closeTo(before + 120, 2));
      expect(width(1), closeTo(before - 120, 2));
      expect(d.app.workspace.panes[0].weight,
          greaterThan(d.app.workspace.panes[1].weight));

      await dragSeparator(tester, separator, 2000);
      expect(width(1),
          closeTo(WebworkWorkspaceController.minPaneWidth, 2));
    }, variant: desktop);

    testWidgets('WONEQR39-B7: one section in two panes is one model — an edit '
        'made in one pane repaints the other', (tester) async {
      surface(tester);
      final d = _Device()..open(locA, handbook());
      addTearDown(d.app.dispose);
      d.app.workspace
        ..openSection(locator: locA, sectionId: a4, paneIndex: 0)
        ..openSection(locator: locA, sectionId: a4, split: true);
      await tester.pumpWidget(shell(d.app));
      expect(arrangement(d.app.workspace), [
        [a0, a4],
        [a4],
      ]);
      Finder inPane(int i, Finder f) =>
          find.descendant(of: pane(i), matching: f);

      // A category added through pane 0's `+add`.
      await tester.tap(inPane(0, find.byKey(const Key('webwork-frame-category-add'))));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('webwork-frame-category-add-field')), 'urgent');
      await tester.tap(find.byKey(const Key('webwork-frame-category-add-apply')));
      await tester.pumpAndSettle();
      expect(
          inPane(1, find.byKey(const Key('webwork-frame-category-own-urgent'))),
          findsOneWidget,
          reason: 'the other pane shows the edit at once');

      // A headline written by one pane's body is the other pane's tab title.
      d.a.updateHeadline(a4, 'Payment terms');
      await tester.pump();
      expect(inPane(0, tabChip('Payment terms')), findsOneWidget);
      expect(inPane(1, tabChip('Payment terms')), findsOneWidget);
      expect(tabChip('Terms'), findsNothing);
    }, variant: desktop);

    testWidgets('WONEQR39-B8: the arrangement is written to device settings '
        'and restored on start through the lifecycle; a document that would '
        'need a prompt, or is gone, is skipped with a notice', (tester) async {
      surface(tester);
      final remote = TomMemoryRemote();
      final first = _Device(remote);
      addTearDown(first.app.dispose);
      late TomDeviceSettings device;
      await tester.runAsync(() async {
        await first.keys.registerOverride(
            locK, const TomKeyMaterial(passphrase: passphrase));
        for (final (locator, document) in [
          (locA, handbook()),
          (locB, notes()),
          (locK, vault()),
        ]) {
          final open = WebworkOpenDocument(locator: locator, document: document);
          await first.app.lifecycle.save(open);
          first.app.workspace.openDocument(open);
        }
        device = TomDeviceSettings(
            locator: deviceFile, storage: TomMemoryStorage(remote));
        await device.load();
      });
      var writes = 0;
      first.app.layoutPersistence.write = (layout) async {
        writes++;
        device
          ..sidePanelWidth = layout.sidePanelWidth
          ..workspaceLayout = layout.encode();
        await device.save();
        return true;
      };
      await restoreWebworkWorkspace(first.app, null);
      await tester.pumpWidget(shell(first.app));

      // Arrange: Pricing beside the roots, Terms split right in source+render,
      // the vault's root in that pane too, the separator moved, the side
      // panel widened.
      final workspace = first.app.workspace;
      expect(arrangement(workspace), [
        [a0, b0, k0],
      ]);
      workspace
        ..openSection(locator: locA, sectionId: a3, paneIndex: 0)
        ..openSection(locator: locA, sectionId: a4, split: true)
        // The vault, then the notes, into the second pane.
        ..moveTab(fromPaneIndex: 0, fromTabIndex: 2, toPaneIndex: 1)
        ..moveTab(fromPaneIndex: 0, fromTabIndex: 1, toPaneIndex: 1)
        ..setViewMode(workspace.panes[1].tabs.first, WebworkViewMode.split)
        ..setActiveTab(1, 0)
        ..setActiveTab(0, 1);
      await tester.pump();
      // Driven without settling, so the burst stays inside one debounce.
      for (final (key, dx) in [
        ('webwork-pane-separator-1', 80.0),
        ('webwork-side-panel-separator', 40.0),
      ]) {
        final gesture = await tester.startGesture(
            tester.getCenter(find.byKey(Key(key))),
            kind: PointerDeviceKind.mouse);
        await gesture.moveBy(const Offset(4, 0));
        await tester.pump();
        await gesture.moveBy(Offset(dx - 4, 0));
        await gesture.up();
        await tester.pump();
      }
      expect(writes, 0, reason: 'debounced: nothing until the layout settles');
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      expect(writes, 1, reason: 'one write for the whole burst');
      final arranged = arrangement(workspace);
      expect(arranged, [
        [a0, a3],
        [a4, k0, b0],
      ]);
      final weights = [for (final p in workspace.panes) p.weight];

      // The file holds it.
      final stored = TomDeviceSettings(
          locator: deviceFile, storage: TomMemoryStorage(remote));
      await tester.runAsync(stored.load);
      expect(stored.sidePanelWidth, 300);
      final layout = WebworkWorkspaceLayout.decode(
        stored.workspaceLayout,
        sidePanelWidth: stored.sidePanelWidth,
      );
      expect(layout.documents, [locA, locB, locK]);

      // A start on a device that knows no key for the vault, with a document
      // in the layout that is no longer there.
      final second = _Device(remote);
      addTearDown(second.app.dispose);
      final remembered = stored.workspaceLayout!;
      final withGone = WebworkWorkspaceLayout.decode({
        ...remembered,
        'documents': [...layout.documents, locGone],
        'panes': [
          ...(remembered['panes']! as List),
          {
            'weight': 1,
            'active': 0,
            'tabs': [
              {'document': locGone, 'section': 'x', 'view': 'rendered'},
            ],
          },
        ],
      }, sidePanelWidth: stored.sidePanelWidth);
      await tester.runAsync(() => restoreWebworkWorkspace(second.app, withGone));

      final restored = second.app.workspace;
      expect(restored.documents.keys, [locA, locB]);
      expect(arrangement(restored), [
        [a0, a3],
        [a4, b0],
      ], reason: 'the vault tab and the gone pane are dropped');
      expect(restored.panes[1].tabs.first.viewMode, WebworkViewMode.split);
      expect(restored.panes[0].activeIndex, 1);
      expect(restored.panes[1].activeIndex, 0);
      expect(restored.activePaneIndex, 0);
      expect(restored.panes[0].weight, closeTo(weights[0], 1e-3));
      expect(restored.panes[1].weight, closeTo(weights[1], 1e-3));
      expect(restored.sidePanelWidth, 300);
      expect(second.app.layoutPersistence.armed, isTrue);

      final notices = [for (final n in second.app.notices) n.message];
      expect(notices, hasLength(2));
      expect(notices[0], contains(locK));
      expect(notices[0], contains('needs its key'));
      expect(notices[1], contains(locGone));
      expect(notices[1], contains('no document at this location'));

      await tester.pumpWidget(shell(second.app));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tom-key-passphrase')), findsNothing,
          reason: 'a restore never prompts');
      expect(find.byKey(const Key('webwork-app-notice')), findsWidgets);
      expect(pane(1), findsOneWidget);
      expect(find.byKey(const Key('webwork-split-view')), findsOneWidget);
    }, variant: desktop);
  });

  group('WONEQR39 leftovers', () {
    testWidgets('WONEQR39-B9: W3 chip editing — × removes an own chip and '
        '+add adds one, each as one undo entry in the list\'s own mode',
        (tester) async {
      surface(tester);
      final d = _Device()..open(locA, handbook());
      addTearDown(d.app.dispose);
      d.app.workspace.openSection(locator: locA, sectionId: a4);
      await tester.pumpWidget(shell(d.app));
      final undo = d.app.undoFor(locA)!;
      final before = undo.undoCount;

      // Terms is `+docs` under Guide's `guide`: `docs` is its own, `guide`
      // inherited and offers no ×.
      expect(find.byKey(const Key('webwork-frame-category-remove-docs')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-frame-category-remove-guide')),
          findsNothing);

      await tester.tap(find.byKey(const Key('webwork-frame-category-remove-docs')));
      await tester.pump();
      expect(d.a.sections[a4]!.categories, ['-docs']);
      expect(find.byKey(const Key('webwork-frame-category-own-docs')),
          findsNothing);
      expect(find.byKey(const Key('webwork-frame-category-inherited-guide')),
          findsOneWidget, reason: 'the inherited one stays');
      expect(undo.undoCount, before + 1);

      // +add refuses a name D2 §3.2 refuses, with the reason.
      await tester.tap(find.byKey(const Key('webwork-frame-category-add')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('webwork-frame-category-add-field')), 'a,b');
      await tester.tap(find.byKey(const Key('webwork-frame-category-add-apply')));
      await tester.pump();
      expect(find.byKey(const Key('webwork-frame-category-add-problem')),
          findsOneWidget);
      expect(undo.undoCount, before + 1);
      await tester.enterText(
          find.byKey(const Key('webwork-frame-category-add-field')), 'legal');
      await tester.tap(find.byKey(const Key('webwork-frame-category-add-apply')));
      await tester.pumpAndSettle();
      expect(d.a.sections[a4]!.categories, ['-docs', '+legal']);
      expect(find.byKey(const Key('webwork-frame-category-own-legal')),
          findsOneWidget);
      expect(undo.undoCount, before + 2);

      await d.app.undo(locA);
      await d.app.undo(locA);
      await tester.pump();
      expect(d.a.sections[a4]!.categories, ['+docs']);

      // A section with no chip at all still offers +add, on the first row.
      d.app.workspace.openSection(locator: locA, sectionId: a1);
      await tester.pump();
      expect(find.byKey(const Key('webwork-frame-badges')), findsNothing);
      await tester.tap(find.byKey(const Key('webwork-frame-category-add')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('webwork-frame-category-add-field')), 'intro');
      await tester.tap(find.byKey(const Key('webwork-frame-category-add-apply')));
      await tester.pumpAndSettle();
      expect(d.a.sections[a1]!.categories, ['+intro'],
          reason: 'an inheriting list keeps inheriting');
      expect(find.byKey(const Key('webwork-frame-category-own-intro')),
          findsOneWidget);
    }, variant: desktop);

    testWidgets('WONEQR39-B10: a location forgotten in the picker leaves the '
        'Explorer\'s LOCATIONS at once', (tester) async {
      surface(tester);
      final d = _Device()..open(locA, handbook());
      addTearDown(d.app.dispose);
      final host = _Host();
      d.app.actions = host;
      await tester.pumpWidget(shell(d.app));
      Finder location(String locator) =>
          find.byKey(Key('webwork-explorer-location-$locator'));
      expect(location('mem:/w/old'), findsOneWidget);

      await tester.tap(find.byKey(const Key('webwork-explorer-open')));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const Key('webwork-location-forget-mem:/w/old')));
      await tester.pump();
      // The picker is still open, and the Explorer behind it has dropped the
      // row already.
      expect(find.byKey(const Key('webwork-location-picker')), findsOneWidget);
      expect(location('mem:/w/old'), findsNothing);
      expect(location('mem:/w/a'), findsOneWidget);
    }, variant: desktop);
  });
}
