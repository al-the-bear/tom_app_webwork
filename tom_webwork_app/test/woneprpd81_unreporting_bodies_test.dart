/// woneprpd81 — the bodies that report no block selection, driven for real.
///
/// woneprpc67 asserted the four reporters (`C67-34`..`C67-37`). This is the
/// other half of the same join: every remaining registered body, built by the
/// real registration in the real shell, is given the selection it *could* have
/// forwarded — a tapped card, a caret in a script, a container's child, a
/// dataset row — and the shell's selection stays null. Each case names the
/// statement it holds to, so a body that starts reporting is a decision
/// somebody has to revisit here rather than a silent change in what a comment
/// anchors on.
///
/// The one thing the file cannot assert is the negative for the text body at
/// depth ≥ 1, which never receives a reporter from a tab in the first place;
/// that is `C67-33` in the shell and `D81-11` in `tom_webwork_documents`.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

const locator = 'd81.webwork';
const idRoot = 'd8100000-0000-4000-8000-000000000001';
const idBoard = 'd8100000-0000-4000-8000-000000000002';
const idTodo = 'd8100000-0000-4000-8000-000000000003';
const idScript = 'd8100000-0000-4000-8000-000000000004';
const idDataset = 'd8100000-0000-4000-8000-000000000005';
const idContainer = 'd8100000-0000-4000-8000-000000000006';
const idNote = 'd8100000-0000-4000-8000-000000000007';

WebworkDocument doc() {
  final d = WebworkDocument(rootId: idRoot)
    ..adoptSection(
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
      ),
    )
    ..adoptSection(
      WebworkSection(
        id: idTodo,
        headline: 'Sprint',
        type: WebworkSectionType.todo,
        content: {
          'items': [
            {'id': 'i1', 'title': 'Ship the board', 'status': 'not-started'},
          ],
        },
      ),
    )
    ..adoptSection(
      WebworkSection(
        id: idBoard,
        headline: 'Board',
        type: WebworkSectionType.kanban,
        content: {
          'columns': [
            {
              'name': 'Open',
              'match': {'status': 'not-started'},
            },
          ],
        },
      ),
    )
    ..adoptSection(
      WebworkSection(
        id: idScript,
        headline: 'Script',
        type: WebworkSectionType.script,
        content: const {
          'language': 'dart',
          'source': 'void main() {\n  print(1);\n}\n',
        },
      ),
    )
    ..adoptSection(
      WebworkSection(
        id: idDataset,
        headline: 'Clients',
        type: WebworkSectionType.dataset,
        content: const {
          'schema': [
            {'name': 'name', 'type': 'text'},
          ],
          'records': [
            {'id': 'r1', 'name': 'Acme'},
          ],
        },
      ),
    )
    ..adoptSection(
      WebworkSection(
        id: idNote,
        headline: 'A note',
        type: WebworkSectionType.text,
        content: {
          'blocks': [
            {
              'id': 'blk-one',
              'type': 'paragraph',
              'data': {
                'delta': [
                  {'insert': 'Hello'},
                ],
              },
            },
          ],
        },
      ),
    )
    ..adoptSection(
      WebworkSection(
        id: idContainer,
        headline: 'Chapter',
        type: WebworkSectionType.container,
      ),
    );
  for (final id in [idTodo, idBoard, idScript, idDataset, idContainer]) {
    d.insertChild(idRoot, null, WebworkRef(sectionId: id));
  }
  d.insertChild(idContainer, null, const WebworkRef(sectionId: idNote));
  return d;
}

WebworkAppState buildState() {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: InMemoryWebworkKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [LocalFileSystemStorage()],
    ),
    keys: keys,
  );
  registerWebworkContentViews(state);
  return state;
}

Future<WebworkAppState> open(WidgetTester tester, String sectionId) async {
  final state = buildState();
  addTearDown(state.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    ),
  );
  state.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: doc()),
  );
  state.workspace.openSection(locator: locator, sectionId: sectionId);
  await tester.pumpAndSettle();
  return state;
}

void main() {
  testWidgets('D81-07: tapping a card on the board anchors nothing [0930]', (
    tester,
  ) async {
    final state = await open(tester, idBoard);
    final card = find.descendant(
      of: find.byType(WebworkBoardView),
      matching: find.text('Ship the board'),
    );
    expect(card, findsOneWidget, reason: 'the card is on the board');
    await tester.tap(card);
    await tester.pumpAndSettle();
    // The tap opened the §7.2 overlay editor — the card's own editor, which is
    // where a comment about it belongs — and the board reported nothing: a
    // card is another section's todo, anchored there by D8 §5.4.
    expect(find.byType(Dialog), findsOneWidget);
    expect(state.blockSelection, isNull);
  });

  testWidgets('D81-08: a caret in a script body anchors nothing [0930]', (
    tester,
  ) async {
    final state = await open(tester, idScript);
    final source = find.byKey(const Key('webwork-script-source'));
    expect(source, findsOneWidget);
    await tester.tap(source);
    await tester.pumpAndSettle();
    await tester.enterText(source, 'void main() {\n  print(2);\n}\n');
    await tester.pumpAndSettle();
    // The edit went through — the body is the section's live editor…
    expect(
      state.workspace.openDocuments[locator]!.document.sections[idScript]!
          .content['source'],
      contains('print(2)'),
    );
    // …and the caret is a position, not a unit (D33 §2).
    expect(state.blockSelection, isNull);
  });

  testWidgets('D81-09: a container tab shows the fallback and anchors '
      'nothing [0930]', (tester) async {
    final state = await open(tester, idContainer);
    expect(find.byType(WebworkFallbackSectionBody), findsOneWidget);
    await tester.tap(find.byType(WebworkFallbackSectionBody));
    await tester.pumpAndSettle();
    expect(state.blockSelection, isNull);
  });

  testWidgets('D81-10: a dataset tab shows the fallback, whose dump offers '
      'no record to pick [0930]', (tester) async {
    final state = await open(tester, idDataset);
    expect(find.byType(WebworkFallbackSectionBody), findsOneWidget);
    // The record is in the dump and *would* resolve as an anchor…
    expect(find.textContaining('Acme'), findsWidgets);
    expect(
      webworkSectionHasBlock(
        state.workspace.openDocuments[locator]!.document.sections[idDataset]!,
        'r1',
      ),
      isTrue,
    );
    // …but a dump has no selection; the body that will offer it is D25's.
    await tester.tap(find.textContaining('Acme').first);
    await tester.pumpAndSettle();
    expect(state.blockSelection, isNull);
  });
}
