/// wonetestb17 — D36 §8.2: more Markdown files come back byte for byte.
///
/// Each construct the quest's own documents carry round-trips through the D6
/// block model on its own (RT), a block the user changed is written with what
/// its source used while every other block stays as it was read (ED), and a
/// file the gate refuses is still refused (GA).
library;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';

/// Parses [markdown], lets [edit] change the document, writes it back.
String _edited(String markdown, void Function(Document document) edit) {
  final document = webworkDocumentFromMarkdown(markdown);
  edit(document);
  // Through the D6 body, as the gate's round trip goes.
  const codec = WebworkBlocksCodec();
  return webworkMarkdownFromDocument(
      codec.documentFromContent(codec.contentFromDocument(document)));
}

/// Replaces the text of the [index]-th top-level node with [text].
void _retext(Document document, int index, String text) {
  final node = document.root.children.elementAt(index);
  node.updateAttributes({'delta': (Delta()..insert(text)).toJson()});
}

/// Every construct the codec keeps, each in a file of its own.
final Map<String, String> constructs = {
  'front matter': '---\ntitle: x\ntags: [a, b]\n---\n\n# H\n',
  'an HTML comment': '<!-- docspec: quest-overview/1.0 -->\n# H\n',
  'a multi-line HTML comment': '# H\n\n<!--\nnot shown\n-->\n\nText.\n',
  'a fenced code block with a language':
      '# T\n\n```dart\nprint(1);\n\nvar a = 2;\n```\n',
  'a tilde fence': '~~~yaml\nkey: value\n~~~\n',
  'a padded table with alignment':
      '| Name | Count |\n| :--- | ----: |\n| a    | 1     |\n',
  'a compact table': '|a|b|\n|-|-|\n|1|2|\n',
  'emphasis with *': 'A paragraph with *emphasis* and **bold**.\n',
  'emphasis with _': 'A paragraph with _emphasis_.\n',
  'a reference-style link': 'See [the spec][spec].\n\n[spec]: spec.md\n',
  'a hard line break (two spaces)': 'line one  \nline two\n',
  'a hard line break (backslash)': 'line one\\\nline two\n',
  'an underlined heading': 'Title\n=====\n\nText.\n',
  'a * list': '* star\n* list\n',
  'a nested list': '- a\n  - b\n  - c\n- d\n',
  'a 1) list': '1) one\n2) two\n',
  'a horizontal rule': 'Above.\n\n---\n\nBelow.\n',
  'inline HTML': '<details>\n<summary>More</summary>\nHidden.\n</details>\n',
  'no final newline': '# Title\n\nNo final newline',
  'two final newlines': '# Title\n\n',
  'blank lines with spaces': '# A\n   \n\nB\n',
  'three blank lines': '# A\n\n\n\nB\n',
};

/// A quest document: front matter, a docspec comment, a table and code.
const String questDocument = '''---
title: Garden overview
---
<!-- docspec: quest-overview/1.0 -->

# Garden Quest

The beds and the **watering**. See [the notes](notes.md).

## Beds

| Bed | Size | Sun |
| :-- | --: | :-: |
| South | 4 m | full |

```dart
void water() => print('twice a week');
```
''';

Future<List<String>> _mount(WidgetTester tester, String markdown,
    {ValueChanged<String>? onOpenLink}) async {
  final emitted = <String>[];
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: WebworkMarkdownWysiwyg(
        markdown: markdown,
        onChanged: emitted.add,
        onOpenLink: onOpenLink,
      ),
    ),
  ));
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  return emitted;
}

