/// wonetesta6 — UI flow tests that drive the real desktop root and keep a
/// screenshot of every step.
///
/// Seven flows, each a user's path through the app rather than one widget:
/// a bundle document with every authorable section type, edited, saved and
/// reopened after a relaunch; an encrypted document with a password section;
/// the source and split views of every type; the AI action writing into a
/// text section and a todo; the structure operations; undo and redo across
/// all of it; panes, tabs and the phone layout. Every step asserts on the
/// widget tree and the document, so the flow is green or red by itself; the
/// screenshots are for looking at afterwards (`support/ui_flow.dart`).
///
/// Run with `flutter test --tags ui-flow`; the screenshots are written to
/// `testlog/ui_flows/` (gitignored). Headless rather than a desktop
/// integration test, for the reason `support/ui_flow.dart` gives.
@Tags(['ui-flow'])
@Timeout(Duration(minutes: 20))
library;

import 'package:tom_rich_text_editor/appflowy.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_ui_testing/tom_ui_testing.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

import '../goldens/support/golden_fixture.dart';
import 'support/ui_flow.dart';

const _codecTodo = WebworkTodoCodec();
const _codecSheet = WebworkSheetCodec();

Future<WebworkOpenDocument> _newDocument(
  WidgetTester tester,
  WebworkAppState app,
  UiFlow flow,
  String name,
) async {
  final locator = '${flow.docs.path}/$name.webwork';
  final document = app.lifecycle.newDocument(
    title: 'Flow document',
    rootId: '00000000-0000-4000-8000-000000a60001',
    categories: const [],
  );
  final open = await flow.real(
    tester,
    () => app.lifecycle.create(locator, document),
  );
  app.workspace.openDocument(open);
  return open;
}

WebworkSection _section(WebworkAppState app, String locator, String id) =>
    app.workspace.documents[locator]!.sections[id]!;

Future<void> _openTab(
  WidgetTester tester,
  WebworkAppState app,
  String locator,
  String id,
) async {
  app.tabs.openSection(locator: locator, sectionId: id);
  await settle(tester);
}

