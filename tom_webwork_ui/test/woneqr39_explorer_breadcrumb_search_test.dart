/// woneqr39 items 7–9 — the D4 §6 navigation surfaces: the Explorer (§6.1,
/// W2), the breadcrumb's sibling dropdown (§6.2) and the Search area's
/// category filter and match snippet (§6.4, W16).
///
/// Ids: C70–C79 are the Explorer, C80–C81 the breadcrumb, C90–C92 search. The
/// ranges are per item so that the other woneqr39 items, written beside these,
/// can number their own without a collision.
///
/// What these pin:
///
/// - every open document is a root of its own, folding hides a subtree, and
///   the TOC is an Explorer sub-panel on desktop and not on a phone;
/// - LOCATIONS' ⊕ opens through the host's open flow, and a registered
///   location is a row that opens from there — both absent with no host;
/// - a drag reorders and re-parents through `moveChild` as one undo entry, and
///   a move of the root, into its own subtree, of an embedded slot or into
///   another document is refused with the reason;
/// - ⌘/Ctrl and ⇧ select several sections, and the bulk categories and delete
///   are each one undo entry;
/// - activating a tab unfolds, selects and scrolls to its section;
/// - a section with unsaved work carries a dot, and only that one;
/// - the last crumb lists its siblings and opens the one chosen;
/// - search filters by category with descendant matching, and quotes the
///   text around the match — a password section by Title only.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const a0 = '39000000-0000-4000-9000-0000000000a0';
const a1 = '39000000-0000-4000-9000-0000000000a1';
const a2 = '39000000-0000-4000-9000-0000000000a2';
const a3 = '39000000-0000-4000-9000-0000000000a3';
const a4 = '39000000-0000-4000-9000-0000000000a4';
const a5 = '39000000-0000-4000-9000-0000000000a5';
const a6 = '39000000-0000-4000-9000-0000000000a6';
const b0 = '39000000-0000-4000-9000-0000000000b0';
const b1 = '39000000-0000-4000-9000-0000000000b1';
const b2 = '39000000-0000-4000-9000-0000000000b2';

const locA = 'mem:/w/a/handbook.webwork';
const locB = 'mem:/w/a/notes.webwork';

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

/// Handbook ▸ Intro, Chapter (▸ Pricing, Terms, an embedded Figure), Appendix.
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
        content: body('Welcome to the handbook.'),
      ),
      WebworkSection(
        id: a2,
        headline: 'Chapter',
        type: WebworkSectionType.container,
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: a3)),
          WebworkChild(ref: WebworkRef(sectionId: a4)),
          WebworkChild(ref: WebworkRef(sectionId: a6), embedded: true),
        ],
      ),
      WebworkSection(
        id: a3,
        headline: 'Pricing',
        type: WebworkSectionType.text,
        categories: const ['docs/api'],
        content: body('The unit pricing table lists every plan we sell, by '
            'region and then by tier, with the discounts that apply.'),
      ),
      WebworkSection(
        id: a4,
        headline: 'Terms',
        type: WebworkSectionType.text,
        categories: const ['docs'],
        content: body('Payment is due in thirty days.'),
      ),
      WebworkSection(
        id: a5,
        headline: 'Appendix',
        type: WebworkSectionType.text,
        content: body('Tables.'),
      ),
      WebworkSection(
        id: a6,
        headline: 'Figure',
        type: WebworkSectionType.text,
        content: body('A figure.'),
      ),
    ]);

WebworkDocument notes() => WebworkDocument.of(rootId: b0, sections: [
      WebworkSection(
        id: b0,
        headline: 'Notes',
        type: WebworkSectionType.container,
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: b1)),
          WebworkChild(ref: WebworkRef(sectionId: b2)),
        ],
      ),
      WebworkSection(
        id: b1,
        headline: 'Pricing ideas',
        type: WebworkSectionType.text,
        categories: const ['work'],
        content: body('A pricing model draft for next year.'),
      ),
      WebworkSection(
        id: b2,
        headline: 'Pricing vault',
        type: WebworkSectionType.password,
        content: {'username': 'root', 'password': TomProtectedValue.of('pricing-secret')},
      ),
    ]);