void main() {
  group('WONETESTB17-RT each construct round-trips', () {
    constructs.forEach((name, file) {
      test('WONETESTB17-RT: $name [1019]', () {
        final r = webworkMarkdownRoundTrip(file);
        expect(r.identical, isTrue,
            reason: '$name: line ${r.line} (${r.construct})\n${r.result}');
      });
    });

    test('WONETESTB17-RT-CRLF: Windows line endings are still refused '
        '[1019]', () {
      final r = webworkMarkdownRoundTrip('# T\r\n\r\nText\r\n');
      expect(r.identical, isFalse);
      expect((r.line, r.construct), (1, 'Windows line endings (CRLF)'));
    });
  });

  group('WONETESTB17-MOUNT opening writes nothing', () {
    // Drawing a block can change its node — appflowy's table writes its
    // measured sizes — and a block counted as edited for that would be
    // re-encoded, so opening a file in the editable view would change it.
    testWidgets('WONETESTB17-MOUNT1: a quest document opens without a write '
        '[1019]', (tester) async {
      expect(await _mount(tester, questDocument), isEmpty);
    });

    testWidgets('WONETESTB17-MOUNT2: no construct writes when opened [1019]',
        (tester) async {
      for (final entry in constructs.entries) {
        expect(await _mount(tester, entry.value), isEmpty, reason: entry.key);
      }
    });
  });

  group('WONETESTB17-VERB a verbatim block is shown, not edited', () {
    testWidgets('WONETESTB17-VERB1: the arrow keys cross front matter without '
        'an error and the caret never rests in it [1019]', (tester) async {
      final emitted = await _mount(tester, '---\nt: 1\n---\n\nText here.\n');
      final state = tester
          .widget<AppFlowyEditor>(find.byType(AppFlowyEditor))
          .editorState;
      await tester.tapOnText(find.textRange.ofSubstring('Text here'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(state.selection!.start.path, [1]);

      // Directly into it, as a click or a jump could put it.
      state.selection = Selection.collapsed(Position(path: [0]));
      await tester.pump();
      expect(state.selection!.start.path, [1],
          reason: 'moved on to the nearest editable block');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(state.selection?.start.path, isNot([0]));
      expect(emitted, isEmpty);
      await tester.pump(const Duration(seconds: 2));
    });
  });

  group('WONETESTB17-LINK a link in the editable view', () {
    testWidgets('WONETESTB17-LINK1: Cmd/Ctrl-click follows it through '
        'onOpenLink; a plain click does not [1019]', (tester) async {
      final opened = <String>[];
      await _mount(tester, 'See [the notes](notes.md).\n',
          onOpenLink: opened.add);
      TapGestureRecognizer? link;
      for (final paragraph in tester.widgetList<RichText>(find.byType(RichText))) {
        paragraph.text.visitChildren((span) {
          if (span is TextSpan &&
              span.text == 'the notes' &&
              span.recognizer is TapGestureRecognizer) {
            link = span.recognizer! as TapGestureRecognizer;
          }
          return link == null;
        });
      }
      expect(link, isNotNull);

      link!.onTap!();
      await tester.pump(const Duration(milliseconds: 300));
      expect(opened, isEmpty, reason: 'a plain click edits');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      link!.onTap!();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      expect(opened, ['notes.md']);
      await tester.pump(const Duration(milliseconds: 300));
    });
  });

  group('WONETESTB17-DOC what the editor is given', () {
    test('WONETESTB17-DOC1: front matter and comments are verbatim blocks, a '
        'fence is a code block with its language [1019]', () {
      final document = webworkDocumentFromMarkdown(
          '---\na: 1\n---\n\n<!-- c -->\n\n```dart\nx;\n```\n');
      final nodes = document.root.children.toList();
      expect(nodes.map((n) => n.type), everyElement('code'));
      expect(nodes[0].attributes[webworkMarkdownVerbatimKey], 'front matter');
      expect(nodes[0].delta!.toPlainText(), '---\na: 1\n---');
      expect(nodes[1].attributes[webworkMarkdownVerbatimKey], 'an HTML comment');
      expect(nodes[2].attributes[webworkMarkdownVerbatimKey], isNull);
      expect(webworkCodeBlockLanguageOf(nodes[2]), 'dart');
      expect(nodes[2].delta!.toPlainText(), 'x;');
    });
  });

  group('WONETESTB17-ED an edited block keeps its style', () {
    test('WONETESTB17-ED1: only the edited block changes; its neighbours stay '
        'as written [1019]', () {
      const file = '---\nt: 1\n---\n\nTitle\n=====\n\nOne *two*.\n\n'
          '| a | b |\n| :- | -: |\n| 1 | 2 |\n';
      final out = _edited(file, (d) => _retext(d, 2, 'Changed.'));
      expect(out, '---\nt: 1\n---\n\nTitle\n=====\n\nChanged.\n\n'
          '| a | b |\n| :- | -: |\n| 1 | 2 |\n');
    });

    test('WONETESTB17-ED2: an edited code block keeps its fence and language '
        '[1019]', () {
      final out = _edited('~~~~python\nx = 1\n~~~~\n',
          (d) => _retext(d, 0, 'x = 2'));
      expect(out, '~~~~python\nx = 2\n~~~~\n');
    });

    test('WONETESTB17-ED3: an edited paragraph keeps the * its source used '
        'for emphasis, and a literal _ stays _ [1019]', () {
      final out = _edited('Some *word* here.\n', (d) {
        final node = d.root.children.first;
        node.updateAttributes({
          'delta': (Delta()
                ..insert('A ')
                ..insert('new', attributes: {'italic': true})
                ..insert(' snake_case word.'))
              .toJson(),
        });
      });
      expect(out, 'A *new* snake_case word.\n');
    });

    test('WONETESTB17-ED4: an edited table keeps its alignment row and '
        'padding [1019]', () {
      const file = '| Name | Count |\n| :--- | ----: |\n| a    | 1     |\n';
      final out = _edited(file, (d) {
        final table = d.root.children.first;
        // The first body cell's paragraph.
        final cell = table.children.firstWhere((c) =>
            c.attributes['rowPosition'] == 1 &&
            c.attributes['colPosition'] == 0);
        cell.children.first
            .updateAttributes({'delta': (Delta()..insert('alpha')).toJson()});
      });
      expect(out, '| Name  | Count |\n| :---- | ----: |\n| alpha | 1     |\n');
    });

    test('WONETESTB17-ED5: a block added at the end is separated by a blank '
        'line, and the file keeps its final newline [1019]', () {
      final out = _edited('# T\n\nText.\n', (d) {
        d.insert([2], [paragraphNode(text: 'More.')]);
      });
      expect(out, '# T\n\nText.\n\nMore.\n');
    });
  });
}
