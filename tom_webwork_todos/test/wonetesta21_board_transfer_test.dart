/// wonetesta21 — D36 §10 with a C4 board: an item card is cut, copied and
/// dragged out as its todo; todos dropped or pasted on a board land in a C3
/// list of its document the user picks.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const _root = '00000000-0000-4000-8000-0000000021e1';
const _listA = '00000000-0000-4000-8000-0000000021e2';
const _listB = '00000000-0000-4000-8000-0000000021e3';
const _board = '00000000-0000-4000-8000-0000000021e4';
const _x = '00000000-0000-4000-8000-0000000021f1';
const _y = '00000000-0000-4000-8000-0000000021f2';
const _z = '00000000-0000-4000-8000-0000000021f3';

WebworkDocument _doc() {
  const codec = WebworkTodoCodec();
  final document = WebworkDocument.of(rootId: _root, sections: [
    WebworkSection(
      id: _root,
      headline: 'Garden',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: _listA)),
        WebworkChild(ref: WebworkRef(sectionId: _listB)),
        WebworkChild(ref: WebworkRef(sectionId: _board)),
      ],
    ),
    WebworkSection(
      id: _listA,
      headline: 'Beds',
      type: WebworkSectionType.todo,
      content: codec.contentFromList(WebworkTodoList(items: [
        TomItem(id: _x, headline: 'Dig the bed'),
        TomItem(id: _y, headline: 'Rake it', dependencies: [_x]),
      ])),
    ),
    WebworkSection(
      id: _listB,
      headline: 'Shopping',
      type: WebworkSectionType.todo,
      content: codec.contentFromList(WebworkTodoList(items: [
        TomItem(id: _z, headline: 'Seeds'),
      ])),
    ),
    WebworkSection(
      id: _board,
      headline: 'Board',
      type: WebworkSectionType.kanban,
      content: {
        'columns': [
          {
            'name': 'To do',
            'match': {'status': 'not-started'},
          },
          {
            'name': 'Focus',
            'manual': true,
            'order': ['#$_listA!$_x'],
          },
        ],
      },
    ),
  ]);
  document.markClean();
  return document;
}

List<TomItem> _items(WebworkDocument d, String id) =>
    const WebworkTodoCodec().listFromSection(d.sections[id]!).items;

String? _clipboard;

Future<void> _pump(WidgetTester tester, WebworkDocument document) async {
  tester.view.physicalSize = const Size(1600, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  _clipboard = null;
  WebworkTodoClipboard.instance.reset();
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async => switch (call.method) {
      'Clipboard.setData' => () {
          _clipboard = (call.arguments as Map)['text'] as String?;
          return null;
        }(),
      'Clipboard.getData' => _clipboard == null ? null : {'text': _clipboard},
      _ => null,
    },
  );
  addTearDown(() => tester.binding.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, null));
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Row(
        children: [
          Expanded(
            child: WebworkBoardView(
              document: document,
              section: document.sections[_board]!,
              scope: WebworkRenderScope(
                document: document,
                registry: WebworkContentViewRegistry(),
                resolver: (ref) => document.resolveRef(ref),
              ),
            ),
          ),
          SizedBox(
            width: 420,
            child: WebworkTodoChecklist(section: document.sections[_listB]!),
          ),
        ],
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

Finder _card(String title) => find.ancestor(
    of: find.text(title), matching: find.byType(Card)).first;

Future<void> _dragTo(WidgetTester tester, Finder from, Finder to) async {
  final gesture = await tester.startGesture(tester.getCenter(from));
  await tester.pump(const Duration(milliseconds: 50));
  await gesture.moveBy(const Offset(20, 0));
  await tester.pump(const Duration(milliseconds: 50));
  await gesture.moveTo(tester.getCenter(to));
  await tester.pump(const Duration(milliseconds: 50));
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('WONETESTA21-B1: a card\'s menu copies its todo; the board\'s '
      'paste asks which list it goes into [1012]', (tester) async {
    final document = _doc();
    await _pump(tester, document);
    await tester.tap(_card('Seeds'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-card-copy')));
    await tester.pumpAndSettle();
    expect(webworkParseTodoTransferText(_clipboard!)!.single.id, _z);

    await tester.tap(find.byKey(const Key('webwork-board-paste')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-todo-transfer-section')),
        findsOneWidget);
    await tester.tap(find.byKey(const Key('webwork-todo-transfer-section')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Beds').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-todo-transfer-ok')));
    await tester.pumpAndSettle();
    final copied = _items(document, _listA).firstWhere((t) => t.headline == 'Seeds');
    expect(copied.id, isNot(_z));
    expect(copied.links.external.single.description,
        'copied from Garden § Shopping, item $_z');
    expect(_items(document, _listB).map((t) => t.id), [_z]);
  });

  testWidgets('WONETESTA21-B2: a card dragged onto a checklist moves its '
      'todo there and reports the pin and the link it leaves [1012]',
      (tester) async {
    final document = _doc();
    await _pump(tester, document);
    await _dragTo(tester, _card('Dig the bed'),
        find.byKey(const Key('webwork-todo-drop-$_listB')));
    expect(find.byKey(const Key('webwork-todo-transfer-dialog')), findsOneWidget);
    expect(find.textContaining('"Board" pins $_x in column "Focus"'),
        findsOneWidget);
    expect(find.textContaining('$_y (dependencies) names $_x'), findsOneWidget);
    await tester.tap(find.byKey(const Key('webwork-todo-transfer-ok')));
    await tester.pumpAndSettle();
    expect(_items(document, _listA).map((t) => t.id), [_y]);
    expect(_items(document, _listB).map((t) => t.id), [_z, _x]);
  });

  testWidgets('WONETESTA21-B3: a checklist todo dropped on the board lands in '
      'the list chosen; the source loses it [1012]', (tester) async {
    final document = _doc();
    await _pump(tester, document);
    await _dragTo(tester, find.byKey(const Key('webwork-todo-drag-$_z')),
        find.byKey(const Key('webwork-board-drop-$_board')));
    await tester.tap(find.byKey(const Key('webwork-todo-transfer-ok')));
    await tester.pumpAndSettle();
    // The first list of the document is the default.
    expect(_items(document, _listA).map((t) => t.id), [_x, _y, _z]);
    expect(_items(document, _listB), isEmpty);
  });
}
