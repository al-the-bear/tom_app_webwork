/// woneqrb12 — hosted in Forge, `forge.edit.undo` and the editor's own Ctrl-Z
/// act on the same stack.
///
/// D12 §3.1: undo and redo route to the D2 §7 stack and to nothing else. The
/// D6 editor used to answer Ctrl-Z from `appflowy_editor`'s own manager — a
/// second history beside the one `forge.edit.undo` reaches. Now its keys go
/// to the `WebworkHistoryCommandSink` the shell binds on the tab's context,
/// which is the same `WebworkAppState.undo` call `ForgeWebworkEditor` makes.
/// The body here is the production one (`registerWebworkContentViews`), so
/// this is the hosted half of what
/// `tom_webwork_documents/test/woneqrb12_one_undo_history_test.dart` proves
/// standalone. The entry on the stack is a model write rather than typing,
/// because this package may not name the editor package to type into it
/// (S26); that typing lands on the same stack is the documents suite's.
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
const _idRoot = 'b1200000-0000-4000-8000-000000000001';
const _idText = 'b1200000-0000-4000-8000-000000000002';

WebworkDocument _doc() => WebworkDocument.of(rootId: _idRoot, sections: [
      WebworkSection(
        id: _idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef(sectionId: _idText))],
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
  app.workspace.openDocument(
    WebworkOpenDocument(locator: _locator, document: _doc()),
  );
  app.workspace.openSection(locator: _locator, sectionId: _idText);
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
      home: Scaffold(body: Builder(builder: editor.buildMain)),
    ),
  );
  await tester.pumpAndSettle();
}

String _headline(WebworkAppState app) =>
    app.workspace.documents[_locator]!.sections[_idRoot]!.headline;

Future<void> _press(WidgetTester tester, {bool shift = false}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('WONEQRB12-F-1: forge.edit.undo and the editor\'s Ctrl-Z act on '
      'the same stack [1005]', (tester) async {
    final h = _hosted();
    addTearDown(h.editor.dispose);
    await _show(tester, h.editor);
    final stack = h.editor.undoStack!;

    // The keyboard in the body, and one entry on the document's stack.
    await tester.tap(
        find.textContaining('Hello world', findRichText: true).first);
    await tester.pumpAndSettle();
    expect(tomFocusedEditingSurface()?.kind,
        TomEditingSurfaceKind.richText);
    h.app.workspace.documents[_locator]!.updateHeadline(_idRoot, 'Renamed');
    await tester.pump();
    expect(_headline(h.app), 'Renamed');
    expect((stack.undoCount, stack.redoCount), (1, 0));

    // The editor's own key, then Forge's action: one stack.
    await _press(tester);
    expect(_headline(h.app), 'Root',
        reason: 'Ctrl-Z in the body reached the document\'s stack');
    expect((stack.undoCount, stack.redoCount), (0, 1));
    expect(h.editor.stateSnapshot.canRedo, isTrue);

    expect(h.editor.executeAction(StandardEditingActions.redoActionId), isTrue);
    await tester.pumpAndSettle();
    expect(_headline(h.app), 'Renamed');
    expect((stack.undoCount, stack.redoCount), (1, 0));

    expect(h.editor.executeAction(StandardEditingActions.undoActionId), isTrue);
    await tester.pumpAndSettle();
    expect(_headline(h.app), 'Root');
    expect((stack.undoCount, stack.redoCount), (0, 1));

    // The editor still has the keyboard, so its redo key reaches it, and the
    // entry Forge's action undid is what it redoes.
    expect(tomFocusedEditingSurface()?.kind,
        TomEditingSurfaceKind.richText);
    await _press(tester, shift: true);
    expect(_headline(h.app), 'Renamed');
    expect((stack.undoCount, stack.redoCount), (1, 0));
  });
}
