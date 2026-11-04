/// woneprpd127 — D12 §3.1/§3.2: what the editor offers depends on what the
/// keyboard is in, read from the real focus.
///
/// The rich-text body and the cell editor are the production ones — the same
/// `registerWebworkContentViews` both composition roots call — and focus is
/// given by tapping them. The password state is a text field marked as a
/// password surface: the D10 editor is not built, and what is under test is
/// that a password surface never gets the clipboard set.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_editors_shared/tom_editors_shared.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';

const _locator = 'mem:/vault/doc.webwork.zip';
const _idRoot = 'd1270000-0000-4000-8000-000000000001';
const _idText = 'd1270000-0000-4000-8000-000000000002';
const _idSheet = 'd1270000-0000-4000-8000-000000000003';
const _idSecret = 'd1270000-0000-4000-8000-000000000004';

const _clipboardSet = {
  StandardEditingActions.cutActionId,
  StandardEditingActions.copyActionId,
  StandardEditingActions.pasteActionId,
  StandardEditingActions.selectAllActionId,
};
const _structural = {
  StandardEditingActions.undoActionId,
  StandardEditingActions.redoActionId,
  StandardEditingActions.saveActionId,
};

WebworkDocument _doc() => WebworkDocument.of(rootId: _idRoot, sections: [
  WebworkSection(
    id: _idRoot,
    headline: 'Root',
    type: WebworkSectionType.container,
    children: const [
      WebworkChild(ref: WebworkRef(sectionId: _idText)),
      WebworkChild(ref: WebworkRef(sectionId: _idSheet)),
      WebworkChild(ref: WebworkRef(sectionId: _idSecret)),
    ],
  ),
  WebworkSection(
    id: _idText,
    headline: 'Notes',
    type: WebworkSectionType.text,
    content: const {
      'blocks': [
        {
          'type': 'paragraph',
          'data': {
            'delta': [
              {'insert': 'Hello world'},
            ],
          },
        },
      ],
    },
  ),
  WebworkSection(
    id: _idSheet,
    headline: 'Numbers',
    type: WebworkSectionType.spreadsheet,
    content: const {
      'columns': [
        {'key': 'A'},
      ],
      'cells': {
        'A1': {'value': 'forty-two'},
      },
    },
  ),
  WebworkSection(
    id: _idSecret,
    headline: 'Vault',
    type: WebworkSectionType.password,
  ),
]);

({WebworkAppState app, ForgeWebworkEditor editor}) _hosted() {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
    keys: keys,
  );
  registerWebworkContentViews(app);
  // The password body: a field the host must treat as a password surface.
  app.registry.register(
    WebworkSectionType.password,
    (context, data) => TomEditingSurface(
      kind: TomEditingSurfaceKind.password,
      perform: tomPerformFocusedTextCommand,
      child: const TextField(key: Key('password-field')),
    ),
  );
  app.workspace.openDocument(
    WebworkOpenDocument(locator: _locator, document: _doc()),
  );
  return (
    app: app,
    editor: ForgeWebworkEditor(app: app, documentLocator: _locator),
  );
}

Future<void> _show(WidgetTester tester, ForgeWebworkEditor editor) async {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            const TextField(key: Key('outside')),
            Expanded(child: Builder(builder: editor.buildMain)),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Records what reaches the platform clipboard.
List<String> _captureClipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      if (call.method == 'Clipboard.getData') return {'text': ''};
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return copied;
}

/// Undo still reaches the D2 stack: a model edit, then the Forge undo action.
Future<void> _undoReachesD2(
  WidgetTester tester,
  WebworkAppState app,
  ForgeWebworkEditor editor,
) async {
  final document = app.workspace.documents[_locator]!;
  final before = document.sections[_idRoot]!.headline;
  document.updateHeadline(_idRoot, 'Renamed');
  await tester.pump();
  expect(editor.executeAction(StandardEditingActions.undoActionId), isTrue);
  await tester.pumpAndSettle();
  expect(
    document.sections[_idRoot]!.headline,
    before,
    reason: 'forge.edit.undo reached the D2 stack in this focus state',
  );
}

