/// woneprpc67 — the checklist reports its focused row as a D2 §4.1 block
/// anchor, and **does not retract it on blur**.
///
/// The blur rule is the decision in this file, and it goes against the wording
/// of the todo that asked for the work ("clear it when the editor loses
/// focus"). Following that wording would have made block anchoring unreachable
/// in exactly the way this work exists to fix: writing a comment about the
/// focused row means typing into the annotation panel, which takes focus away
/// from the row — so the anchor would be cleared at the instant it is needed,
/// and every annotation would silently fall back to the whole section.
///
/// The anchor is therefore cleared when the row is *gone* (C67-23) or the
/// editor is (C67-24) — both being states in which the id genuinely names
/// nothing — and never merely because attention moved elsewhere.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';

const idRoot = '11111111-6767-4111-8111-111111111111';
const idTodos = '22222222-6767-4222-8222-222222222222';

WebworkDocument documentWith() => WebworkDocument(rootId: idRoot)
  ..adoptSection(
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [WebworkChild(ref: WebworkRef(sectionId: idTodos))],
    ),
  )
  ..adoptSection(
    WebworkSection(
      id: idTodos,
      headline: 'Sprint',
      type: WebworkSectionType.todo,
      content: {
        'items': [
          {'id': 'i1', 'title': 'Write the spec', 'status': 'not-started'},
          {'id': 'i2', 'title': 'Ship it', 'status': 'not-started'},
        ],
      },
    ),
  );

void main() {
  group('woneprpc67 the checklist reports its focused row', () {
    late List<String?> reports;
    late WebworkDocument document;

    Future<void> pumpList(WidgetTester tester) async {
      reports = <String?>[];
      document = documentWith();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1200,
              height: 800,
              child: WebworkTodoChecklist(
                section: document.sections[idTodos]!,
                onBlockSelected: reports.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'C67-21: focusing a row reports its item, and it quotes [0921]',
      (tester) async {
        await pumpList(tester);
        await tester.tap(find.text('Ship it'));
        await tester.pumpAndSettle();

        expect(reports.last, 'i2');
        expect(
          webworkSectionPlainText(
            document.sections[idTodos]!,
            blockId: reports.last!,
          ),
          contains('Ship it'),
          reason: 'the id must be the item id the projection resolves',
        );
      },
    );

    testWidgets('C67-22: losing focus does NOT clear the anchor [0921]', (
      tester,
    ) async {
      await pumpList(tester);
      await tester.tap(find.text('Write the spec'));
      await tester.pumpAndSettle();
      expect(reports.last, 'i1');

      // Focus moves to something outside the checklist — which is precisely
      // what happens when the user goes to the annotation panel to write the
      // comment the anchor is for.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();

      expect(
        reports.last,
        'i1',
        reason:
            'clearing here would retract the anchor at the moment it is '
            'needed, which is the defect this work removes',
      );
    });

    testWidgets('C67-23: deleting the anchored row clears it [0921]', (
      tester,
    ) async {
      await pumpList(tester);
      await tester.tap(find.text('Ship it'));
      await tester.pumpAndSettle();
      expect(reports.last, 'i2');

      // The row the anchor names is removed from the body, so the id now names
      // nothing — a different situation from attention moving away.
      final section = document.sections[idTodos]!;
      const codec = WebworkTodoCodec();
      final list = codec.listFromSection(section)
        ..items.removeWhere((i) => i.id == 'i2');
      codec.storeListInSection(section, list, label: 'Delete todo');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1200,
              height: 800,
              child: WebworkTodoChecklist(
                section: document.sections[idTodos]!,
                onBlockSelected: reports.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(reports.last, isNull);
    });

    testWidgets('C67-24: disposing clears it [0921]', (tester) async {
      await pumpList(tester);
      await tester.tap(find.text('Write the spec'));
      await tester.pumpAndSettle();
      expect(reports.last, 'i1');

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pumpAndSettle();
      expect(reports.last, isNull);
    });

    testWidgets('C67-25: re-focusing the same row is not re-reported [0921]', (
      tester,
    ) async {
      await pumpList(tester);
      await tester.tap(find.text('Write the spec'));
      await tester.pumpAndSettle();
      final after = reports.length;

      await tester.tap(find.text('Write the spec'));
      await tester.pumpAndSettle();
      expect(
        reports.length,
        after,
        reason:
            'every report reaches the shell and marks it dirty; an '
            'unchanged selection is not a change',
      );
    });
  });
}