/// A host that opens [locB] through the shell's open flow and lists one
/// registered location.
class _Host implements WebworkShellActions, WebworkLocationBrowser {
  final openedFrom = <String>[];

  @override
  List<TomStorageLocation> get registeredLocations => const [
        TomStorageLocation(displayName: 'Team folder', locator: 'mem:/w/a'),
      ];

  @override
  Future<void> openFrom(BuildContext context, String locator) async =>
      openedFrom.add(locator);

  @override
  Future<bool> forgetLocation(BuildContext context, String locator) async =>
      false;

  @override
  Future<bool> registerLocation(TomStorageLocation location) async =>
      false;

  @override
  Future<void> openDocument(BuildContext context) =>
      runWebworkOpen(context, pickLocator: (_) async => locB);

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

class _Device {
  final remote = MemoryRemote();
  final provider = WebworkKeyProvider();
  late final keys =
      WebworkKeyController(provider: provider, store: TomInMemoryKeyStore());
  late final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: [MemoryStorage(remote)],
      codecs: const [WebworkBundleDocumentCodec()],
    ),
    keys: keys,
  );

  void open(String locator, WebworkDocument document) => app.workspace
      .openDocument(WebworkOpenDocument(locator: locator, document: document));

  WebworkDocument get a => app.workspace.documents[locA]!;
  WebworkDocument get b => app.workspace.documents[locB]!;

  List<String> childrenOf(WebworkDocument d, String id) =>
      [for (final c in d.sections[id]!.children) c.ref.sectionId];
}

Widget panel(WebworkAppState app, Widget child) => MaterialApp(
      home: WebworkAppScope(state: app, child: Scaffold(body: child)),
    );

