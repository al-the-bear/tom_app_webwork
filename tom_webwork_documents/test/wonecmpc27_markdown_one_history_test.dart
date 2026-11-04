/// The rich Markdown file view keeps no history of its own (wonecmpc27): its
/// state records nothing, and its undo and redo keys reach the file's history,
/// whose answer comes back as the file's new text — so an undo in the view
/// undoes exactly what the file history holds.
library;

import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';

/// A file history: each reported text is an entry.
class _File extends ChangeNotifier {
  _File(String text) : texts = [text];

  final List<String> texts;
  final undone = <String>[];

  String get text => texts.last;

  void edited(String next) {
    texts.add(next);
    undone.clear();
    notifyListeners();
  }

  void undo() {
    if (texts.length < 2) return;
    undone.add(texts.removeLast());
    notifyListeners();
  }

  void redo() {
    if (undone.isEmpty) return;
    texts.add(undone.removeLast());
    notifyListeners();
  }
}

EditorState _state(WidgetTester tester) =>
    tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;

Future<void> _press(WidgetTester tester, {bool shift = false}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('RM-1: an edit is one file entry; the view records none, and '
      'its undo and redo keys are the file\'s', (tester) async {
    final file = _File('# Title\n\nFirst line.\n');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: file,
            builder: (context, _) => WebworkMarkdownWysiwyg(
              markdown: file.text,
              onChanged: file.edited,
              onUndo: file.undo,
              onRedo: file.redo,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final state = _state(tester);
    expect(state, isA<WebworkEditorState>());

    final paragraph = state.document.root.children[1];
    await state.apply(
      state.transaction
        ..insertText(paragraph, 5, ' more')
        ..afterSelection = Selection.collapsed(
          Position(path: paragraph.path, offset: 10),
        ),
    );
    await tester.pumpAndSettle();
    expect(file.text, '# Title\n\nFirst more line.\n');
    expect(file.texts, hasLength(2));
    expect(state.undoManager.undoStack.isEmpty, isTrue,
        reason: 'no second history in the view');

    unawaited(_state(tester).updateSelectionWithReason(
      Selection.collapsed(Position(path: paragraph.path, offset: 10)),
      reason: SelectionUpdateReason.uiEvent,
    ));
    await tester.pumpAndSettle();
    await _press(tester);
    expect(file.text, '# Title\n\nFirst line.\n', reason: 'the file undone');
    expect(file.texts, hasLength(1));
    expect(
      webworkMarkdownFromDocument(_state(tester).document),
      '# Title\n\nFirst line.\n',
      reason: 'the view shows what the file holds',
    );

    unawaited(_state(tester).updateSelectionWithReason(
      Selection.collapsed(Position(path: const [1], offset: 0)),
      reason: SelectionUpdateReason.uiEvent,
    ));
    await tester.pumpAndSettle();
    await _press(tester, shift: true);
    expect(file.text, '# Title\n\nFirst more line.\n');
  });
}
