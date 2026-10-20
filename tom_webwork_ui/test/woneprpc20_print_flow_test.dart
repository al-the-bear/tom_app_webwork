/// woneprpc20 — the D5 §8 print/export dialog and the §7 clipboard action,
/// end to end through the shell.
///
/// `woneprpb7` built the visitor and both emitters; nothing called them. These
/// tests are about the parts only a real consumer exercises: that the dialog's
/// scope radio actually cuts the tree, that a node's own context menu prints
/// *that* node rather than the active tab's, that the target list reflects what
/// the host can reach, and that the copy action hands over **both** flavors in
/// one act.
///
/// What is deliberately *not* tested here is content. Every question about what
/// lands in the output is the §7 visitor's, tested in
/// `woneprpc20_print_export_test.dart`; a second set of content assertions
/// against the dialog would be a second opinion, and S9 exists to make sure
/// there is only ever one.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = '00000000-0000-4000-8000-0000000000c1';
const _idChapter = '00000000-0000-4000-8000-0000000000c2';
const _idSection = '00000000-0000-4000-8000-0000000000c3';
const _locator = '/docs/handbook.webwork';

/// Records exactly what the host was handed, so the assertions are about the
/// artifact rather than about a dialog's claim to have produced one.
class _PrintActions implements WebworkShellActions {
  final bool canPrint;
  final bool canWrite;

  String? printedHtml;
  String? printedTitle;
  String? savedName;
  String? savedHtml;
  String? clipboardHtml;
  String? clipboardText;
  TomClipboardPlacement placement = TomClipboardPlacement.both;
  int clipboardCalls = 0;

  _PrintActions({this.canPrint = true, this.canWrite = true});

  @override
  Future<void> printSection(BuildContext context, {String? sectionId}) =>
      runWebworkPrint(
        context,
        sectionId: sectionId,
        printHtml: !canPrint
            ? null
            : (title, html) async {
                printedTitle = title;
                printedHtml = html;
                return 'the printer';
              },
        saveFile: !canWrite
            ? null
            : (name, html) async {
                savedName = name;
                savedHtml = html;
                return '/out/$name';
              },
      );

  @override
  Future<void> copyWithFormatting(
    BuildContext context, {
    String? sectionId,
  }) =>
      runWebworkCopyWithFormatting(
        context,
        sectionId: sectionId,
        placeOnClipboard: ({required String html, required String text}) async {
          clipboardCalls++;
          clipboardHtml = html;
          clipboardText = text;
          return placement;
        },
      );

  @override
  Future<void> newDocument(BuildContext context) async {}

  @override
  Future<void> openDocument(BuildContext context) async {}

  @override
  Future<void> saveDocumentAs(BuildContext context, {String? locator}) async {}

  @override
  Future<void> importICalendar(BuildContext context) async {}

  @override
  Future<void> exportICalendar(BuildContext context) async {}
}

WebworkDocument _doc() {
  final d = WebworkDocument.of(rootId: _idRoot, sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: _idChapter))],
    ),
    WebworkSection(
      id: _idChapter,
      headline: 'Chapter one',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: _idSection))],
    ),
    WebworkSection(
      id: _idSection,
      headline: 'Section 1.1',
      type: WebworkSectionType.text,
    ),
  ]);
  return d;
}

({WebworkAppState app, _PrintActions actions}) _state({
  bool canPrint = true,
  bool canWrite = true,
}) {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final actions = _PrintActions(canPrint: canPrint, canWrite: canWrite);
  return (
    app: WebworkAppState(
      workspace: WebworkWorkspaceController(),
      lifecycle: WebworkLifecycleController(
        keys: keys,
        backends: const [TomLocalFileSystemStorage()],
      ),
      keys: keys,
      actions: actions,
    ),
    actions: actions
  );
}

Future<({WebworkAppState app, _PrintActions actions})> openShell(
  WidgetTester tester, {
  bool canPrint = true,
  bool canWrite = true,
  String openSection = _idRoot,
}) async {
  final built = _state(canPrint: canPrint, canWrite: canWrite);
  addTearDown(built.app.dispose);
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: built.app,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    ),
  ));
  built.app.workspace
      .openDocument(WebworkOpenDocument(locator: _locator, document: _doc()));
  built.app.workspace.openSection(locator: _locator, sectionId: openSection);
  await tester.pumpAndSettle();
  return built;
}

