/// woneqrb12 — the text editor has one undo history: the document's.
///
/// `appflowy_editor` records every transaction on an `UndoManager` of its own
/// and answers Cmd/Ctrl+Z from it. Beside the shell's per-document
/// `WebworkUndoStack` (D2 §7) that is a second history, and woneqr44 showed
/// what a second history costs: an embed block deleted and then undone from
/// the package's record came back without its child slot, because the slot
/// removal lives in the shell's group (D6 §3.3). So the editor's state records
/// nothing (`WebworkEditorState`), and its undo and redo keys go to the
/// `WebworkHistoryCommandSink` the shell binds on the context (D6 §4).
///
/// What this file proves:
///
/// - the package's undo and redo shortcuts are gone from the editor, and the
///   package's manager stays empty however much is typed;
/// - Ctrl-Z after deleting an embed restores block **and** slot in one step;
/// - typing then Ctrl-Z undoes through the shell's stack, whose count moves;
///   Ctrl-Shift-Z and Ctrl-Y redo through it;
/// - the editor keeps the focus and a sensible caret after an undo, so typing
///   goes on;
/// - with no sink bound the keys pass to whatever binds them above.
library;

import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';

const idHost = 'b1200000-0000-4000-8000-000000000001';
const idPart = 'b1200000-0000-4000-8000-000000000002';
final t0 = DateTime.utc(2026, 10, 5);

Map<String, Object?> paragraph(String id, String text) => {
      'id': id,
      'type': 'paragraph',
      'data': {
        'delta': [
          {'insert': text},
        ],
      },
    };

WebworkDocument documentWith(List<Object?> blocks) {
  final doc = WebworkDocument.of(rootId: idHost, sections: [
    WebworkSection(
      id: idHost,
      headline: 'Host',
      type: WebworkSectionType.text,
      created: t0,
      modified: t0,
      content: {'format': webworkDocFormat, 'blocks': blocks},
    ),
    WebworkSection(
      id: idPart,
      headline: 'Part',
      type: WebworkSectionType.text,
      created: t0,
      modified: t0,
      content: {
        'format': webworkDocFormat,
        'blocks': [paragraph('pp', 'Part body')],
      },
    ),
  ]);
  doc.markClean();
  return doc;
}

/// The shell's side of the seam: the document's stack behind the sink, with
/// a count of what reached it.
class History implements WebworkHistoryCommandSink {
  History(this.stack);

  final WebworkUndoStack stack;
  int undos = 0;
  int redos = 0;

  @override
  bool get canUndo => stack.canUndo;

  @override
  bool get canRedo => stack.canRedo;

  @override
  Future<void> undo() {
    undos++;
    return stack.undo();
  }

  @override
  Future<void> redo() {
    redos++;
    return stack.redo();
  }
}

/// The editor as a tab hosts it, over a host that rebuilds on every write —
/// which is what makes a shell undo visible to the editor.
class Host extends StatefulWidget {
  const Host({super.key, required this.document, this.history});

  final WebworkDocument document;
  final WebworkHistoryCommandSink? history;

  @override
  State<Host> createState() => _HostState();
}

class _HostState extends State<Host> {
  StreamSubscription<WebworkChangeEvent>? _changes;

  @override
  void initState() {
    super.initState();
    _changes = widget.document.changes.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WebworkDocumentEditor(
        data: WebworkContentViewContext(
          scope: WebworkRenderScope(
            document: widget.document,
            registry: WebworkContentViewRegistry()
              ..register(
                WebworkSectionType.text,
                (context, data) => WebworkTextSectionBody(data: data),
              ),
            resolver: (ref) => widget.document.resolveRef(ref),
          ),
          section: widget.document.sections[idHost]!,
          ancestors: {idHost},
          history: widget.history,
        ),
      );
}

({WebworkDocument document, WebworkUndoStack stack, History history}) open() {
  final document = documentWith([
    paragraph('p1', 'First'),
    paragraph('p2', 'Second'),
  ]);
  final stack = WebworkUndoStack(document);
  return (document: document, stack: stack, history: History(stack));
}

Future<void> pumpEditor(
  WidgetTester tester,
  WebworkDocument document, {
  WebworkHistoryCommandSink? history,
  Widget Function(Widget editor)? wrap,
}) async {
  tester.view.physicalSize = const Size(1200, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final editor = Host(document: document, history: history);
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: const [AppFlowyEditorLocalizations.delegate],
    home: Scaffold(body: wrap == null ? editor : wrap(editor)),
  ));
  await tester.pumpAndSettle();
}

