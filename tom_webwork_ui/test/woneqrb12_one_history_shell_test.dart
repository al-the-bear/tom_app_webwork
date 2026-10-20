/// woneqrb12 — a body's own undo key and the icon bar act on the same history.
///
/// D6 §4 as amended: a body built on an editor package keeps no history of its
/// own; its undo and redo keys go to the `WebworkHistoryCommandSink` the shell
/// binds on the tab's context, and that sink is the document's D2 §7 stack —
/// the one the icon bar's pair and the shell's Ctrl-Z drive. This file proves
/// the binding from the shell's side, with a body the shell may name (S26): a
/// fake rich-text body whose Ctrl-Z calls the sink. The real editor's half is
/// `tom_webwork_documents/test/woneqrb12_one_undo_history_test.dart`.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = 'b1200000-0000-4000-8000-000000000001';
const idText = 'b1200000-0000-4000-8000-000000000002';
const locator = 'a.webwork';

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
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: idText))],
    ),
    WebworkSection(id: idText, headline: 'Notes', type: WebworkSectionType.text),
  ]);
  d.markClean();
  return d;
}

/// A rich-text body as the shell sees one: it answers Ctrl-Z and
/// Ctrl-Shift-Z itself, from the sink its context carries, the way the D6
/// editor's replaced shortcuts do.
class Body extends StatelessWidget {
  const Body({super.key, required this.data, required this.node, this.onKey});

  final WebworkContentViewContext data;
  final FocusNode node;
  final VoidCallback? onKey;

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: node,
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent ||
              event.logicalKey != LogicalKeyboardKey.keyZ ||
              !HardwareKeyboard.instance.isControlPressed) {
            return KeyEventResult.ignored;
          }
          final history = data.history;
          if (history == null) return KeyEventResult.ignored;
          onKey?.call();
          unawaited(HardwareKeyboard.instance.isShiftPressed
              ? history.redo()
              : history.undo());
          return KeyEventResult.handled;
        },
        child: const Text('body'),
      );
}

Widget host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

Future<void> press(WidgetTester tester, {bool shift = false}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('WONEQRB12-UI-1: the icon bar\'s undo and the body\'s Ctrl-Z act '
      'on the same stack [1005]', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    final node = FocusNode();
    addTearDown(node.dispose);
    var bodyKeys = 0;
    WebworkContentViewContext? bound;
    state.registry.register(WebworkSectionType.text, (context, data) {
      bound = data;
      return Body(data: data, node: node, onKey: () => bodyKeys++);
    });
    await tester.pumpWidget(host(state));
    state.workspace.openDocument(
        WebworkOpenDocument(locator: locator, document: doc()));
    state.workspace.openSection(locator: locator, sectionId: idText);
    await tester.pumpAndSettle();

    expect(bound?.history, isNotNull,
        reason: 'a tab\'s body is handed the document\'s history');
    expect(bound!.embed(bound!.section).history, isNull,
        reason: 'an embedded rendering is not');
    final stack = state.undoFor(locator)!;
    final document = state.workspace.documents[locator]!;

    document.updateHeadline(idRoot, 'Edited');
    await tester.pump();
    expect((stack.undoCount, stack.redoCount), (1, 0));

    // The body's own key.
    node.requestFocus();
    await tester.pump();
    await press(tester);
    expect(bodyKeys, 1, reason: 'the body answered the key itself');
    expect(document.root.headline, 'Root');
    expect((stack.undoCount, stack.redoCount), (0, 1),
        reason: 'the entry moved on the one stack');

    // The icon bar's redo, on the same stack.
    await tester.tap(find.byKey(const Key('webwork-action-redo')));
    await tester.pumpAndSettle();
    expect(document.root.headline, 'Edited');
    expect((stack.undoCount, stack.redoCount), (1, 0));

    // The icon bar's undo, then the body's Ctrl-Shift-Z.
    await tester.tap(find.byKey(const Key('webwork-action-undo')));
    await tester.pumpAndSettle();
    expect(document.root.headline, 'Root');
    expect((stack.undoCount, stack.redoCount), (0, 1));

    node.requestFocus();
    await tester.pump();
    await press(tester, shift: true);
    expect(bodyKeys, 2);
    expect(document.root.headline, 'Edited');
    expect((stack.undoCount, stack.redoCount), (1, 0));
    expect(bound!.history!.canUndo, isTrue);
    expect(bound!.history!.canRedo, isFalse);
  });

  test('WONEQRB12-UI-2: the sink is the open document\'s stack, and none for '
      'a locator that is not open [1005]', () async {
    final state = buildState();
    addTearDown(state.dispose);
    expect(state.historyFor(locator), isNull);
    state.workspace.openDocument(
        WebworkOpenDocument(locator: locator, document: doc()));
    final history = state.historyFor(locator)!;
    final document = state.workspace.documents[locator]!;
    expect(history.canUndo, isFalse);
    document.updateHeadline(idRoot, 'Edited');
    expect(history.canUndo, isTrue);
    await history.undo();
    expect(document.root.headline, 'Root');
    expect(history.canRedo, isTrue);
    expect(state.undoFor(locator)!.redoCount, 1);
    await history.redo();
    expect(document.root.headline, 'Edited');
  });
}
