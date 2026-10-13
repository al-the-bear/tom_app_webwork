/// wonetestb3 — a read-only board (an embed in a host's frame, a merge pane)
/// always draws its horizontal scrollbar, so columns cut at the frame's edge
/// are discoverable; an editable board keeps the platform default.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _root = 'b3000000-0000-4000-8000-0000000003a1';
const _board = 'b3000000-0000-4000-8000-0000000003a2';

Future<Scrollbar> _pump(WidgetTester tester, {required bool readOnly}) async {
  final document = WebworkDocument.of(rootId: _root, sections: [
    WebworkSection(
      id: _root,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: _board))],
    ),
    WebworkSection(
      id: _board,
      headline: 'Board',
      type: WebworkSectionType.kanban,
      content: {
        'columns': [
          for (final s in ['not-started', 'in-progress', 'completed'])
            {
              'name': s,
              'match': {'status': s},
            },
        ],
      },
    ),
  ]);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: 400,
        height: 500,
        child: WebworkBoardView(
          document: document,
          section: document.sections[_board]!,
          readOnly: readOnly,
          scope: WebworkRenderScope(
            document: document,
            registry: WebworkContentViewRegistry(),
            resolver: (ref) => document.resolveRef(ref),
          ),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return tester.widget<Scrollbar>(
      find.byKey(const Key('webwork-board-scrollbar')));
}

void main() {
  testWidgets('WONETESTB3-K1: a read-only board always draws its scrollbar '
      '[1013]', (tester) async {
    final bar = await _pump(tester, readOnly: true);
    expect(tester.takeException(), isNull);
    expect(bar.thumbVisibility, isTrue);
  });

  testWidgets('WONETESTB3-K2: an editable board keeps the default [1013]',
      (tester) async {
    final bar = await _pump(tester, readOnly: false);
    expect(bar.thumbVisibility, isFalse);
  });
}