void main() {
  group('WONEPRPD127 the action set follows the focus', () {
    testWidgets('WONEPRPD127-1: structural focus offers undo, redo and save '
        'only [0930]', (tester) async {
      final h = _hosted();
      addTearDown(h.editor.dispose);
      await _show(tester, h.editor);
      expect(h.editor.supportedActionIds, _structural);
      expect(h.editor.capabilities.supportsClipboard, isFalse);

      // Focus elsewhere in the window is not this editor's.
      await tester.tap(find.byKey(const Key('outside')));
      await tester.pump();
      expect(h.editor.supportedActionIds, _structural);
      await _undoReachesD2(tester, h.app, h.editor);
    });

    testWidgets('WONEPRPD127-2: a rich-text body adds the clipboard set, and '
        'it performs [0930]', (tester) async {
      final h = _hosted();
      addTearDown(h.editor.dispose);
      h.app.workspace.openSection(locator: _locator, sectionId: _idText);
      final copied = _captureClipboard(tester);
      await _show(tester, h.editor);

      await tester.tap(find.textContaining('Hello world', findRichText: true).first);
      await tester.pumpAndSettle();
      expect(h.editor.supportedActionIds, {..._structural, ..._clipboardSet});
      expect(h.editor.capabilities.supportsClipboard, isTrue);
      expect(h.editor.capabilities.hasTextBuffer, isFalse);
      expect(
        h.editor.isActionEnabled(StandardEditingActions.copyActionId),
        isTrue,
      );

      expect(
        h.editor.executeAction(StandardEditingActions.selectAllActionId),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(
        h.editor.executeAction(StandardEditingActions.copyActionId),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(
        copied.join(),
        contains('Hello world'),
        reason: "the editor's own copy put the body on the clipboard",
      );
      await _undoReachesD2(tester, h.app, h.editor);
    });

    testWidgets('WONEPRPD127-3: a cell editor adds the clipboard set; the grid '
        'itself does not [0930]', (tester) async {
      final h = _hosted();
      addTearDown(h.editor.dispose);
      h.app.workspace.openSection(locator: _locator, sectionId: _idSheet);
      final copied = _captureClipboard(tester);
      await _show(tester, h.editor);

      // The grid's rendered cell, not the formula bar: since woneqr43 the
      // bar echoes the selected cell's source in an editable field, so after
      // the first tap the same text is on screen twice. The cell is the one
      // drawn as a `Text`; the bar's copy is an `EditableText`.
      final cell = find.byWidgetPredicate(
        (widget) => widget is Text && widget.data == 'forty-two',
      );
      await tester.tap(cell);
      await tester.pumpAndSettle();
      expect(
        h.editor.supportedActionIds,
        _structural,
        reason: 'a selected cell is the grid, not a text field',
      );

      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(cell);
      await tester.pumpAndSettle();
      expect(
        find.byType(EditableText),
        findsWidgets,
        reason: 'the second tap opened the cell editor',
      );
      expect(h.editor.supportedActionIds, {..._structural, ..._clipboardSet});

      expect(
        h.editor.executeAction(StandardEditingActions.selectAllActionId),
        isTrue,
      );
      await tester.pump();
      expect(
        h.editor.executeAction(StandardEditingActions.copyActionId),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(copied, contains('forty-two'));
      await _undoReachesD2(tester, h.app, h.editor);
    });

    testWidgets('WONEPRPD127-4: a password field never gets the clipboard set '
        '[0930]', (tester) async {
      final h = _hosted();
      addTearDown(h.editor.dispose);
      h.app.workspace.openSection(locator: _locator, sectionId: _idSecret);
      await _show(tester, h.editor);

      await tester.tap(find.byKey(const Key('password-field')));
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.context, isNotNull);
      expect(h.editor.supportedActionIds, _structural);
      expect(h.editor.capabilities.supportsClipboard, isFalse);
      expect(
        h.editor.executeAction(StandardEditingActions.copyActionId),
        isFalse,
      );
      await _undoReachesD2(tester, h.app, h.editor);
    });
  });
}