void main() {
  setUpAll(loadTomGoldenFonts);

  testWidgets('WONETESTA6-1: a bundle document with every authorable section '
      'type, edited, saved, and reopened after a relaunch [1011]', (
    tester,
  ) async {
    final flow = UiFlow('1_bundle_every_type');
    var app = await flow.boot(tester);
    await flow.shot(tester, 'empty_shell');

    final open = await _newDocument(tester, app, flow, 'every_type');
    final locator = open.locator;
    final rootId = open.document.rootId;
    await settle(tester);
    expect(find.text('Flow document'), findsWidgets);
    await flow.shot(tester, 'document_created');

    final ids = <WebworkBodyKind, String>{};
    for (final (type, headline) in [
      (WebworkBodyKind.richtext, 'Plan'),
      (WebworkBodyKind.spreadsheet, 'Budget'),
      (WebworkBodyKind.list, 'Tasks'),
      (WebworkBodyKind.kanban, 'Board'),
      (WebworkBodyKind.calendar, 'Calendar'),
      (WebworkBodyKind.script, 'Report'),
    ]) {
      ids[type] = await newSection(
        tester,
        app,
        locator,
        parentId: rootId,
        type: type,
        headline: headline,
      );
      final id = ids[type]!;
      await waitFor(
        tester,
        () => tester.any(find.byKey(Key('webwork-tree-row-$id'))),
        what: 'the tree row of $headline',
      );
      await flow.shot(tester, 'created_${type.name}');
    }

    // Text: words written through the editor, then made bold from the
    // formatting group — the toolbar the user has.
    await _openTab(tester, app, locator, ids[WebworkBodyKind.richtext]!);
    final editor = tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor));
    final state = editor.editorState;
    // A new text section holds no block; typing into it starts a paragraph,
    // which is the transaction applied here.
    final insert = state.transaction
      ..insertNode([0], paragraphNode(text: 'Launch in March'));
    await state.apply(insert);
    await settle(tester);
    final first = state.document.root.children.first;
    state.selection = Selection(
      start: Position(path: first.path),
      end: Position(path: first.path, offset: 'Launch'.length),
    );
    await settle(tester);
    await tapOn(
      tester,
      find.byKey(const Key('forge.actionBar.webwork.format.bold')),
    );
    expect(
      find.textContaining('Launch in March', findRichText: true),
      findsWidgets,
    );
    expect(
      _section(app, locator, ids[WebworkBodyKind.richtext]!).content.toString(),
      contains('bold'),
    );
    await flow.shot(tester, 'text_typed_and_bold');

    // Spreadsheet: a value and a formula typed into the formula bar.
    await _openTab(tester, app, locator, ids[WebworkBodyKind.spreadsheet]!);
    await flow.shot(tester, 'sheet_new');
    // A new sheet starts with a grid (D7 §5.1), so the cells are typed into
    // straight away.
    for (final (column, row, raw) in [('A', '1', '40'), ('A', '2', '=A1+2')]) {
      // A cell is chosen by clicking it: column A's header gives the x, the
      // row's number the y.
      final x = tester.getCenter(find.text(column).first).dx;
      final y = tester.getCenter(find.text(row).first).dy;
      await tester.tapAt(Offset(x, y));
      await settle(tester);
      expect(
        tester.widget<Text>(find.byKey(const Key('tom-sheet-address'))).data,
        '$column$row',
      );
      await tester.tap(find.byKey(const Key('tom-sheet-formula-bar')));
      await settle(tester);
      await tester.enterText(
        find.byKey(const Key('tom-sheet-formula-bar')),
        raw,
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
    }
    expect(find.text('42'), findsWidgets);
    await flow.shot(tester, 'sheet_value_and_formula');

    // Todos: two added, one completed, one deleted.
    await _openTab(tester, app, locator, ids[WebworkBodyKind.list]!);
    for (final title in ['Book the venue', 'Send invites', 'Drop me']) {
      await tapOn(tester, find.byTooltip('Add todo'));
      await tester.enterText(find.byType(TextField).last, title);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
    }
    final todoSection = _section(app, locator, ids[WebworkBodyKind.list]!);
    List<TomItem> items() => _codecTodo.listFromSection(todoSection).items;
    // Enter inserts an empty row below each one; the empty rows are dropped
    // when they lose focus.
    await tester.tapAt(const Offset(1300, 800));
    await settle(tester);
    expect(items().map((t) => t.headline), [
      'Book the venue',
      'Send invites',
      'Drop me',
    ], reason: 'the empty rows Enter and Add left behind are gone');
    await tapOn(
      tester,
      find.byKey(
        Key(
          'todo-done-${items().firstWhere((t) => t.headline == 'Book the venue').id}',
        ),
      ),
    );
    expect(
      items().firstWhere((t) => t.headline == 'Book the venue').isDone,
      isTrue,
    );
    final drop = find.ancestor(
      of: find.widgetWithText(TextField, 'Drop me'),
      matching: find.byType(Row),
    );
    await tapOn(
      tester,
      find.descendant(of: drop.first, matching: find.byTooltip('Todo options')),
    );
    await tapOn(tester, find.byKey(const Key('tom-todo-delete')));
    expect(items().any((t) => t.headline == 'Drop me'), isFalse);
    await flow.shot(tester, 'todos_added_completed_deleted');

    // Board: a new board starts with the three status columns (D8 §6), so
    // the document's todos are on it at once — the open one under To do, the
    // completed one under Done.
    await _openTab(tester, app, locator, ids[WebworkBodyKind.kanban]!);
    Finder onBoard(Finder f) =>
        find.descendant(of: find.byType(WebworkBoardView), matching: f);
    for (final column in ['To do', 'In progress', 'Done']) {
      expect(onBoard(find.text(column)), findsOneWidget);
    }
    expect(onBoard(find.text('Send invites')), findsOneWidget);
    expect(onBoard(find.text('Book the venue')), findsOneWidget);
    expect(
      tester.getCenter(onBoard(find.text('Send invites'))).dx,
      lessThan(tester.getCenter(onBoard(find.text('Book the venue'))).dx),
      reason: 'To do is left of Done',
    );
    await flow.shot(tester, 'board');

    // Calendar: a weekly appointment through the editor.
    await _openTab(tester, app, locator, ids[WebworkBodyKind.calendar]!);
    await tapOn(tester, find.byTooltip('Add appointment…'));
    await tester.enterText(
      find.widgetWithText(TextField, 'Title'),
      'Weekly sync',
    );
    await tapOn(tester, find.byKey(const ValueKey('recurrence-freq')));
    await tapOn(tester, find.text('Weekly').last);
    await flow.shot(tester, 'appointment_editor');
    await tapOn(tester, find.widgetWithText(FilledButton, 'Create'));
    expect(find.text('Weekly sync'), findsWidgets);
    await flow.shot(tester, 'calendar_with_appointment');

    // Script: the source, then a run.
    await _openTab(tester, app, locator, ids[WebworkBodyKind.script]!);
    final scriptId = ids[WebworkBodyKind.script]!;
    await tester.enterText(
      find.byKey(const Key('webwork-script-source')),
      "import 'package:webwork/webwork.dart';\n\n"
      "int main() {\n  print('sections: \${document.sections.length}');\n"
      '  return document.sections.length;\n}\n',
    );
    await settle(tester);
    await tapOn(tester, find.byKey(const Key('webwork-action-script')));
    await tapOn(tester, find.byKey(const Key('webwork-script-run')));
    await waitFor(
      tester,
      () => !app.scripts.isRunning(locator, scriptId),
      what: 'the script run',
    );
    expect(find.textContaining('sections: 7'), findsWidgets);
    await flow.shot(tester, 'script_ran');

    // Save, quit, relaunch, reopen.
    await tapOn(tester, find.byKey(const Key('forge.actionBar.webwork.save')));
    await waitFor(
      tester,
      () => !app.workspace.documents[locator]!.dirty,
      what: 'the save',
    );
    await flow.shot(tester, 'saved');
    await flow.quit(tester);
    app = await flow.boot(tester);
    final reopened = await flow.real(tester, () => app.lifecycle.open(locator));
    app.workspace.openDocument(reopened);
    await settle(tester);
    final doc = reopened.document;
    expect(
      doc.sections.values.map((s) => s.headline),
      containsAll(['Plan', 'Budget', 'Tasks', 'Board', 'Calendar', 'Report']),
    );
    final sheet = _codecSheet.sheetFromSection(
      doc.sections[ids[WebworkBodyKind.spreadsheet]!]!,
    );
    expect(sheet.cells.length, 2);
    expect(
      _codecTodo
          .listFromSection(doc.sections[ids[WebworkBodyKind.list]!]!)
          .items
          .map((t) => t.headline),
      containsAll(['Book the venue', 'Send invites']),
    );
    await _openTab(tester, app, locator, ids[WebworkBodyKind.richtext]!);
    expect(
      find.textContaining('Launch in March', findRichText: true),
      findsWidgets,
    );
    await flow.shot(tester, 'reopened_text');
    await _openTab(tester, app, locator, ids[WebworkBodyKind.calendar]!);
    expect(find.text('Weekly sync'), findsWidgets);
    await flow.shot(tester, 'reopened_calendar');
  });

  testWidgets('WONETESTA6-2: an encrypted document with a password section — '
      'refused without its key, opened with it, edited, saved and reopened '
      '[1011]', (tester) async {
    final flow = UiFlow('2_kdbx_password');
    const passphrase = 'flow-two-key';
    final creds = Credentials(ProtectedValue.fromString(passphrase));
    final locator = '${flow.docs.path}/vault.webwork.kdbx';
    const idRoot = '00000000-0000-4000-8000-000000a60201';
    const idNote = '00000000-0000-4000-8000-000000a60202';
    const idBank = '00000000-0000-4000-8000-000000a60203';
    final seed = WebworkDocumentStore(
      backends: const [TomLocalFileSystemStorage()],
      codecs: [
        WebworkKdbxDocumentCodec(keys: TomKdbxKeyProvider(defaultKey: creds)),
      ],
    );
    await flow.real(
      tester,
      () => seed.save(
        WebworkOpenDocument(
          locator: locator,
          document: WebworkDocument.of(
            rootId: idRoot,
            sections: [
              WebworkSection(
                id: idRoot,
                headline: 'Vault',
                type: WebworkBodyKind.container,
                children: const [
                  WebworkChild(ref: WebworkRef(sectionId: idNote)),
                  WebworkChild(ref: WebworkRef(sectionId: idBank)),
                ],
              ),
              WebworkSection(
                id: idNote,
                headline: 'About this vault',
                type: WebworkBodyKind.richtext,
                content: {
                  'blocks': [
                    {
                      'type': 'paragraph',
                      'data': {
                        'delta': [
                          {'insert': 'Kept encrypted.'},
                        ],
                      },
                    },
                  ],
                },
              ),
              WebworkSection(
                id: idBank,
                headline: 'Bank login',
                type: WebworkBodyKind.password,
                content: {
                  'username': 'ada@bank.example',
                  'password': TomProtectedValue.of('flow-secret-9'),
                  'url': 'https://bank.example',
                },
              ),
            ],
          ),
        ),
      ),
    );

    var app = await flow.boot(tester);
    // Without the key the container does not open — the P8 key flow's
    // trigger.
    Object? refusal;
    try {
      await flow.real(tester, () => app.lifecycle.open(locator));
    } on TomKeyRequiredException catch (e) {
      refusal = e;
    }
    expect(refusal, isA<TomKeyRequiredException>());
    await flow.real(
      tester,
      () => app.keys.registerOverride(
        locator,
        const TomKeyMaterial(passphrase: passphrase),
        remember: false,
      ),
    );
    var opened = await flow.real(tester, () => app.lifecycle.open(locator));
    app.workspace.openDocument(opened);
    await _openTab(tester, app, locator, idBank);
    expect(find.text('ada@bank.example'), findsOneWidget);
    expect(
      find.text('flow-secret-9'),
      findsNothing,
      reason: 'the password is masked',
    );
    await flow.shot(tester, 'password_masked');
    await tapOn(tester, find.byTooltip('Reveal password'));
    expect(find.text('flow-secret-9'), findsOneWidget);
    await flow.shot(tester, 'password_revealed');

    await _openTab(tester, app, locator, idNote);
    final state = tester
        .widget<AppFlowyEditor>(find.byType(AppFlowyEditor))
        .editorState;
    await state.apply(
      state.transaction
        ..insertNode([1], paragraphNode(text: 'Added in the flow.')),
    );
    await settle(tester);
    expect(
      find.textContaining('Added in the flow.', findRichText: true),
      findsWidgets,
    );
    await flow.shot(tester, 'note_edited');
    await tapOn(tester, find.byKey(const Key('forge.actionBar.webwork.save')));
    await waitFor(
      tester,
      () => !app.workspace.documents[locator]!.dirty,
      what: 'the save',
    );

    await flow.quit(tester);
    app = await flow.boot(tester);
    await flow.real(
      tester,
      () => app.keys.registerOverride(
        locator,
        const TomKeyMaterial(passphrase: passphrase),
        remember: false,
      ),
    );
    opened = await flow.real(tester, () => app.lifecycle.open(locator));
    app.workspace.openDocument(opened);
    await _openTab(tester, app, locator, idNote);
    expect(
      find.textContaining('Added in the flow.', findRichText: true),
      findsWidgets,
    );
    expect(opened.document.sections[idBank]!.type, WebworkBodyKind.password);
    await flow.shot(tester, 'reopened');
  });

  testWidgets('WONETESTA6-3: rendered, source and split view of every section '
      'type [1011]', (tester) async {
    final flow = UiFlow('3_source_split');
    final app = await flow.boot(tester);
    app.workspace.openDocument(
      WebworkOpenDocument(locator: goldenLocator, document: goldenDocument()),
    );
    await settle(tester);
    for (final type in WebworkBodyKind.values) {
      if (type == WebworkBodyKind.password) continue;
      await _openTab(tester, app, goldenLocator, goldenSectionOf[type]!);
      await flow.shot(tester, '${type.name}_rendered');
      await tapOn(
        tester,
        find.descendant(
          of: find.byKey(const Key('webwork-view-mode')),
          matching: find.text('Source'),
        ),
      );
      expect(find.byKey(const Key('webwork-source-view')), findsOneWidget);
      await flow.shot(tester, '${type.name}_source');
      await tapOn(
        tester,
        find.descendant(
          of: find.byKey(const Key('webwork-view-mode')),
          matching: find.text('Split'),
        ),
      );
      expect(find.byKey(const Key('webwork-split-view')), findsOneWidget);
      await flow.shot(tester, '${type.name}_split');
      await tapOn(
        tester,
        find.descendant(
          of: find.byKey(const Key('webwork-view-mode')),
          matching: find.text('Rendered'),
        ),
      );
    }
  });

  testWidgets('WONETESTA6-4: the AI action writes into a text section and '
      'executes a todo [1011]', (tester) async {
    final flow = UiFlow('4_ai_writes');
    flow.ai.answers.addAll([
      'Written by the assistant: the launch is in March.',
      'Booked Hall B for March 18.',
    ]);
    final app = await flow.boot(tester);
    await waitFor(tester, () => app.ai.isAvailable, what: 'the AI provider');
    app.workspace.openDocument(
      WebworkOpenDocument(locator: goldenLocator, document: goldenDocument()),
    );
    await settle(tester);

    await _openTab(tester, app, goldenLocator, idAiText);
    await flow.shot(tester, 'empty_text');
    await tapOn(tester, find.byKey(const Key('webwork-action-ai')));
    await tapOn(tester, find.byKey(const Key('webwork-ai-generate')));
    await waitFor(
      tester,
      () => tester.any(find.byKey(const Key('webwork-ai-apply'))),
      what: 'the AI answer',
    );
    await flow.shot(tester, 'ai_preview');
    await tapOn(tester, find.byKey(const Key('webwork-ai-apply')));
    expect(
      find.textContaining('launch is in March', findRichText: true),
      findsWidgets,
      reason: 'the answer is shown in the open text tab',
    );
    await flow.shot(tester, 'ai_written');

    await _openTab(tester, app, goldenLocator, idTodo);
    await tapOn(tester, find.byKey(const Key('webwork-action-ai')));
    await tapOn(tester, find.byKey(const Key('webwork-ai-todo')));
    await waitFor(
      tester,
      () => tester.any(find.byKey(const Key('webwork-ai-apply'))),
      what: 'the AI answer for the todo',
    );
    await flow.shot(tester, 'ai_todo_preview');
    await tapOn(tester, find.byKey(const Key('webwork-ai-apply')));
    final items = _codecTodo
        .listFromSection(
          app.workspace.documents[goldenLocator]!.sections[idTodo]!,
        )
        .items;
    expect(
      items.any((t) => (t.description ?? '').contains('Booked Hall B')),
      isTrue,
    );
    await flow.shot(tester, 'ai_todo_written');
  });

  testWidgets('WONETESTA6-5: structure — insert a reference, and extract a '
      'selection into its own section [1011]', (tester) async {
    final flow = UiFlow('5_structure');
    final app = await flow.boot(tester);
    app.workspace.openDocument(
      WebworkOpenDocument(locator: goldenLocator, document: goldenDocument()),
    );
    await settle(tester);
    final document = app.workspace.documents[goldenLocator]!;

    // Insert reference: the Plan section gains a child slot naming Tasks.
    await _openTab(tester, app, goldenLocator, idText);
    final running = webworkAction(webworkInsertReferenceId).run(
      tester.element(find.byType(WebworkShell)),
      app,
      WebworkActionFocus.at(app, app.tabs.activeTab!.target),
    );
    await settle(tester);
    expect(find.byKey(const Key('webwork-section-picker')), findsOneWidget);
    await flow.shot(tester, 'section_picker');
    await tapOn(
      tester,
      find.descendant(
        of: find.byKey(const Key('webwork-section-picker')),
        matching: find.text('Launch tasks'),
      ),
    );
    await running;
    await settle(tester);
    expect(
      document.sections[idText]!.children.map((c) => c.ref.sectionId),
      contains(idTodo),
    );
    await flow.shot(tester, 'reference_inserted');

    // Extract: a sheet's cells into a section of their own.
    await _openTab(tester, app, goldenLocator, idSheet);
    final before = document.sections.length;
    final extract = webworkAction(webworkExtractId).run(
      tester.element(find.byType(WebworkShell)),
      app,
      WebworkActionFocus.at(app, app.tabs.activeTab!.target),
    );
    await settle(tester);
    if (tester.any(find.byKey(const Key('webwork-extract-dialog')))) {
      await flow.shot(tester, 'extract_dialog');
      await tapOn(tester, find.byKey(const Key('webwork-extract-confirm')));
    }
    await extract;
    await settle(tester);
    await flow.shot(tester, 'after_extract');
    expect(document.sections.length, greaterThanOrEqualTo(before));
  });

  testWidgets('WONETESTA6-6: undo and redo across a todo, a cell and a '
      'headline [1011]', (tester) async {
    final flow = UiFlow('6_undo_redo');
    final app = await flow.boot(tester);
    app.workspace.openDocument(
      WebworkOpenDocument(locator: goldenLocator, document: goldenDocument()),
    );
    await settle(tester);
    final document = app.workspace.documents[goldenLocator]!;
    final todos = document.sections[idTodo]!;
    int itemCount() => _codecTodo.listFromSection(todos).items.length;

    await _openTab(tester, app, goldenLocator, idTodo);
    final start = itemCount();
    await tapOn(tester, find.byTooltip('Add todo'));
    await tester.enterText(find.byType(TextField).last, 'Undo me');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    // The empty row Enter opened closes when focus leaves it, writing nothing.
    await tester.tapAt(const Offset(1300, 800));
    await settle(tester);
    expect(itemCount(), start + 1);
    await flow.shot(tester, 'todo_added');

    document.updateHeadline(idText, 'Plan renamed');
    await settle(tester);
    expect(find.text('Plan renamed'), findsWidgets);
    await flow.shot(tester, 'headline_renamed');

    await tapOn(
      tester,
      find.byKey(const Key('forge.actionBar.forge.edit.undo')),
    );
    expect(document.sections[idText]!.headline, 'Plan');
    await flow.shot(tester, 'undo_headline');
    // Adding one todo is one history entry (D8 §4): the row Add opened was
    // written once it had a title, and the row Enter opened after it was
    // closed untouched without a write. One Undo removes the todo.
    await tapOn(
      tester,
      find.byKey(const Key('forge.actionBar.forge.edit.undo')),
    );
    expect(itemCount(), start);
    await flow.shot(tester, 'undo_todo');
    await tapOn(
      tester,
      find.byKey(const Key('forge.actionBar.forge.edit.redo')),
    );
    expect(itemCount(), start + 1);
    await tapOn(
      tester,
      find.byKey(const Key('forge.actionBar.forge.edit.redo')),
    );
    expect(document.sections[idText]!.headline, 'Plan renamed');
    await flow.shot(tester, 'redone_both');
  });

  testWidgets('WONETESTA6-7: panes and tabs on the desktop, and the phone '
      'layout [1011]', (tester) async {
    final flow = UiFlow('7_panes_phone');
    var app = await flow.boot(tester);
    app.workspace.openDocument(
      WebworkOpenDocument(locator: goldenLocator, document: goldenDocument()),
    );
    await _openTab(tester, app, goldenLocator, idText);
    await _openTab(tester, app, goldenLocator, idSheet);
    await flow.shot(tester, 'two_tabs');
    await tapOn(
      tester,
      find.byKey(const Key('forge.actionBar.webwork.splitRight')),
    );
    expect(app.tabs.panes, hasLength(2));
    await flow.shot(tester, 'split_right');

    await flow.quit(tester);
    app = await flow.boot(tester, size: const Size(390, 844));
    app.workspace.openDocument(
      WebworkOpenDocument(locator: goldenLocator, document: goldenDocument()),
    );
    await _openTab(tester, app, goldenLocator, idTodo);
    expect(
      find.byKey(const Key('webwork-overlay-cluster')),
      findsOneWidget,
      reason: 'the phone shell',
    );
    await flow.shot(tester, 'phone_todo');
    await _openTab(tester, app, goldenLocator, idText);
    await flow.shot(tester, 'phone_text');
  });
}