EditorState stateOf(WidgetTester tester) =>
    tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;

String textAt(WebworkDocument document, int index) {
  final blocks = document.sections[idHost]!.content['blocks'] as List;
  final data = (blocks[index] as Map)['data'] as Map;
  return ((data['delta'] as List).first as Map)['insert'] as String;
}

/// Gives the editor the keyboard — a selection by a UI event is what makes
/// its keyboard service request the focus — and checks it has it.
Future<void> focusAt(WidgetTester tester, Selection selection) async {
  unawaited(stateOf(tester).updateSelectionWithReason(
    selection,
    reason: SelectionUpdateReason.uiEvent,
  ));
  await tester.pumpAndSettle();
  expect(tomFocusedEditingSurface()?.kind,
      TomEditingSurfaceKind.richText,
      reason: 'the keyboard is in the editor');
}

/// Types [text] at [offset] of the block at [path] the way the input service
/// does: one transaction, applied with the package's default options.
Future<void> type(
    WidgetTester tester, List<int> path, int offset, String text) async {
  final state = stateOf(tester);
  await state.apply(state.transaction
    ..insertText(state.document.nodeAtPath(path)!, offset, text)
    ..afterSelection = Selection.collapsed(
        Position(path: path, offset: offset + text.length)));
  await tester.pumpAndSettle();
}

Future<void> press(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool shift = false,
}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
  await tester.pumpAndSettle();
}

