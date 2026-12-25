/// wonetesta1 — a golden shot of every section type, drawn by the real
/// registration in the real shell, for a person or an agent to look at.
///
/// Four contexts: each type as itself in a tab (depth 0) in the light and the
/// dark theme, each type embedded in a text host's section frame (depth 1),
/// and the text section in the phone shell. Plus the user's report from
/// 2026-10-11 as its own case: a text section the AI action writes into while
/// its tab is open.
///
/// Every case asserts that its marker text is in the editor area BEFORE it
/// compares pixels. A golden cannot tell an empty body from a correct one on
/// its own — it only says "the same as last time" — so the marker is the
/// verdict and the picture is the evidence. A case whose picture shows a
/// defect is listed in `knownRedCases` and skipped with the todo that fixes
/// it, never baselined.
///
/// Run: `flutter test --tags golden test/goldens` (macOS). Regenerate after a
/// deliberate change with `--update-goldens`, then LOOK at every changed PNG
/// before committing it. See README.md beside this file.
@Tags(['golden'])
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_ui_testing/tom_ui_testing.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'support/golden_fixture.dart';
import 'support/golden_harness.dart';

void main() {
  setUpAll(() async {
    await loadTomGoldenFonts();
    useTomTestlogComparator('test/goldens/wonetesta1_section_goldens_test.dart');
  });

  for (final type in WebworkBodyKind.values) {
    for (final brightness in Brightness.values) {
      final dark = brightness == Brightness.dark;
      final name = '${type.name}_tab${dark ? '_dark' : ''}';
      goldenTestWidgets(
          'WONETESTA1-${dark ? 'D' : 'T'}/${type.name}: a ${type.name} '
          'section in a tab, ${brightness.name} theme [1011]', name,
          (tester) async {
        await pumpGoldenShell(
          tester,
          document: goldenDocument(),
          locator: goldenLocator,
          sectionId: goldenSectionOf[type]!,
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);
        await expectShot(
          tester,
          marker: goldenMarker(type),
          reason: 'the ${type.name} body must show its content in a tab',
          goldenName: name,
        );
      });
    }

    goldenTestWidgets(
        'WONETESTA1-E/${type.name}: a ${type.name} section embedded in a text '
        'host [1011]', '${type.name}_embedded', (tester) async {
      await pumpGoldenShell(
        tester,
        document: goldenDocument(),
        locator: goldenLocator,
        sectionId: goldenHostOf(type),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(WebworkSectionView), findsWidgets);
      await expectShot(
        tester,
        marker: goldenMarker(type, embedded: true),
        reason: 'the embedded ${type.name} body must show its content',
        goldenName: '${type.name}_embedded',
      );
    });
  }

  goldenTestWidgets(
      'WONETESTA1-P: the text section in the phone shell [1011]', 'text_phone',
      (tester) async {
    await pumpGoldenShell(
      tester,
      document: goldenDocument(),
      locator: goldenLocator,
      sectionId: idText,
      size: goldenPhoneSize,
    );
    expect(tester.takeException(), isNull);
    await expectShot(
      tester,
      marker: goldenMarker(WebworkBodyKind.richtext),
      reason: 'the text body must show its content on a phone',
      goldenName: 'text_phone',
    );
  });

  goldenTestWidgets(
      'WONETESTB11-P: the todo section in the phone shell, its badges under '
      'each title [1013]', 'todo_phone', (tester) async {
    await pumpGoldenShell(
      tester,
      document: goldenDocument(),
      locator: goldenLocator,
      sectionId: idTodo,
      size: goldenPhoneSize,
    );
    expect(tester.takeException(), isNull);
    // D8 §4 on a phone (wonetestb11): badges take a line of their own, so a
    // title is never cut to make room for them.
    expect(find.byKey(const Key('tom-todo-badges-below-t1')),
        findsOneWidget);
    await expectShot(
      tester,
      marker: goldenMarker(WebworkBodyKind.list),
      reason: 'the todo body must show its content on a phone',
      goldenName: 'todo_phone',
    );
  });

  goldenTestWidgets(
      'WONETESTA1-AI: text the AI action writes into an open tab is shown '
      'without reopening [1011]', 'text_ai_written_tab', (tester) async {
    final state = await pumpGoldenShell(
      tester,
      document: goldenDocument(),
      locator: goldenLocator,
      sectionId: idAiText,
    );
    final section = state
        .workspace.openDocuments[goldenLocator]!.document.sections[idAiText]!;
    // The exact call the D13 §5.1 generate action makes with an accepted
    // answer.
    webworkApplyGeneratedText(section, goldenAiAnswer);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectShot(
      tester,
      marker: goldenAiMarker,
      reason: 'the answer is in the body; the open editor must show it',
      goldenName: 'text_ai_written_tab',
    );
  });

  goldenTestWidgets(
      'WONETESTA3-G: the todo row menu, with Delete todo at its end [1011]',
      'todo_row_menu', (tester) async {
    await pumpGoldenShell(
      tester,
      document: goldenDocument(),
      locator: goldenLocator,
      sectionId: idTodo,
    );
    await tester.tap(find.byTooltip('Todo options').first);
    await tester.pumpAndSettle();
    expect(find.text('Delete todo'), findsOneWidget);
    await expectTomGolden(tester, find.byType(MaterialApp), 'macos/todo_row_menu.png');
  });

  for (final (name, size) in [
    ('todo_details', goldenDesktopSize),
    ('todo_details_phone', goldenPhoneSize),
  ]) {
    goldenTestWidgets(
        'WONETESTA4-G/$name: the todo details editor [1011]', name,
        (tester) async {
      await pumpGoldenShell(
        tester,
        document: goldenDocument(),
        locator: goldenLocator,
        sectionId: idTodo,
        size: size,
      );
      await tester.tap(find.byTooltip('Todo options').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Details…'));
      await tester.pumpAndSettle();
      expect(find.text('Todo details'), findsOneWidget);
      expect(find.text('Hosting, domains and the launch event.'),
          findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.text('Waiting on legal'),
        ),
        findsOneWidget,
        reason: 'the dependency is shown by its title',
      );
      await expectTomGolden(tester, find.byType(MaterialApp), 'macos/$name.png');
    });
  }

  goldenTestWidgets(
      'WONETESTA5-G: the lower half of the details editor — blockers, '
      'decisions, notes, scope, references, the record [1011]',
      'todo_details_lower', (tester) async {
    await pumpGoldenShell(
      tester,
      document: goldenDocument(),
      locator: goldenLocator,
      sectionId: idTodo,
    );
    await tester.tap(find.byTooltip('Todo options').at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Details…'));
    await tester.pumpAndSettle();
    await tester.drag(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(SingleChildScrollView),
      ),
      const Offset(0, -2000),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text('Which venue?'),
      ),
      findsOneWidget,
    );
    await expectTomGolden(tester, find.byType(MaterialApp), 'macos/todo_details_lower.png');
  });
}
