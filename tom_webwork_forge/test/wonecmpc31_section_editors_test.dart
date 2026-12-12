/// wonecmpc31 — D37 §2.3: Webwork's editors and views as generic Forge
/// editors and views, in any Forge application's panels.
///
/// A section opens as a Forge tab of its own (`ForgeWebworkSectionEditor`,
/// URI `<locator>#<sectionId>`) beside its document's tab, sharing the
/// document's one history: undo, redo, dirty and save act on the document.
/// The module contributes the Categories and AI Trail views beside the
/// others, the status line's background indicators as status-bar items and
/// the formatting group as Forge actions.
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_editors_shared/tom_editors_shared.dart'
    show StandardEditingActions;
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_ui_testing/tom_ui_testing.dart';
import 'package:tom_test_support/roots.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _locator = 'mem:/vault/harbour.webwork.zip';
const _moved = 'mem:/vault/harbour-copy.webwork.zip';
const _root = 'c3100000-0000-4000-8000-000000000001';
const _text = 'c3100000-0000-4000-8000-000000000002';
const _notes = 'c3100000-0000-4000-8000-000000000003';

WebworkDocument _doc() => WebworkDocument.of(
  rootId: _root,
  sections: [
    WebworkSection(
      id: _root,
      headline: 'Harbour',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: _text)),
        WebworkChild(ref: WebworkRef(sectionId: _notes)),
      ],
    ),
    WebworkSection(
      id: _text,
      headline: 'Arrivals',
      type: WebworkSectionType.text,
      content: const {
        'blocks': [
          {
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'Ships come in at dawn.'},
              ],
            },
          },
        ],
      },
    ),
    WebworkSection(
      id: _notes,
      headline: 'Notes',
      type: WebworkSectionType.text,
    ),
  ],
);

class _Hosted {
  _Hosted(this.shell, this.module, this.navigatorKey);

  final DefaultShellApi shell;
  final WebworkForgeModule module;
  final GlobalKey<NavigatorState> navigatorKey;

  WebworkAppState get app => module.app!;

  static _Hosted create(WidgetTester tester) {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final navigatorKey = GlobalKey<NavigatorState>();
    final shell = DefaultShellApi.withDefaults(
      fileSystemSeed: const {},
      appName: 'wonecmpc31',
      navigatorKey: navigatorKey,
    );
    final module = WebworkForgeModule(navigatorKey: navigatorKey);
    module.activate(shell);
    (shell.modules as DefaultModuleRegistry).register(module);
    shell.applications.add(
      ForgeApplication(
        id: 'panels',
        title: 'Forge',
        layout: const PanelLayout(middlePanels: [MiddlePanelConfig()]),
      ),
      // The module's Webwork full-screen application was added first; the
      // Forge tabs live in this panel application.
      activate: true,
    );
    module.hostOpened(WebworkOpenDocument(locator: _locator, document: _doc()));
    return _Hosted(shell, module, navigatorKey);
  }

  Widget widget() => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: webworkLightTheme(),
    navigatorKey: navigatorKey,
    home: ForgeShellScaffold(
      shell: shell,
      layoutController: shell.layout as DefaultLayoutController,
      systemState: shell.systemState as DefaultSystemState,
      statusBarController: shell.statusBar,
      notificationManager: shell.notifications as DefaultNotificationManager,
    ),
  );

  /// Releases the module inside the test body: its sync loop holds a timer,
  /// which the binding checks for before any tear-down runs.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    module.deactivate();
    await tester.pump(const Duration(seconds: 1));
  }
}

/// A rich-text body that records what it was told.
class _Sink extends ChangeNotifier implements WebworkRichTextCommandSink {
  final List<WebworkRichTextCommand> applied = [];

  @override
  WebworkRichTextState get state => WebworkRichTextState.none;

  @override
  bool supports(WebworkRichTextCommand command) => command is WebworkToggleMark;

  @override
  Future<void> apply(WebworkRichTextCommand command) async =>
      applied.add(command);
}