void main() {
  group('WONEQRB12-1: the package history is switched off', () {
    test('WONEQRB12-1a: the shortcut list carries no package undo or redo '
        '[1005]', () {
      final keys = WebworkDocumentEditor.commandShortcutsFor(
          (_) => KeyEventResult.ignored).map((e) => e.key).toList();
      expect(keys, isNot(contains(undoCommand.key)));
      expect(keys, isNot(contains(redoCommand.key)));
      expect(keys.take(2), [
        WebworkDocumentEditor.undoShortcutKey,
        WebworkDocumentEditor.redoShortcutKey,
      ], reason: 'the two replacements are listed first, ahead of anything '
          'that could answer the same keys');
      expect(keys, contains(backspaceCommand.key),
          reason: 'the rest of the standard set is kept');
    });

    testWidgets('WONEQRB12-1b: the editor state records nothing, however it '
        'is written [1005]', (tester) async {
      final r = open();
      await pumpEditor(tester, r.document, history: r.history);
      final state = stateOf(tester);
      expect(state, isA<WebworkEditorState>());
      expect(
        tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor))
            .commandShortcutEvents
            .map((e) => e.key),
        isNot(contains(undoCommand.key)),
      );

      await type(tester, [0], 5, '!');
      await type(tester, [0], 6, '?');
      // Recording asked for explicitly is refused too: the package's own
      // handlers ask for it by default.
      await state.apply(
        state.transaction..insertText(state.document.nodeAtPath([1])!, 0, 'x'),
        options: const ApplyOptions(recordUndo: true),
      );
      await tester.pumpAndSettle();

      expect(textAt(r.document, 0), 'First!?');
      expect(r.stack.undoCount, 3, reason: 'every write is on the one stack');
      expect(state.undoManager.undoStack.isEmpty, isTrue,
          reason: 'and none is on the package\'s');
      expect(state.undoManager.redoStack.isEmpty, isTrue);
    });
  });

  testWidgets('WONEQRB12-2: Ctrl-Z after deleting an embed restores block '
      'and child slot in one step [1005]', (tester) async {
    final r = open();
    webworkInsertReference(
      host: r.document.sections[idHost]!,
      ref: WebworkRef.section(idPart),
      newId: () => 'e1',
      blockIndex: 1,
    );
    r.document.markClean();
    final host = r.document.sections[idHost]!;
    await pumpEditor(tester, r.document, history: r.history);
    expect(host.children.single.embedded, isTrue);

    // Select the block whole, as the editor selects it, which also gives the
    // editor the keyboard; then delete it.
    await focusAt(
        tester, Selection.single(path: [1], startOffset: 0, endOffset: 1));
    final state = stateOf(tester);
    expect(state.document.nodeAtPath([1])!.type, webworkEmbedBlockType);
    final before = r.stack.undoCount;
    await state.apply(state.transaction
      ..deleteNode(state.document.nodeAtPath([1])!)
      ..afterSelection = Selection.collapsed(Position(path: [0], offset: 5)));
    await tester.pumpAndSettle();
    expect(host.children, isEmpty);
    expect(webworkBodyRefs(host), isEmpty);
    expect(r.stack.undoCount, before + 1);

    await press(tester, LogicalKeyboardKey.keyZ);

    expect(r.history.undos, 1, reason: 'the key reached the shell\'s sink');
    expect(host.children.single.ref, WebworkRef.section(idPart),
        reason: 'the slot is back');
    expect(webworkBodyRefs(host), [WebworkRef.section(idPart)],
        reason: 'and so is the block, in the same step');
    expect(r.stack.undoCount, before);
    expect(r.stack.redoCount, 1);
    final reloaded = stateOf(tester);
    expect(reloaded.document.nodeAtPath([1])!.type, webworkEmbedBlockType,
        reason: 'the editor reconciled with the restored body');
    expect(reloaded.undoManager.undoStack.isEmpty, isTrue);
    expect(reloaded.undoManager.redoStack.isEmpty, isTrue,
        reason: 'the package recorded nothing about the undo either');
  });

  testWidgets('WONEQRB12-3: typing then Ctrl-Z undoes through the shell '
      'stack; Ctrl-Shift-Z and Ctrl-Y redo [1005]', (tester) async {
    final r = open();
    await pumpEditor(tester, r.document, history: r.history);
    await focusAt(tester, Selection.collapsed(Position(path: [0], offset: 5)));
    await type(tester, [0], 5, '!');
    expect(textAt(r.document, 0), 'First!');
    expect(r.stack.undoCount, 1);
    expect(stateOf(tester).undoManager.undoStack.isEmpty, isTrue,
        reason: 'typing left nothing in the package\'s manager');

    await press(tester, LogicalKeyboardKey.keyZ);
    expect(textAt(r.document, 0), 'First');
    expect((r.history.undos, r.history.redos), (1, 0));
    expect((r.stack.undoCount, r.stack.redoCount), (0, 1),
        reason: 'the stack\'s entry moved to its redo side');

    await press(tester, LogicalKeyboardKey.keyZ, shift: true);
    expect(textAt(r.document, 0), 'First!');
    expect((r.history.undos, r.history.redos), (1, 1));
    expect((r.stack.undoCount, r.stack.redoCount), (1, 0));

    await press(tester, LogicalKeyboardKey.keyZ);
    expect(textAt(r.document, 0), 'First');
    await press(tester, LogicalKeyboardKey.keyY);
    expect(textAt(r.document, 0), 'First!',
        reason: 'Ctrl-Y is the redo spelling on the platforms that do not '
            'use Ctrl-Shift-Z');
    expect((r.history.undos, r.history.redos), (2, 2));
    expect(stateOf(tester).undoManager.undoStack.isEmpty, isTrue);
  });

  testWidgets('WONEQRB12-4: the editor keeps the focus and a caret after an '
      'undo, and typing goes on [1005]', (tester) async {
    final r = open();
    await pumpEditor(tester, r.document, history: r.history);
    await focusAt(tester, Selection.collapsed(Position(path: [0], offset: 5)));
    await type(tester, [0], 5, '!');
    await focusAt(tester, Selection.collapsed(Position(path: [0], offset: 6)));

    await press(tester, LogicalKeyboardKey.keyZ);
    expect(textAt(r.document, 0), 'First');
    final reloaded = stateOf(tester);
    expect(tomFocusedEditingSurface()?.kind,
        TomEditingSurfaceKind.richText,
        reason: 'the reload stood up a new keyboard service, and the focus '
            'went to it');
    expect(reloaded.selection,
        Selection.collapsed(Position(path: [0], offset: 5)),
        reason: 'the caret stayed in its block, clamped to the text it now '
            'holds');

    // Typing goes on, through the one stack, whose redo side a new write
    // clears.
    await type(tester, [0], 5, '?');
    expect(textAt(r.document, 0), 'First?');
    expect((r.stack.undoCount, r.stack.redoCount), (1, 0));
    expect(tomFocusedEditingSurface()?.kind,
        TomEditingSurfaceKind.richText);
  });

  testWidgets('WONEQRB12-4b: an undo from outside the editor leaves the focus '
      'where it is [1005]', (tester) async {
    final r = open();
    final outside = FocusNode();
    addTearDown(outside.dispose);
    await pumpEditor(
      tester,
      r.document,
      history: r.history,
      wrap: (editor) => Column(children: [
        TextField(key: const Key('outside'), focusNode: outside),
        Expanded(child: editor),
      ]),
    );
    await focusAt(tester, Selection.collapsed(Position(path: [0], offset: 5)));
    await type(tester, [0], 5, '!');

    // The icon bar's undo: the button takes the focus, then the stack moves.
    await tester.tap(find.byKey(const Key('outside')));
    await tester.pumpAndSettle();
    expect(outside.hasFocus, isTrue);
    await r.stack.undo();
    await tester.pumpAndSettle();

    expect(textAt(r.document, 0), 'First');
    expect(outside.hasFocus, isTrue,
        reason: 'the editor did not take the focus back from the control '
            'that was used');
    expect(stateOf(tester).selection, isNull);
  });

  group('WONEQRB12-5: where the caret goes after a reload', () {
    Document doc(List<Map<String, Object?>> blocks) =>
        const WebworkBlocksCodec().documentFromSection(
          documentWith(blocks).sections[idHost]!,
        );

    test('WONEQRB12-5a: a block still there keeps the caret, clamped [1005]',
        () {
      final d = doc([paragraph('a', 'abc'), paragraph('b', 'de')]);
      expect(
        webworkSelectionAfterReload(
            Selection.collapsed(Position(path: [1], offset: 2)), d),
        Selection.collapsed(Position(path: [1], offset: 2)),
      );
      expect(
        webworkSelectionAfterReload(
            Selection.collapsed(Position(path: [1], offset: 9)), d),
        Selection.collapsed(Position(path: [1], offset: 2)),
      );
    });

    test('WONEQRB12-5b: a range survives whole or collapses to its start '
        '[1005]', () {
      final d = doc([paragraph('a', 'abc'), paragraph('b', 'de')]);
      final range = Selection(
        start: Position(path: [0], offset: 1),
        end: Position(path: [1], offset: 1),
      );
      expect(webworkSelectionAfterReload(range, d), range);
      final gone = Selection(
        start: Position(path: [0], offset: 1),
        end: Position(path: [2], offset: 1),
      );
      expect(webworkSelectionAfterReload(gone, d),
          Selection.collapsed(Position(path: [0], offset: 1)));
    });

    test('WONEQRB12-5c: a block that is gone sends the caret to the end of '
        'the nearest text block before it [1005]', () {
      final d = doc([paragraph('a', 'abc'), paragraph('b', 'de')]);
      expect(
        webworkSelectionAfterReload(
            Selection.collapsed(Position(path: [2], offset: 0)), d),
        Selection.collapsed(Position(path: [1], offset: 2)),
      );
      expect(
        webworkSelectionAfterReload(
            Selection.collapsed(Position(path: [1, 0], offset: 3)), d),
        Selection.collapsed(Position(path: [1], offset: 2)),
      );
    });

    test('WONEQRB12-5d: a block without text is selected whole; an empty '
        'document has nowhere to go [1005]', () {
      final d = doc([
        paragraph('a', 'abc'),
        {'id': 'd', 'type': 'divider', 'data': <String, Object?>{}},
      ]);
      expect(
        webworkSelectionAfterReload(
            Selection.single(path: [1], startOffset: 0, endOffset: 1), d),
        Selection.single(path: [1], startOffset: 0, endOffset: 1),
      );
      expect(
        webworkSelectionAfterReload(
            Selection.collapsed(Position(path: [0], offset: 0)),
            Document(root: pageNode(children: const []))),
        isNull,
      );
    });
  });

  testWidgets('WONEQRB12-6: with no sink bound the keys pass to the shell\'s '
      'own binding, and the package answers nothing [1005]', (tester) async {
    final r = open();
    var shellUndos = 0;
    await pumpEditor(
      tester,
      r.document,
      wrap: (editor) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true): () =>
              shellUndos++,
        },
        child: editor,
      ),
    );
    await focusAt(tester, Selection.collapsed(Position(path: [0], offset: 5)));
    await type(tester, [0], 5, '!');

    await press(tester, LogicalKeyboardKey.keyZ);
    expect(shellUndos, 1, reason: 'the key was left for the shell');
    expect(textAt(r.document, 0), 'First!',
        reason: 'and the package did not answer it from a record of its own');
    expect(stateOf(tester).undoManager.undoStack.isEmpty, isTrue);
  });
}
