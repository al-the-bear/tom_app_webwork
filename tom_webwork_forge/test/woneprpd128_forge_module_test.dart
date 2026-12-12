/// woneprpd128 — D12 §4: `WebworkForgeModule` registers Webwork with a real
/// Forge shell, opens a Webwork document into it, and contributes its
/// actions, shortcuts, views, status item and config panel.
///
/// The shell is Forge's own `DefaultShellApi`; the documents are written to a
/// temporary directory by Webwork's own lifecycle, so what the module opens is
/// what a Forge user would open.
///
/// **Deadline.** Opening a document goes through the storage layer.
@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = 'd1280000-0000-4000-8000-000000000001';

WebworkDocument _doc() => WebworkDocument.of(
  rootId: _idRoot,
  sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
    ),
  ],
);

/// A Forge shell with the module registered and activated, over documents
/// written to [dir].
({DefaultShellApi shell, WebworkForgeModule module}) _shell() {
  final shell = DefaultShellApi.withDefaults(
    fileSystemSeed: const {},
    appName: 'forge',
    navigatorKey: GlobalKey<NavigatorState>(),
  );
  final module = WebworkForgeModule();
  (shell.modules as DefaultModuleRegistry).register(module);
  module.activate(shell);
  return (shell: shell, module: module);
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 50));

/// [name] in [dir], with the host's separator: the locator the module
/// derives from a `file:` URI it is handed (`Uri.toFilePath`), so a key
/// registered under it and a document opened through the URI are one locator
/// on Windows too.
String _in(Directory dir, String name) =>
    '${dir.path}${Platform.pathSeparator}$name';

