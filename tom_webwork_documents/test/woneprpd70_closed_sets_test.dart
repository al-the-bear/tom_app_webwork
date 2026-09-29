/// woneprpd70 — the editor and the read-only body stay inside D6's two
/// closed sets (seams S20, S33).
///
/// Core declares the sets. The editor package has names of its own for the
/// same blocks and attributes, and these cases hold the two together: what
/// the editor writes is what core reads.
library;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = 'd7000000-0000-4000-8000-000000000001';
const idText = 'd7000000-0000-4000-8000-000000000002';

Map<String, Object?> block(String type, String text,
        [Map<String, Object?> more = const {}, List<Object?>? children]) =>
    {
      'type': type,
      'data': {
        ...more,
        'delta': [
          {'insert': text},
        ],
      },
      'children': ?children,
    };

WebworkContentViewContext contextFor(List<Object?> blocks) {
  final document = WebworkDocument(rootId: idRoot)
    ..adoptSection(WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ))
    ..adoptSection(WebworkSection(
      id: idText,
      headline: 'Note',
      type: WebworkSectionType.text,
      content: {'format': webworkDocFormat, 'blocks': blocks},
    ));
  final registry = WebworkContentViewRegistry();
  return WebworkContentViewContext(
    scope: WebworkRenderScope(
      document: document,
      registry: registry,
      resolver: (ref) => document.sections[ref.sectionId],
    ),
    section: document.sections[idText]!,
    mode: WebworkViewMode.rendered,
    depth: 1,
    readOnly: true,
  );
}

void main() {
  test(
      'WONEPRPD70-D1: the editor package names the blocks as core does '
      '[0930]', () {
    expect(ParagraphBlockKeys.type, WebworkBlockType.paragraph.wire);
    expect(HeadingBlockKeys.type, WebworkBlockType.heading.wire);
    expect(BulletedListBlockKeys.type, WebworkBlockType.bulletedList.wire);
    expect(NumberedListBlockKeys.type, WebworkBlockType.numberedList.wire);
    expect(TodoListBlockKeys.type, WebworkBlockType.todoList.wire);
    expect(QuoteBlockKeys.type, WebworkBlockType.quote.wire);
    expect(DividerBlockKeys.type, WebworkBlockType.divider.wire);
    expect(TableBlockKeys.type, WebworkBlockType.table.wire);
  });

  test(
      'WONEPRPD70-D2: the editor package names the inline attributes as core '
      'does [0930]', () {
    expect(AppFlowyRichTextKeys.bold, WebworkDeltaAttribute.bold.wire);
    expect(AppFlowyRichTextKeys.italic, WebworkDeltaAttribute.italic.wire);
    expect(
        AppFlowyRichTextKeys.underline, WebworkDeltaAttribute.underline.wire);
    expect(AppFlowyRichTextKeys.strikethrough,
        WebworkDeltaAttribute.strikethrough.wire);
    expect(AppFlowyRichTextKeys.code, WebworkDeltaAttribute.code.wire);
    expect(AppFlowyRichTextKeys.href, WebworkDeltaAttribute.href.wire);
    expect(
        AppFlowyRichTextKeys.textColor, WebworkDeltaAttribute.fontColor.wire);
    expect(AppFlowyRichTextKeys.backgroundColor,
        WebworkDeltaAttribute.bgColor.wire);
  });

  test(
      'WONEPRPD70-D3: every block the editor registers a component for is in '
      'the set, or is a part of one that is [0930]', () {
    // The root node, which is not stored, and the cells a table is made of.
    const partsOfATable = {'page', 'table/cell'};
    // The editor package's own image block. It is registered by the package
    // and nothing here can make one: the menu leaves its entry out.
    const notOffered = {'image'};
    for (final type in standardBlockComponentBuilderMap.keys) {
      if (partsOfATable.contains(type) || notOffered.contains(type)) continue;
      expect(WebworkBlockType.tryParse(type), isNotNull, reason: type);
    }
  });

  test(
      'WONEPRPD70-D4: the selection menu has no image entry [0930]', () {
    final names = [
      for (final item
          in WebworkDocumentEditor.menuItemsFor(contextFor(const [])))
        item.name.toLowerCase(),
    ];
    expect(names, isNotEmpty);
    expect(names.where((name) => name.contains('image')), isEmpty);
    expect(names.length, standardSelectionMenuItems.length - 1);
  });

  testWidgets(
      'WONEPRPD70-D5: the read-only body draws every block of the set that '
      'a wave-1 writer makes [0930]', (tester) async {
    final data = contextFor([
      block('heading', 'A heading', {'level': 1}),
      block('paragraph', 'A paragraph'),
      block('bulleted_list', 'A bullet', const {}, [
        block('bulleted_list', 'A nested bullet'),
      ]),
      block('numbered_list', 'First'),
      block('numbered_list', 'Second'),
      block('todo_list', 'A box', {'checked': true}),
      block('quote', 'A quote'),
      {'type': 'divider', 'data': <String, Object?>{}},
      block('code', 'print(1);', {'language': 'dart'}),
      {'type': 'webwork_page_break', 'data': <String, Object?>{}},
      {
        'type': 'table',
        'data': {'colsLen': 1, 'rowsLen': 1},
        'children': [
          {
            'type': 'table/cell',
            'data': {'rowPosition': 0, 'colPosition': 0},
            'children': [block('paragraph', 'A cell')],
          },
        ],
      },
      block('hologram', 'From a later build'),
    ]);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: WebworkTextSectionBody(data: data)),
      ),
    ));

    for (final text in [
      'A heading',
      'A paragraph',
      '• A bullet',
      '• A nested bullet',
      '1. First',
      '2. Second',
      'A box',
      'A quote',
      'print(1);',
      'page break',
      'A cell',
      // Outside the set: it degrades to what it says.
      'From a later build',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.byType(Divider), findsWidgets);
    expect(find.byKey(const Key('webwork-block-table')), findsOneWidget);
    expect(find.byIcon(Icons.check_box), findsOneWidget);
  });
}