Widget shell(WebworkAppState app) => MaterialApp(
      home: WebworkAppScope(
        state: app,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

void surface(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Lets real asynchronous storage work finish, then settles.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Finder row(String id) => find.byKey(Key('webwork-tree-row-$id'));

/// Drags the row [from] onto [to], landing at [dy] down the target row (a
/// fraction of its height): under a third is before, over two thirds after.
Future<void> dragRow(
  WidgetTester tester,
  String from,
  String to, {
  double dy = 0.5,
}) async {
  final start = tester.getCenter(row(from));
  final target = tester.getRect(row(to));
  final gesture =
      await tester.startGesture(start, kind: PointerDeviceKind.mouse);
  await gesture.moveBy(const Offset(0, 6));
  await tester.pump();
  await gesture.moveTo(
      Offset(target.center.dx, target.top + target.height * dy));
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

final desktop = TargetPlatformVariant.only(TargetPlatform.macOS);

void main() {
  group('WONEQR39 item 7 — the Explorer (D4 §6.1, W2)', () {
    testWidgets('WONEQR39-C70: two open documents are two roots', (tester) async {
      surface(tester, const Size(900, 1400));
      final d = _Device()
        ..open(locA, handbook())
        ..open(locB, notes());
      addTearDown(d.app.dispose);
      await tester.pumpWidget(panel(d.app, const WebworkExplorerPanel()));

      final explorer = find.byKey(const Key('webwork-explorer'));
      for (final (locator, root, headline) in [
        (locA, a0, 'Handbook'),
        (locB, b0, 'Notes'),
      ]) {
        final tree = find.byKey(Key('webwork-explorer-document-$locator'));
        expect(find.descendant(of: explorer, matching: tree), findsOneWidget);
        expect(find.descendant(of: tree, matching: row(root)), findsOneWidget);
        expect(
          find.descendant(of: row(root), matching: find.text(headline)),
          findsOneWidget,
        );
      }
      // Each document's sections hang under their own root and nowhere else.
      expect(
        find.descendant(
          of: find.byKey(const Key('webwork-explorer-document-$locB')),
          matching: row(a3),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('webwork-explorer-document-$locA')),
          matching: row(a3),
        ),
        findsOneWidget,
      );
    });

    testWidgets('WONEQR39-C71: a node folds and unfolds; the TOC is a '
        'foldable sub-panel on desktop and absent from the phone Explorer',
        (tester) async {
      surface(tester, const Size(900, 1400));
      final d = _Device()..open(locA, handbook());
      addTearDown(d.app.dispose);
      await tester.pumpWidget(panel(d.app, const WebworkExplorerPanel()));

      expect(row(a3), findsOneWidget);
      await tester.tap(find.byKey(const Key('webwork-tree-fold-$a2')));
      await tester.pump();
      expect(row(a2), findsOneWidget);
      expect(row(a3), findsNothing);
      expect(row(a4), findsNothing);
      await tester.tap(find.byKey(const Key('webwork-tree-fold-$a2')));
      await tester.pump();
      expect(row(a3), findsOneWidget);
      // A leaf has nothing to fold.
      expect(find.byKey(const Key('webwork-tree-fold-$a5')), findsNothing);

      // The TOC of the active document, inside the Explorer.
      final panelFinder = find.byKey(const Key('webwork-explorer-panel'));
      expect(
        find.descendant(
            of: panelFinder, matching: find.byKey(const Key('webwork-toc'))),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('webwork-explorer-toc-toggle')));
      await tester.pump();
      expect(find.byKey(const Key('webwork-toc')), findsNothing);
      expect(find.byKey(const Key('webwork-explorer-toc-toggle')),
          findsOneWidget);

      // The phone drawer has a TOC tab of its own.
      await tester.pumpWidget(
          panel(d.app, const WebworkExplorerPanel(tocSubPanel: false)));
      expect(row(a0), findsOneWidget);
      expect(find.byKey(const Key('webwork-explorer-toc-toggle')),
          findsNothing);
    });

    testWidgets('WONEQR39-C72: LOCATIONS — ⊕ opens through the host, a '
        'registered location opens from there, and neither is there '
        'without a host', (tester) async {
      surface(tester, const Size(900, 1400));
      final d = _Device()..open(locA, handbook());
      addTearDown(d.app.dispose);
      await d.app.lifecycle.create(locB, notes());
      await tester.pumpWidget(panel(d.app, const WebworkExplorerPanel()));

      expect(row(a0), findsOneWidget);
      expect(find.byKey(const Key('webwork-explorer-open')), findsNothing,
          reason: 'no host, nothing could be opened');

      final host = _Host();
      d.app.actions = host;
      // The actions are not a notifier; a host binds them before its first
      // frame, so the panel is mounted afresh as it would be.
      await tester.pumpWidget(panel(
          d.app, const WebworkExplorerPanel(key: ValueKey('with-host'))));
      expect(find.byKey(const Key('webwork-explorer-locations-toggle')),
          findsOneWidget);
      final location =
          find.byKey(const Key('webwork-explorer-location-mem:/w/a'));
      expect(
          find.descendant(of: location, matching: find.text('Team folder')),
          findsOneWidget);

      await tester.tap(location);
      await tester.pump();
      expect(host.openedFrom, ['mem:/w/a']);

      await tester.tap(find.byKey(const Key('webwork-explorer-open')));
      await settle(tester);
      expect(d.app.workspace.documents.keys, contains(locB));
      expect(find.byKey(const Key('webwork-explorer-document-$locB')),
          findsOneWidget);

      // The section folds its rows away.
      await tester
          .tap(find.byKey(const Key('webwork-explorer-locations-toggle')));
      await tester.pump();
      expect(location, findsNothing);
      expect(find.byKey(const Key('webwork-explorer-open')), findsOneWidget);
    });

    testWidgets('WONEQR39-C73: dragging a row above a sibling reorders it '
        'through moveChild, as one undo entry', (tester) async {
      surface(tester, const Size(900, 1400));
      final d = _Device()..open(locA, handbook());
      addTearDown(d.app.dispose);
      await tester.pumpWidget(panel(d.app, const WebworkExplorerPanel()));
      final before = d.app.undoFor(locA)!.undoCount;

      await dragRow(tester, a5, a1, dy: 0.1);
      expect(d.childrenOf(d.a, a0), [a5, a1, a2]);
      expect(d.app.undoFor(locA)!.undoCount, before + 1);

      // Below a sibling, too.
      await dragRow(tester, a5, a2, dy: 0.9);
      expect(d.childrenOf(d.a, a0), [a1, a2, a5]);

      await d.app.undo(locA);
      await tester.pump();
      expect(d.childrenOf(d.a, a0), [a5, a1, a2]);
      await d.app.undo(locA);
      expect(d.childrenOf(d.a, a0), [a1, a2, a5]);
    }, variant: desktop);

    testWidgets('WONEQR39-C74: dropping a row on the middle of another '
        're-parents it, as one undo entry', (tester) async {
      surface(tester, const Size(900, 1400));
      final d = _Device()..open(locA, handbook());
      addTearDown(d.app.dispose);
      await tester.pumpWidget(panel(d.app, const WebworkExplorerPanel()));
      final before = d.app.undoFor(locA)!.undoCount;

      await dragRow(tester, a1, a2);
      expect(d.childrenOf(d.a, a0), [a2, a5]);
      expect(d.childrenOf(d.a, a2), [a3, a4, a6, a1]);
      expect(d.app.undoFor(locA)!.undoCount, before + 1,
          reason: 'out of one parent and into another is one step');
      // The tree follows: Intro now hangs under Chapter.
      expect(
        tester
            .getTopLeft(
                find.descendant(of: row(a1), matching: find.text('Intro')))
            .dx,
        greaterThan(tester
            .getTopLeft(
                find.descendant(of: row(a2), matching: find.text('Chapter')))
            .dx),
      );

      await d.app.undo(locA);
      expect(d.childrenOf(d.a, a0), [a1, a2, a5]);
      expect(d.childrenOf(d.a, a2), [a3, a4, a6]);
    }, variant: desktop);

    testWidgets('WONEQR39-C75: a move into its own subtree is refused with '
        'the reason; the root, an embedded slot and another document are '
        'refused too', (tester) async {
      surface(tester, const Size(900, 1400));
      final d = _Device()
        ..open(locA, handbook())
        ..open(locB, notes());
      addTearDown(d.app.dispose);
      await tester.pumpWidget(panel(d.app, const WebworkExplorerPanel()));
      final before = d.app.undoFor(locA)!.undoCount;

      await dragRow(tester, a2, a3);
      expect(find.byKey(const Key('webwork-tree-move-refused')),
          findsOneWidget);
      expect(find.text('A section cannot be moved into itself.'),
          findsOneWidget);
      expect(d.childrenOf(d.a, a0), [a1, a2, a5]);
      expect(d.app.undoFor(locA)!.undoCount, before);

      // The root and an embedded slot are dragged — onto a pane, to open
      // them there (D4 §2.2, WONEQR39-B4) — but carry no move the tree
      // accepts: dropped on a row, nothing happens and nothing is refused.
      WebworkExplorerSlot slotOf(String id) => tester
          .widget<Draggable<WebworkExplorerSlot>>(find.ancestor(
            of: row(id),
            matching: find.byType(Draggable<WebworkExplorerSlot>),
          ))
          .data!;
      expect(slotOf(a1).movable, isTrue);
      expect(slotOf(a0).movable, isFalse);
      expect(row(a6), findsOneWidget);
      expect(slotOf(a6).movable, isFalse);
      ScaffoldMessenger.of(tester.element(row(a1))).clearSnackBars();
      await tester.pumpAndSettle();
      await dragRow(tester, a6, a1, dy: 0.1);
      expect(find.byKey(const Key('webwork-tree-move-refused')), findsNothing);
      expect(d.childrenOf(d.a, a2), [a3, a4, a6]);

      // And the rule itself, for what a drag cannot reach.
      const intro = WebworkExplorerSlot(
          locator: locA, sectionId: a1, parentId: a0, index: 0);
      const root = WebworkExplorerSlot(locator: locA, sectionId: a0);
      const figure = WebworkExplorerSlot(
          locator: locA, sectionId: a6, parentId: a2, index: 2);
      const other = WebworkExplorerSlot(
          locator: locB, sectionId: b1, parentId: b0, index: 0);
      expect(webworkMoveTreeSlot(d.a, root, intro, WebworkTreeDrop.inside),
          'The root of a document stays where it is.');
      expect(webworkMoveTreeSlot(d.a, figure, intro, WebworkTreeDrop.before),
          'An embedded section moves with the block that embeds it.');
      expect(webworkMoveTreeSlot(d.a, intro, other, WebworkTreeDrop.before),
          startsWith('A section moves within its own document.'));
      expect(d.childrenOf(d.a, a0), [a1, a2, a5]);
      expect(d.app.undoFor(locA)!.undoCount, before);
    }, variant: desktop);

    testWidgets('WONEQR39-C76: ⌘/Ctrl and ⇧ select several sections; their '
        'categories change as one undo entry', (tester) async {
      surface(tester, const Size(900, 1400));
      final d = _Device()..open(locA, handbook());
      addTearDown(d.app.dispose);
      await tester.pumpWidget(panel(d.app, const WebworkExplorerPanel()));

      // ⇧ selects the drawn range.
      await tester.tap(row(a1));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(row(a4));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(d.app.explorer.selection, {a1, a2, a3, a4});

      // ⌘/Ctrl adds and removes one.
      await tester.tap(row(a3));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(row(a4));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(d.app.explorer.selection, {a3, a4});
      expect(find.byKey(const Key('webwork-explorer-bulk-bar')),
          findsOneWidget);
      expect(find.text('2 selected'), findsOneWidget);

      final before = d.app.undoFor(locA)!.undoCount;
      await tester
          .tap(find.byKey(const Key('webwork-explorer-bulk-categories')));
      await tester.pumpAndSettle();
      // An invalid name is refused before anything is written.
      await tester.enterText(
          find.byKey(const Key('webwork-bulk-categories-add')), '+bad');
      await tester.tap(find.byKey(const Key('webwork-bulk-categories-apply')));
      await tester.pump();
      expect(find.byKey(const Key('webwork-bulk-categories-problem')),
          findsOneWidget);
      await tester.enterText(
          find.byKey(const Key('webwork-bulk-categories-add')), 'review');
      await tester.enterText(
          find.byKey(const Key('webwork-bulk-categories-remove')), 'docs');
      await tester.tap(find.byKey(const Key('webwork-bulk-categories-apply')));
      await tester.pumpAndSettle();

      expect(d.a.sections[a3]!.categories, ['docs/api', 'review']);
      // The last replace-mode entry gone would mean "inherit"; it says
      // "without docs" instead.
      expect(d.a.sections[a4]!.categories, ['-docs', '+review']);
      expect(d.app.undoFor(locA)!.undoCount, before + 1);

      await d.app.undo(locA);
      expect(d.a.sections[a3]!.categories, ['docs/api']);
      expect(d.a.sections[a4]!.categories, ['docs']);

      // The list rules, mode by mode.
      expect(webworkCategoriesWith(const [], 'x'), ['+x']);
      expect(webworkCategoriesWith(const ['a'], 'x'), ['a', 'x']);
      expect(webworkCategoriesWith(const ['-x', '+a'], 'x'), ['+a', '+x']);
      expect(webworkCategoriesWithout(const [], 'x'), ['-x']);
      expect(webworkCategoriesWithout(const ['a', 'x'], 'x'), ['a']);
      expect(webworkCategoriesWithout(const ['+x', '+a'], 'x'), ['+a', '-x']);
    }, variant: desktop);

    testWidgets('WONEQR39-C77: a bulk delete asks, deletes every selected '
        'section as one undo entry, and never offers the root',
        (tester) async {
      surface(tester, const Size(900, 1400));
      final d = _Device()..open(locA, handbook());
      addTearDown(d.app.dispose);
      await tester.pumpWidget(panel(d.app, const WebworkExplorerPanel()));

      await tester.tap(row(a1));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(row(a5));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(d.app.explorer.selection, {a1, a5});

      final before = d.app.undoFor(locA)!.undoCount;
      await tester.tap(find.byKey(const Key('webwork-explorer-bulk-delete')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-bulk-delete-dialog')),
          findsOneWidget);
      expect(find.text('Delete 2 sections?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('webwork-bulk-delete-confirm')));
      await tester.pumpAndSettle();

      expect(d.a.sections.containsKey(a1), isFalse);
      expect(d.a.sections.containsKey(a5), isFalse);
      expect(d.childrenOf(d.a, a0), [a2]);
      expect(d.app.undoFor(locA)!.undoCount, before + 1);
      expect(row(a2), findsOneWidget);
      expect(row(a1), findsNothing);

      await d.app.undo(locA);
      await tester.pump();
      expect(d.childrenOf(d.a, a0), [a1, a2, a5]);
      expect(row(a1), findsOneWidget);

      // The root is never offered: not on its own row's menu…
      await tester.longPress(row(a0));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-tree-categories')), findsOneWidget);
      expect(find.byKey(const Key('webwork-tree-delete')), findsNothing);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      // …and not in a selection that holds it.
      await tester.tap(row(a0));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(row(a2));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(d.app.explorer.selection, {a0, a2});
      final bulkDelete = tester.widget<IconButton>(
          find.byKey(const Key('webwork-explorer-bulk-delete')));
      expect(bulkDelete.onPressed, isNotNull,
          reason: 'Chapter can go; the dialog then lists only Chapter');
      await tester.tap(find.byKey(const Key('webwork-explorer-bulk-delete')));
      await tester.pumpAndSettle();
      expect(find.text('Delete this section?'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('webwork-bulk-delete-dialog')),
          matching: find.text('Handbook'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('webwork-bulk-delete-dialog')),
          matching: find.text('Chapter'),
        ),
        findsOneWidget,
      );
    }, variant: desktop);

    testWidgets('WONEQR39-C78: activating a tab unfolds, selects and scrolls '
        'to its section', (tester) async {
      surface(tester, const Size(500, 420));
      final long = WebworkDocument.of(rootId: a0, sections: [
        WebworkSection(
          id: a0,
          headline: 'Long',
          type: WebworkSectionType.container,
          children: [
            for (var i = 0; i < 40; i++)
              WebworkChild(ref: WebworkRef(sectionId: _id(i))),
            const WebworkChild(ref: WebworkRef(sectionId: a2)),
          ],
        ),
        for (var i = 0; i < 40; i++)
          WebworkSection(
              id: _id(i), headline: 'Row $i', type: WebworkSectionType.text),
        WebworkSection(
          id: a2,
          headline: 'Chapter',
          type: WebworkSectionType.container,
          children: const [WebworkChild(ref: WebworkRef(sectionId: a3))],
        ),
        WebworkSection(
            id: a3, headline: 'Pricing', type: WebworkSectionType.text),
      ]);
      final d = _Device()..open(locA, long);
      addTearDown(d.app.dispose);
      await tester.pumpWidget(panel(d.app, const WebworkExplorerPanel()));
      d.app.explorer.toggleFold(
        locA,
        d.app.treeBuilder.pathTo(long, a2).last,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-tree-fold-$a2'), skipOffstage: false),
          findsOneWidget);
      expect(row(a3).hitTestable(), findsNothing);

      d.app.workspace.openSection(locator: locA, sectionId: a3);
      await tester.pumpAndSettle();

      expect(d.app.explorer.isSelected(locA, a3), isTrue);
      expect(row(a3).hitTestable(), findsOneWidget,
          reason: 'unfolded and scrolled into the visible part of the tree');
      final list = tester.getRect(find.byKey(const Key('webwork-explorer')));
      final target = tester.getRect(row(a3));
      expect(target.top, greaterThanOrEqualTo(list.top));
      expect(target.bottom, lessThanOrEqualTo(list.bottom));
    });

    testWidgets('WONEQR39-C79: a section with unsaved work carries a dot, '
        'and only that section', (tester) async {
      surface(tester, const Size(900, 1400));
      final d = _Device()..open(locA, handbook());
      addTearDown(d.app.dispose);
      await tester.pumpWidget(panel(d.app, const WebworkExplorerPanel()));
      expect(row(a3), findsOneWidget);
      expect(find.byKey(const Key('webwork-tree-dirty-$a3')), findsNothing);

      d.a.updateHeadline(a3, 'Pricing (draft)');
      await tester.pump();
      expect(d.a.unsavedSectionIds, {a3});
      expect(find.byKey(const Key('webwork-tree-dirty-$a3')), findsOneWidget);
      expect(row(a4), findsOneWidget);
      expect(find.byKey(const Key('webwork-tree-dirty-$a4')), findsNothing);

      // A save brings the document level; the next edit marks only itself.
      d.a.markClean();
      d.a.updateHeadline(a4, 'Terms and conditions');
      await tester.pump();
      expect(find.byKey(const Key('webwork-tree-dirty-$a4')), findsOneWidget);
      expect(find.byKey(const Key('webwork-tree-dirty-$a3')), findsNothing);
    });
  });

  group('WONEQR39 item 8 — the breadcrumb (D4 §6.2)', () {
    testWidgets('WONEQR39-C80: the last crumb drops down its siblings, and '
        'choosing one opens it', (tester) async {
      surface(tester, const Size(1600, 1100));
      final d = _Device()..open(locA, handbook());
      addTearDown(d.app.dispose);
      d.app.workspace.openSection(locator: locA, sectionId: a3);
      await tester.pumpWidget(shell(d.app));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('webwork-breadcrumb-siblings')));
      await tester.pumpAndSettle();
      for (final id in [a3, a4, a6]) {
        expect(find.byKey(Key('webwork-breadcrumb-sibling-$id')),
            findsOneWidget);
      }
      // The open section is named, and not offered as a destination.
      expect(
        tester
            .widget<PopupMenuItem<WebworkBreadcrumbSibling>>(
                find.byKey(const Key('webwork-breadcrumb-sibling-$a3')))
            .enabled,
        isFalse,
      );
      await tester.tap(find.byKey(const Key('webwork-breadcrumb-sibling-$a4')));
      await tester.pumpAndSettle();
      expect(d.app.workspace.activeTab!.sectionId, a4);
    });

    testWidgets('WONEQR39-C81: a root has no sibling dropdown', (tester) async {
      surface(tester, const Size(1600, 1100));
      final d = _Device()..open(locA, handbook());
      addTearDown(d.app.dispose);
      await tester.pumpWidget(shell(d.app));
      await tester.pumpAndSettle();
      expect(d.app.workspace.activeTab!.sectionId, a0);
      expect(find.byType(WebworkSectionEditor), findsOneWidget);
      expect(find.byKey(const Key('webwork-breadcrumb-siblings')),
          findsNothing);

      // And the list itself.
      final trail = d.app.treeBuilder.pathTo(d.a, a5);
      expect(
        [
          for (final s in webworkBreadcrumbSiblings(d.app, d.a, trail))
            (s.section.id, s.current),
        ],
        [(a1, false), (a2, false), (a5, true)],
      );
      expect(
        webworkBreadcrumbSiblings(
            d.app, d.a, d.app.treeBuilder.pathTo(d.a, a0)),
        isEmpty,
      );
    });
  });

  group('WONEQR39 item 9 — search (D4 §6.4, W16)', () {
    Future<_Device> searchPanel(WidgetTester tester) async {
      surface(tester, const Size(700, 1200));
      final d = _Device()
        ..open(locA, handbook())
        ..open(locB, notes());
      addTearDown(d.app.dispose);
      await tester.pumpWidget(panel(d.app, const WebworkSearchPanel()));
      await tester.pumpAndSettle();
      return d;
    }

    Finder hit(String id) => find.byKey(Key('webwork-search-hit-$id'));

    testWidgets('WONEQR39-C90: the category filter matches a category and '
        'its descendants', (tester) async {
      await searchPanel(tester);
      await tester.tap(find.byKey(const Key('webwork-search-category')));
      await tester.pumpAndSettle();
      // Every category and every ancestor of one is offered.
      for (final name in ['docs', 'docs/api', 'work']) {
        expect(find.text(name).last, findsOneWidget);
      }
      await tester.tap(find.text('docs').last);
      await tester.pumpAndSettle();

      expect(hit(a3), findsOneWidget, reason: 'docs/api is under docs');
      expect(hit(a4), findsOneWidget);
      expect(hit(b1), findsNothing);
      expect(hit(a1), findsNothing);

      // Combined with text, both must hold.
      await tester.enterText(
          find.byKey(const Key('webwork-search-field')), 'pricing');
      await tester.pumpAndSettle();
      expect(hit(a3), findsOneWidget);
      expect(hit(a4), findsNothing);
      expect(hit(b1), findsNothing);

      expect(webworkSearchCategories(indexedEntries(tester)),
          ['docs', 'docs/api', 'work']);
    });

    testWidgets('WONEQR39-C91: a hit quotes the text around the match; a '
        'password section by Title only', (tester) async {
      await searchPanel(tester);
      await tester.enterText(
          find.byKey(const Key('webwork-search-field')), 'pricing');
      await tester.pumpAndSettle();

      expect(hit(a3), findsOneWidget);
      final snippet = tester
          .widget<Text>(find.byKey(const Key('webwork-search-snippet-$a3')))
          .data!;
      expect(snippet, contains('unit pricing table'));
      expect(snippet, startsWith('"'));
      expect(hit(b1), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('webwork-search-snippet-$b1')))
            .data,
        contains('pricing model draft'),
      );

      // The vault matched on its Title; nothing of its fields is shown.
      expect(hit(b2), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('webwork-search-snippet-$b2')))
            .data,
        '(Title match only)',
      );
      expect(find.textContaining('pricing-secret'), findsNothing);
      expect(find.textContaining('root'), findsNothing);
    });

    test('WONEQR39-C92: the snippet is the window around the first match', () {
      const text = 'Alpha beta gamma delta epsilon zeta eta theta iota kappa';
      expect(webworkSearchSnippet(text, 'epsilon', radius: 6),
          '…delta epsilon zeta…');
      expect(webworkSearchSnippet(text, 'ALPHA', radius: 6), 'Alpha beta…');
      // The earliest of several terms wins.
      expect(webworkSearchSnippet(text, 'kappa gamma', radius: 6),
          '…beta gamma delta…');
      expect(webworkSearchSnippet('one\n\n  two', 'two'), 'one two');
      expect(webworkSearchSnippet(text, 'missing'), isNull);
      expect(webworkSearchSnippet(text, null), isNull);
      expect(webworkSearchSnippet('', 'alpha'), isNull);
    });
  });
}

String _id(int i) =>
    '39000000-0000-4000-9000-0000000001${i.toString().padLeft(2, '0')}';

/// The index entries the Search panel under test reads.
Iterable<WebworkSearchEntry> indexedEntries(WidgetTester tester) =>
    WebworkAppState.of(tester.element(find.byType(WebworkSearchPanel)))
        .search
        .entries;