void main() {
  late Directory dir;
  late String zip, bundle;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    dir = Directory.systemTemp.createTempSync('woneprpd128');
    zip = _in(dir, 'handbook.webwork.zip');
    bundle = _in(dir, 'notes.webwork');
    final app = webworkForgeDefaultApp(WebworkForgeHosting.fresh());
    for (final locator in [zip, bundle]) {
      await app.lifecycle.save(
        WebworkOpenDocument(locator: locator, document: _doc()),
      );
    }
    app.dispose();
    File(
      '${dir.path}/passwords.kdbx',
    ).writeAsBytesSync(const [3, 0xD9, 0xA2, 0x9A]);
  });

  tearDownAll(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  group('WONEPRPD128 contributions', () {
    test('WONEPRPD128-1: the module declares its actions, shortcuts, context '
        'menus, views, status item and config panel [0930]', () {
      final module = WebworkForgeModule();
      expect(module.displayName, 'Webwork');
      expect(
        module.editors,
        isEmpty,
        reason: 'documents open through openUri, one editor per document',
      );
      expect(
        module.actions.map((a) => a.id),
        containsAll([
          'webwork.openDocument',
          'webwork.openBundle',
          'webwork.extract',
          'webwork.inline',
          'webwork.insertReference',
          'webwork.showConflicts',
        ]),
      );
      final keys = {for (final b in module.shortcuts) b.action.id: b.key};
      expect(
        keys['webwork.extract'],
        const ForgeShortcutKey(
          key: LogicalKeyboardKey.keyE,
          primaryModifier: true,
          alt: true,
        ),
      );
      expect(
        keys.keys,
        containsAll([
          'webwork.openDocument',
          'webwork.inline',
          'webwork.insertReference',
        ]),
      );
      // woneqr50 item 3 / woneqrb13: every shared action, generated from the
      // table, once per kind of place it is offered at; and woneqr28's D5
      // §7/§8 and D9 §6.2 host commands on the editor-reported kinds.
      expect(module.contextMenus.map((c) => c.actionId).toSet(), {
        for (final action in webworkActions) action.id,
        'webwork.print',
        'webwork.copyFormatted',
        'webwork.exportICalendar',
        // wonecmpc31: a section as a Forge tab of its own.
        'webwork.openSectionTab',
      });
      for (final action in webworkActions) {
        expect(
          {
            for (final c in module.contextMenus)
              if (c.actionId == action.id) c.targetKind,
          },
          {for (final kind in action.focuses) webworkForgeTargetKind(kind)},
          reason: action.id,
        );
      }
      expect(
        module.views.map((v) => v.title.value),
        contains('Webwork Search'),
        reason: 'cross-document search is a module view (§3.2)',
      );
      // wonecmpc31: Explorer, Search, Outline, Categories, Boards, AI Trail,
      // Collaboration; and the status line's sync, annotation and AI
      // indicators beside the active-document item.
      expect(module.views, hasLength(7));
      expect(module.statusBarItems, hasLength(4));
      expect(module.configPanels.single.priority, greaterThanOrEqualTo(100));
    });

    test('WONEPRPD128-2: registering puts the actions and their shortcuts in '
        'the shell [0930]', () {
      final h = _shell();
      addTearDown(h.module.deactivate);
      final registry = h.shell.actionRegistry as DefaultActionRegistry;
      expect(registry.getAction('webwork.extract'), isNotNull);
      expect(registry.getAction('webwork.openDocument'), isNotNull);
    });
  });

  group('WONEPRPD128 opening a document', () {
    test('WONEPRPD128-3: a zip and a folder bundle open as Forge editors '
        'over the one session state, each showing its own document '
        '[0930] [1104]', () async {
      final h = _shell();
      addTearDown(h.module.deactivate);

      h.shell.layout.openFile(Uri.file(zip));
      h.shell.layout.openFile(Uri.directory(bundle));
      for (var i = 0; i < 40 && h.module.openEditors.length < 2; i++) {
        await _settle();
      }
      final opened = h.shell.systemState.openEditors
          .whereType<ForgeWebworkEditor>()
          .toList();
      expect(opened.map((e) => e.documentLocator), containsAll([zip, bundle]));
      expect(
        identical(opened.first.app, opened.last.app),
        isTrue,
        reason: 'one session state, so the views span both documents',
      );
      expect(identical(opened.first.app, h.module.app), isTrue);
      expect(
        h.module.app!.workspace.documents.keys,
        containsAll([zip, bundle]),
      );
      expect(
        opened.map((e) => e.documentLocator).toSet(),
        {zip, bundle},
        reason: 'each editor shows its own document',
      );
      expect(h.module.activeEditor.value, isNotNull);
      await _settle();
      expect(h.shell.systemState.activeEditor, isA<ForgeWebworkEditor>());
    });

    test(
      'WONEPRPD128-4: a plain KeePass database is not claimed [0930]',
      () async {
        final h = _shell();
        addTearDown(h.module.deactivate);
        expect(
          h.module.openUri(Uri.file('${dir.path}/passwords.kdbx')),
          isFalse,
        );
        expect(h.module.openUri(Uri.file('${dir.path}/notes.md')), isFalse);
        expect(h.module.openEditors, isEmpty);
      },
    );

    test('WONEPRPD128-5: closing the tab releases the document and its state '
        '[0930]', () async {
      final h = _shell();
      addTearDown(h.module.deactivate);
      final editor = (await h.module.openDocument(zip))!;
      expect(h.module.openEditors.keys, [zip]);
      (h.shell.layout as DefaultLayoutController).closeEditor(editor);
      await _settle();
      expect(h.module.openEditors, isEmpty);
      expect(h.module.activeEditor.value, isNull);
    });

    test(
      'WONEPRPD128-6: opening twice activates the same editor [0930]',
      () async {
        final h = _shell();
        addTearDown(h.module.deactivate);
        final first = await h.module.openDocument(zip);
        final second = await h.module.openDocument(zip);
        expect(identical(first, second), isTrue);
      },
    );
  });

  group('WONEPRPD128 what renders', () {
    testWidgets('WONEPRPD128-7: the config panel and a view follow the active '
        'document [0930]', (tester) async {
      final h = (await tester.runAsync(() async => _shell()))!;
      addTearDown(h.module.deactivate);
      final panel = h.module.configPanels.single;
      final search = h.module.views.firstWhere(
        (v) => v.title.value == 'Webwork Search',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                Expanded(child: Builder(builder: panel.builder)),
                Expanded(child: Builder(builder: search.buildMain)),
              ],
            ),
          ),
        ),
      );
      expect(
        find.text('Open a Webwork document to see its settings.'),
        findsOneWidget,
      );
      expect(find.text('No Webwork document is open.'), findsOneWidget);

      await tester.runAsync(() async {
        await h.module.openDocument(zip);
        await _settle();
      });
      await tester.pumpAndSettle();
      expect(find.byType(WebworkSettingsPanel), findsOneWidget);
      expect(find.byType(WebworkSearchPanel), findsOneWidget);
    });

    testWidgets('WONEPRPD128-8: the structural actions are enabled only while '
        'the editor is on screen [0930]', (tester) async {
      final h = (await tester.runAsync(() async => _shell()))!;
      addTearDown(h.module.deactivate);
      final editor = (await tester.runAsync(() => h.module.openDocument(zip)))!;
      await tester.runAsync(_settle);
      expect(
        h.module.sharedAction('webwork.insertReference').isEnabled(),
        isFalse,
        reason: 'no rendering to raise the dialog from',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: Builder(builder: editor.buildMain)),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        h.module.sharedAction('webwork.insertReference').isEnabled(),
        isTrue,
      );
      // woneqr50 item 3: the standalone predicates, not "an editor is on
      // screen" alone — a root that embeds nothing has nothing to inline.
      expect(h.module.sharedAction('webwork.inline').isEnabled(), isFalse);
    });
  });
}