void main() {
  testWidgets(
    'WONECMPC31-1: a section opens as a Forge tab of its own — its URI, '
    'title and body — and the open-in-tab action opens the focused one '
    '[1104]',
    (tester) async {
      final hosted = _Hosted.create(tester);
      await tester.pumpWidget(hosted.widget());
      await tester.pumpAndSettle();

      final editor = (await hosted.module.openSection(_locator, _text))!;
      await tester.pumpAndSettle();
      expect(editor.uri.toString(), '$_locator#$_text');
      expect(editor.title.value, 'Arrivals');
      expect(editor.titleExtension.value, 'harbour.webwork.zip');
      expect(hosted.module.openSectionEditors.keys, [(_locator, _text)]);
      expect(hosted.shell.systemState.openEditors, contains(editor));
      expect(hosted.shell.systemState.activeEditor, same(editor));
      expect(
        find.text('Ships come in at dawn.', findRichText: true),
        findsWidgets,
      );
      // Opening it again activates the same tab.
      expect(await hosted.module.openSection(_locator, _text), same(editor));
      expect(await hosted.module.openSection(_locator, 'no-such'), isNull);

      // From the document's tab, the focused section opens in its own.
      final document = hosted.module.openEditors[_locator]!;
      hosted.app.workspace.openSection(locator: _locator, sectionId: _notes);
      (hosted.shell.layout as DefaultLayoutController).openEditor(
        document,
        document.uri,
      );
      await tester.pumpAndSettle();
      expect(hosted.module.openSectionTabAction.isEnabled(), isTrue);
      await hosted.module.openSectionTabAction.execute(const {});
      await tester.pumpAndSettle();
      expect(
        hosted.module.openSectionEditors.keys,
        containsAll([(_locator, _text), (_locator, _notes)]),
      );

      await hosted.close(tester);
    },
  );

  testWidgets(
    'WONECMPC31-2: the section tab shares the document\'s history — undo, '
    'redo and dirty act on the document, and nothing is handed to Forge '
    '[1104]',
    (tester) async {
      final hosted = _Hosted.create(tester);
      await tester.pumpWidget(hosted.widget());
      await tester.pumpAndSettle();
      final section = (await hosted.module.openSection(_locator, _text))!;
      final document = hosted.module.openEditors[_locator]!;
      await tester.pumpAndSettle();
      expect(identical(section.undoStack, document.undoStack), isTrue);

      final model = hosted.app.workspace.documentAt(_locator)!;
      model.markClean();
      hosted.app.workspace.documentSaved(_locator);
      model.updateHeadline(_text, 'Arrivals and departures');
      await tester.pumpAndSettle();
      expect(section.title.value, 'Arrivals and departures');
      expect(section.isDirty.value, isTrue);
      expect(document.isDirty.value, isTrue);

      expect(
        section.supportedActionIds,
        containsAll([
          StandardEditingActions.undoActionId,
          StandardEditingActions.redoActionId,
          StandardEditingActions.saveActionId,
        ]),
      );
      expect(
        section.executeAction(StandardEditingActions.undoActionId),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(model.sections[_text]!.headline, 'Arrivals');
      expect(section.isDirty.value, isFalse, reason: 'back at the save');
      expect(document.isDirty.value, isFalse);
      expect(
        section.executeAction(StandardEditingActions.redoActionId),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(document.isDirty.value, isTrue);

      expect(section.getUndoHistoryMetadata(), isNull, reason: 'D2 §7');
      expect(section.getContent(), isNull);

      // The view state: the view mode and the selected block, ids only.
      section.viewMode = WebworkViewMode.source;
      hosted.app.setBlockSelection(
        const WebworkBlockSelection(
          documentLocator: _locator,
          sectionId: _text,
          blockId: 'b1',
        ),
      );
      final state = section.saveState()!;
      expect(state['viewMode'], 'source');
      expect(state['block'], 'b1');
      section.viewMode = WebworkViewMode.rendered;
      hosted.app.setBlockSelection(null);
      section.restoreState(state);
      expect(section.viewMode, WebworkViewMode.source);
      expect(hosted.app.blockSelection?.blockId, 'b1');

      await hosted.close(tester);
    },
  );

  testWidgets(
    'WONECMPC31-3: closing the section tab leaves the document; a Save as '
    'moves the section tab with its view mode; closing the document closes '
    'it [1104]',
    (tester) async {
      final hosted = _Hosted.create(tester);
      await tester.pumpWidget(hosted.widget());
      await tester.pumpAndSettle();
      final layout = hosted.shell.layout as DefaultLayoutController;

      final first = (await hosted.module.openSection(_locator, _text))!;
      await tester.pumpAndSettle();
      layout.closeEditor(first);
      await tester.pumpAndSettle();
      expect(hosted.module.openSectionEditors, isEmpty);
      expect(hosted.app.workspace.documents.keys, [_locator]);

      final section = (await hosted.module.openSection(_locator, _text))!;
      section.viewMode = WebworkViewMode.split;
      await tester.pumpAndSettle();
      hosted.app.relocateDocument(
        _locator,
        WebworkOpenDocument(
          locator: _moved,
          document: hosted.app.workspace.documentAt(_locator)!,
        ),
      );
      await tester.pumpAndSettle();
      expect(hosted.module.openSectionEditors.keys, [(_moved, _text)]);
      final moved = hosted.module.openSectionEditors[(_moved, _text)]!;
      expect(moved.viewMode, WebworkViewMode.split);
      expect(hosted.shell.systemState.openEditors, isNot(contains(section)));

      hosted.app.workspace.closeDocument(_moved);
      await tester.pumpAndSettle();
      expect(hosted.module.openSectionEditors, isEmpty);
      expect(hosted.shell.systemState.openEditors, isNot(contains(moved)));

      await hosted.close(tester);
    },
  );

  testWidgets(
    'WONECMPC31-4: the views include Categories and the AI trail, the '
    'status line\'s indicators are status-bar items, and the formatting '
    'group is Forge actions sent to the focused body [1104]',
    (tester) async {
      final hosted = _Hosted.create(tester);
      final titles = hosted.module.views.map((v) => v.title.value).toList();
      expect(titles, [
        'Webwork Explorer',
        'Webwork Search',
        'Webwork Outline',
        'Webwork Categories',
        'Webwork Boards',
        'Webwork AI Trail',
        'Webwork Collaboration',
      ]);
      for (final title in ['Webwork Categories', 'Webwork AI Trail']) {
        final view = hosted.module.views.firstWhere(
          (v) => v.title.value == title,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: Builder(builder: view.buildMain)),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: title);
      }
      expect(
        find.byType(WebworkCategoriesPanel),
        findsNothing,
        reason: 'the last view drawn is the trail',
      );

      // The status line's indicators: an item each, shown while it has
      // something to say. With no AI transport configured AI is silent, as
      // the standalone status line is (D13 §8), and nothing is unsynced yet.
      expect(hosted.module.statusBarItems, hasLength(4));
      for (final item in hosted.module.statusBarItems.skip(1)) {
        expect(
          item.isActive(hosted.shell.systemState),
          item.text.value.isNotEmpty,
        );
      }
      expect(hosted.module.statusBarItems[3].text.value, isEmpty);

      // Formatting, through the focused body.
      expect(hosted.module.formattingActions.map((a) => a.id).toList(), [
        for (final f in webworkFormattingActions) f.id,
      ]);
      await tester.pumpWidget(hosted.widget());
      await tester.pumpAndSettle();
      await hosted.module.openSection(_locator, _notes);
      await tester.pumpAndSettle();
      final sink = _Sink();
      hosted.app.richText.register(sink, locator: _locator, sectionId: _notes);
      ForgeAction format(String id) =>
          hosted.module.formattingActions.firstWhere((a) => a.id == id);
      expect(format('webwork.format.bold').isEnabled(), isTrue);
      expect(
        format('webwork.format.divider').isEnabled(),
        isFalse,
        reason: 'a body that cannot take it',
      );
      await format('webwork.format.bold').execute(const {});
      expect(sink.applied, hasLength(1));
      expect(
        (sink.applied.single as WebworkToggleMark).mark,
        WebworkRichTextMark.bold,
      );
      hosted.app.richText.withdraw(sink);
      expect(format('webwork.format.bold').isEnabled(), isFalse);

      await hosted.close(tester);
    },
  );

  test(
    'WONECMPC31-5: a `<locator>#<sectionId>` URI Forge hands the module opens '
    'that section as its own tab — how a section tab comes back [1104]',
    () async {
      final dir = tomWorkspaceZtmp().createTempSync('wonecmpc31-uri-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final bundle = '${dir.path}/harbour.webwork';
      final writer = webworkForgeDefaultApp(WebworkForgeHosting.fresh());
      await writer.lifecycle.save(
        WebworkOpenDocument(locator: bundle, document: _doc()),
      );
      writer.dispose();

      final shell = DefaultShellApi.withDefaults(
        fileSystemSeed: const {},
        appName: 'wonecmpc31-uri',
        navigatorKey: GlobalKey<NavigatorState>(),
      );
      final module = WebworkForgeModule();
      module.activate(shell);
      addTearDown(module.deactivate);
      expect(
        module.openUri(Uri.directory(bundle).replace(fragment: _text)),
        isTrue,
      );
      for (var i = 0; i < 40 && module.openSectionEditors.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final key = module.openSectionEditors.keys.single;
      expect(key.$2, _text);
      expect(
        module.openEditors.keys,
        [key.$1],
        reason: 'its document is open in the session, with its own tab',
      );
      expect(Directory(bundle).existsSync(), isTrue);
    },
  );

  group('WONECMPC31-G goldens', () {
    setUpAll(() async {
      await loadTomGoldenFonts();
      useTomTestlogComparator('test/wonecmpc31_section_editors_test.dart');
    });

    tomGoldenTestWidgets(
      'WONECMPC31-G1: a Webwork section as a Forge tab of its own in a panel '
          'application [1104]',
      'wonecmpc31_section_tab',
      (tester) async {
        final hosted = _Hosted.create(tester);
        await tester.pumpWidget(hosted.widget());
        await tester.pumpAndSettle();
        await hosted.module.openSection(_locator, _text);
        await tester.pumpAndSettle();
        // The whole Forge window: Forge's chrome is held to the contrast
        // rule too (qim_none-7, tom_forge quest). Its disabled toolbar
        // buttons are exempt, as WCAG exempts inactive components — and the
        // harness says that is why they were skipped.
        final window = find.byType(ForgeShellScaffold);
        final scan = tomContrastScan(tester, window);
        expect(scan.findings, isEmpty, reason: scan.findings.join('\n'));
        expect(scan.exempted, isNotEmpty,
            reason: 'the toolbar\'s disabled buttons are on show');
        for (final skipped in scan.exempted) {
          expect(skipped.reason, tomContrastDisabled, reason: '$skipped');
        }
        await expectTomShot(
          tester,
          shot: window,
          content: find.byType(WebworkSectionEditor),
          marker: 'Ships come in at dawn.',
          reason: 'the section body is drawn in its Forge tab',
          path: 'goldens/macos/wonecmpc31_section_tab.png',
        );
        await hosted.close(tester);
      },
    );
  }, skip: _goldensOffMacOs);
}

/// The goldens are baselined on macOS, with its fonts (`loadTomGoldenFonts`
/// reads the system's symbol face): elsewhere they are skipped, as CI's `:ui`
/// stage runs goldens on macOS only.
final Object _goldensOffMacOs = Platform.isMacOS
    ? false
    : 'the goldens are baselined on macOS only';