/// Opens the dialog from the icon bar, picks [scope] and [target], confirms.
Future<void> printWith(
  WidgetTester tester, {
  WebworkSerializeScope scope = WebworkSerializeScope.subtree,
  WebworkPrintTarget target = WebworkPrintTarget.printer,
}) async {
  await tester.tap(find.byKey(const Key('webwork-action-print')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('webwork-print-scope-${scope.name}')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('webwork-print-target-${target.name}')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('webwork-print-confirm')));
  await tester.pumpAndSettle();
}

void main() {
  group('§8 the dialog cuts the tree', () {
    testWidgets(
        'WONEPRPC20-12: the deep cut carries the children; the shallow one '
        'does not [0918]', (tester) async {
      final built = await openShell(tester);

      await printWith(tester, scope: WebworkSerializeScope.subtree);
      expect(built.actions.printedHtml, contains('Chapter one'));
      expect(built.actions.printedHtml, contains('Section 1.1'));

      built.actions.printedHtml = null;
      await printWith(tester, scope: WebworkSerializeScope.thisPage);
      expect(built.actions.printedHtml, isNot(contains('Chapter one')));
      expect(built.actions.printedHtml, contains('Handbook'));
    });

    testWidgets(
        'WONEPRPC20-13: the HTML target writes one standalone file, named for '
        'the section [0918]', (tester) async {
      final built = await openShell(tester);
      await printWith(tester, target: WebworkPrintTarget.htmlFile);

      expect(built.actions.savedName, 'Handbook.html');
      expect(built.actions.savedHtml, startsWith('<!DOCTYPE html>'));
      expect(built.actions.savedHtml, contains('<style>'));
      expect(built.actions.savedHtml, isNot(contains('<link')));
      // The other target was not also fired: one confirm, one artifact.
      expect(built.actions.printedHtml, isNull);
      expect(find.byKey(const Key('webwork-print-done')), findsOneWidget);
    });

    testWidgets(
        'WONEPRPC20-14: the chrome switches reach the rendering [0918]',
        (tester) async {
      final built = await openShell(tester);
      await tester.tap(find.byKey(const Key('webwork-action-print')));
      await tester.pumpAndSettle();
      for (final key in const [
        'webwork-print-chrome-title',
        'webwork-print-chrome-pages',
        'webwork-print-chrome-date',
      ]) {
        // The dialog is `scrollable: true` and taller than an 800×600 test
        // window, which is a real desktop size — so the test scrolls exactly
        // as a user would rather than pretending the window is bigger.
        await tester.ensureVisible(find.byKey(Key(key)));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(find.byKey(const Key('webwork-print-confirm')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-print-confirm')));
      await tester.pumpAndSettle();

      final html = built.actions.printedHtml!;
      final body = html.substring(html.indexOf('<body>'));
      expect(body, isNot(contains('<header class="webwork-running-head">')));
      expect(body, isNot(contains('<footer class="webwork-running-foot"')));
      expect(html, isNot(contains('@bottom-right')));
    });
  });

  group('S22 — the dialog offers what the host can reach', () {
    testWidgets(
        'WONEPRPC20-15: a host that cannot write files offers only the printer '
        '[0918]', (tester) async {
      await openShell(tester, canWrite: false);
      await tester.tap(find.byKey(const Key('webwork-action-print')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-print-target-printer')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-print-target-htmlFile')),
          findsNothing);
    });

    testWidgets(
        'WONEPRPC20-16: a host that can do neither says so instead of opening '
        'an empty dialog [0918]', (tester) async {
      await openShell(tester, canPrint: false, canWrite: false);
      await tester.tap(find.byKey(const Key('webwork-action-print')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-print-notice')), findsOneWidget);
      expect(find.byKey(const Key('webwork-print')), findsNothing);
    });

    testWidgets(
        'WONEQR55-UI-5: the flow reads core\'s availability report — the '
        'notice gives the report\'s reasons [1005]', (tester) async {
      await openShell(tester, canPrint: false, canWrite: false);
      await tester.tap(find.byKey(const Key('webwork-action-print')));
      await tester.pumpAndSettle();

      final report = WebworkExportBackendAvailability.forPrint(
          canPrint: false, canWriteFiles: false);
      for (final line in report.targets.values) {
        expect(find.textContaining(line.reason!), findsOneWidget,
            reason: 'S22: the reason is the report\'s, not the dialog\'s');
      }
    });
  });

  group('§8 reachable at any node', () {
    testWidgets(
        'WONEPRPC20-17: the tree\'s context menu prints the row, not the '
        'active tab [0918]', (tester) async {
      // The active tab is the root; the row right-clicked is a grandchild.
      // A flow that ignored the id would print the whole handbook — and would
      // pass every assertion that only looked at "something was printed".
      final built = await openShell(tester);
      final row = find.descendant(
        of: find.byKey(const Key('webwork-explorer')),
        matching: find.text('Section 1.1'),
      );
      expect(row, findsOneWidget);
      await tester.tapAt(tester.getCenter(row), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-tree-print')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-print-confirm')));
      await tester.pumpAndSettle();

      expect(built.actions.printedTitle, 'Section 1.1');
      // Asserted on the *pages*, not on the text: §8's header is the document
      // title plus the section path, so every ancestor's name is legitimately
      // in the output even when its content is not. `data-section` is the one
      // marker that says a section was rendered.
      expect(built.actions.printedHtml, contains('data-section="$_idSection"'));
      expect(built.actions.printedHtml, isNot(contains(_idChapter)));
      expect(built.actions.printedHtml, isNot(contains(_idRoot)));
      expect(built.actions.printedHtml, contains('Handbook › Chapter one'));
    });

    testWidgets(
        'WONEPRPC20-18: the same menu copies the row [0918]', (tester) async {
      final built = await openShell(tester);
      final row = find.descendant(
        of: find.byKey(const Key('webwork-explorer')),
        matching: find.text('Chapter one'),
      );
      await tester.tapAt(tester.getCenter(row), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-tree-copy-formatted')));
      await tester.pumpAndSettle();

      expect(built.actions.clipboardText, contains('Chapter one'));
      expect(built.actions.clipboardText, isNot(contains('Handbook')));
    });
  });

  group('§7 copy with formatting', () {
    testWidgets(
        'WONEPRPC20-19: both flavors are handed over, together, in one call '
        '[0918]', (tester) async {
      final built = await openShell(tester);
      await tester.tap(find.byKey(const Key('webwork-action-copy-formatted')));
      await tester.pumpAndSettle();

      // One call, because a clipboard is last-writer-wins: two placements are
      // a race whose loser is whichever flavor the paste target prefers.
      expect(built.actions.clipboardCalls, 1);
      expect(built.actions.clipboardHtml, contains('<h1>Handbook</h1>'));
      expect(built.actions.clipboardHtml, isNot(contains('<!DOCTYPE')));
      expect(built.actions.clipboardText, contains('# Handbook'));
      // The same walk fed both: everything in one is in the other.
      for (final headline in ['Handbook', 'Chapter one', 'Section 1.1']) {
        expect(built.actions.clipboardHtml, contains(headline));
        expect(built.actions.clipboardText, contains(headline));
      }
      expect(find.byKey(const Key('webwork-copy-formatted-done')),
          findsOneWidget);
    });

    testWidgets(
        'WONEPRPC20-20: a host that could only place plain text says so [0918]',
        (tester) async {
      final built = await openShell(tester);
      built.actions.placement = TomClipboardPlacement.plainTextOnly;
      await tester.tap(find.byKey(const Key('webwork-action-copy-formatted')));
      await tester.pumpAndSettle();

      // Named rather than hidden: an unformatted paste is otherwise
      // indistinguishable from the feature being broken.
      expect(
        find.textContaining('plain text'),
        findsOneWidget,
      );
    });
  });
}
