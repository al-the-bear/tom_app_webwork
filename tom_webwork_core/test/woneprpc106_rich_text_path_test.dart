/// woneprpc106 — the D32 §2.5 rich-text path: one flattening, two emitters.
///
/// Prose is the commonest section type, so the commonest script was the one
/// with the worst ergonomics: a `text` body is `appflowy_editor` block JSON,
/// and appending a paragraph meant building that map by hand — which is
/// exactly how a script writes a body no D6 reader will accept.
///
/// What this file pins is the half that is not ergonomics. The body was being
/// walked **three times**, by three hand-written flatteners that disagreed: the
/// D2 §5.2 search extractor (runs joined with a space, which put two spaces
/// inside one sentence), the D5 §7 projection, and the block view. There is now
/// one walk — `WebworkRichTextCodec.project` — and two emitters over it: the
/// reader's (`plainTextLines`, with its `#` and `**`) and the words'
/// (`textLines`).
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const _idRoot = '00000000-0000-4000-8000-000000000a01';
const _idText = '00000000-0000-4000-8000-000000000a02';
const _idOther = '00000000-0000-4000-8000-000000000a03';

/// A body with a heading, a two-run paragraph, a list item and an embed.
Map<String, Object?> _body() => {
      'blocks': [
        {
          'type': 'heading',
          'id': 'h1',
          'data': {
            'level': 2,
            'delta': [
              {'insert': 'The Title'},
            ],
          },
        },
        {
          'type': 'paragraph',
          'id': 'p1',
          'data': {
            // Two runs of one sentence — the case the old extractor put a
            // double space inside.
            'delta': [
              {'insert': 'Hello '},
              {
                'insert': 'world',
                'attributes': {'bold': true},
              },
            ],
          },
        },
        {
          'type': 'bulleted_list',
          'id': 'l1',
          'data': {
            'delta': [
              {'insert': 'A point'},
            ],
          },
        },
        {
          'type': 'webwork_embed',
          'id': 'e1',
          'data': {'ref': '#$_idOther'},
        },
      ],
    };

WebworkDocument _doc() {
  final d = WebworkDocument(rootId: _idRoot);
  d.attachSection(WebworkSection(
      id: _idRoot, headline: 'Root', type: WebworkSectionType.container));
  d.attachSection(WebworkSection(
    id: _idText,
    headline: 'Note',
    type: WebworkSectionType.text,
    content: _body(),
  ));
  d.attachSection(WebworkSection(
      id: _idOther, headline: 'Other', type: WebworkSectionType.text));
  d.markClean();
  return d;
}

({WebworkDom dom, List<WebworkDomCommand> commands}) _dom(
    WebworkDocument document) {
  final commands = <WebworkDomCommand>[];
  return (
    dom: WebworkDom(document, _RecordingSink(WebworkLocalDomSink(document), commands)),
    commands: commands,
  );
}

class _RecordingSink implements WebworkDomSink {
  _RecordingSink(this._inner, this._commands);

  final WebworkDomSink _inner;
  final List<WebworkDomCommand> _commands;

  @override
  int get mutationCount => _inner.mutationCount;

  @override
  void apply(WebworkDomCommand command) {
    _commands.add(command);
    _inner.apply(command);
  }
}

WebworkTextContentView _view(WebworkDocument document) =>
    _dom(document).dom.currentDocument.require(_idText).view as WebworkTextContentView;

void main() {
  group('WONEPRPC106 the rich-text path', () {
    test('WONEPRPC106-1: one walk, two emitters [0922]', () {
      const codec = WebworkRichTextCodec();
      final content = _body();

      // The reader's flavor keeps the markup, because a print, an export and a
      // copy-with-formatting all render from it. The stored `level: 2` renders
      // as `###`: the section's own headline is level 1, so a body heading sits
      // one below it (§6 rebasing).
      expect(codec.plainTextLines(content), [
        '### The Title',
        'Hello **world**',
        '- A point',
      ]);

      // The words' flavor does not, because searching for `world` must not
      // depend on whether it was written bold.
      // Four entries, not three: the embed **is** in the IR, and contributes
      // no words. Expanding it needs the document and the resolver, which only
      // the §7 visitor has — so the codec reports the block and leaves its
      // content to the walk that can reach it. The reader's flavor drops the
      // empty line; the words' flavor keeps the position, which is what lets a
      // caller line entries up with `blocks`.
      expect(codec.textLines(content),
          ['The Title', 'Hello world', 'A point', '']);
      expect(codec.project(content), hasLength(4));
      expect(codec.project(content).last, isA<WebworkEmbedBlock>());
    });

    test('WONEPRPC106-2: the search index no longer walks the body itself '
        '[0922]', () {
      // The old extractor collected `insert` strings and joined them with a
      // space, so the two runs of one sentence came out as `Hello  world` —
      // two spaces, from a flattener nobody compared with the other two.
      final document = _doc();
      final indexed = webworkSectionPlainText(document.sections[_idText]!);

      // The embed contributes its section's headline and nothing more (D6 §5,
      // woneqr44): `Other` is the embedded section's headline.
      expect(indexed, 'The Title Hello world A point Other');
      expect(indexed, isNot(contains('  ')),
          reason: 'runs of one block concatenate; only blocks are separated');
      expect(indexed, isNot(contains('#')),
          reason: 'and it is the words, not the reader\'s markup — otherwise '
              'the index would carry `##` for every heading');
    });

    test('WONEPRPC106-3: a block reports its own text, through the same walk '
        '[0922]', () {
      final view = _view(_doc());
      expect(view.blocks.map((b) => b.text).toList(),
          ['The Title', 'Hello world', 'A point', '']);
      expect(view.blocks[3].type, 'webwork_embed',
          reason: 'an embed has no words of its own — its target is indexed on '
              'its own account');
    });

    test('WONEPRPC106-4: the view reads the section as text and as structure '
        '[0922]', () {
      final view = _view(_doc());

      expect(view.lines, ['The Title', 'Hello world', 'A point']);
      expect(view.text, 'The Title\nHello world\nA point');

      final serialized = view.serialized;
      expect(serialized, hasLength(4));
      expect(serialized.last, isA<WebworkEmbedBlock>(),
          reason: 'the embed is in the IR and carries no words — its target is '
              'a section the codec cannot reach');
      expect(serialized[0], isA<WebworkHeadingBlock>());
      expect((serialized[0] as WebworkHeadingBlock).level, 3,
          reason: 'a stored level 2 renders one below the section headline');
      // The structured read is what a raw map cannot give: which run was bold.
      final paragraph = serialized[1] as WebworkParagraphBlock;
      expect(paragraph.spans.map((s) => s.text).toList(), ['Hello ', 'world']);
      expect(paragraph.spans[0].bold, isFalse);
      expect(paragraph.spans[1].bold, isTrue);
    });

    test('WONEPRPC106-5: appending a paragraph is one mutation [0922]', () {
      final document = _doc();
      final h = _dom(document);
      final view =
          h.dom.currentDocument.require(_idText).view as WebworkTextContentView;

      final block = view.appendParagraph('Added by a script');

      expect(block.index, 4);
      expect(view.blocks, hasLength(5));
      expect(view.lines.last, 'Added by a script');
      expect(h.commands, hasLength(1));
      expect(h.commands.single.kind, WebworkDomCommandKind.updateContent,
          reason: 'S27: the rich-text path adds no command kind of its own');
      expect(document.dirty, isTrue);
    });

    test('WONEPRPC106-6: setBlockText keeps the block id [0922]', () {
      // The reason `setBlockText` exists rather than leaving a caller to remove
      // and re-insert: a block id is the D2 §4.1 annotation anchor, so a
      // remove-then-insert orphans every comment on that paragraph — silently,
      // and it looks like it worked.
      final document = _doc();
      final h = _dom(document);
      final view =
          h.dom.currentDocument.require(_idText).view as WebworkTextContentView;

      expect(view.blocks[1].id, 'p1');
      view.setBlockText(1, 'Replaced');

      expect(view.blocks[1].id, 'p1', reason: 'the anchor survived the edit');
      expect(view.blocks[1].text, 'Replaced');
      expect(view.blocks, hasLength(4), reason: 'and nothing was added');
      expect(h.commands.single.kind, WebworkDomCommandKind.updateContent);

      // The section's own anchor resolution finds it — which is the property
      // the id is for.
      expect(webworkSectionPlainText(document.sections[_idText]!, blockId: 'p1'),
          'Replaced');

      expect(() => view.setBlockText(9, 'x'),
          throwsA(isA<WebworkDomException>()));
    });

    test('WONEPRPC106-7: setBlockText keeps everything but the delta [0922]',
        () {
      final document = _doc();
      final view =
          _dom(document).dom.currentDocument.require(_idText).view as WebworkTextContentView;

      view.setBlockText(0, 'A new title');

      expect(view.blocks.first.type, 'heading');
      expect(view.blocks.first.attributes['level'], 2,
          reason: 'the heading is still a level-2 heading');
      expect(view.serialized.first, isA<WebworkHeadingBlock>());
      expect((view.serialized.first as WebworkHeadingBlock).text,
          'A new title');
    });

    test('WONEPRPC106-8: a write reads back, and undoes as one entry [0922]',
        () async {
      final document = _doc();
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);
      final view =
          _dom(document).dom.currentDocument.require(_idText).view as WebworkTextContentView;

      view.appendParagraph('One');
      view.appendParagraph('Two');
      expect(view.lines, hasLength(5));
      expect(stack.undoCount, 2, reason: 'two writes, two entries');

      await stack.undo();
      expect(view.lines.last, 'One');
      await stack.undo();
      expect(view.lines, ['The Title', 'Hello world', 'A point']);
    });

    test('WONEPRPC106-10: a script-created block can be annotated [0922]', () {
      // A block id is the D2 §4.1 anchor, and `Node.toJson` emits none — the
      // editor mints one on load and the C1 codec stamps it on the next write.
      // So a block a *script* created carried no id until somebody opened the
      // section in the editor, and a comment written against it in the meantime
      // anchored to nothing.
      final document = _doc();
      final view = _view(document);

      final first = view.appendParagraph('One');
      final second = view.appendParagraph('Two');

      expect(first.id, isNotNull);
      expect(second.id, isNotNull);
      expect(first.id, isNot(second.id), reason: 'and they are distinct');
      expect(first.id, startsWith('s-'),
          reason: 'the prefix is what makes a collision with an editor-minted '
              'nanoid impossible rather than unlikely');

      // The anchor resolves, which is the whole point of having one.
      final section = document.sections[_idText]!;
      expect(webworkSectionPlainText(section, blockId: first.id!), 'One');
      expect(webworkSectionPlainText(section, blockId: second.id!), 'Two');
      expect(webworkSectionHasBlock(section, first.id!), isTrue);
    });

    test('WONEPRPC106-9: the block-text emitter is total over the IR [0922]',
        () {
      // The exhaustive `switch` is a compile-time obligation, so this is the
      // behavioural half: every variant answers, and the ones that answer with
      // nothing do so by decision rather than by omission.
      const blocks = <WebworkSerializedBlock>[
        WebworkHeadingBlock(1, 'H'),
        WebworkParagraphBlock('P'),
        WebworkListItemBlock('L'),
        WebworkCodeBlock(language: 'dart', source: 'var x = 1;'),
        WebworkDividerBlock(),
        WebworkPageBreakBlock(),
        WebworkMarkerBlock(WebworkMarkerKind.cycle, 'M'),
      ];
      expect(
          [for (final block in blocks) webworkSerializedBlockText(block)],
          ['H', 'P', 'L', 'var x = 1;', '', '', 'M']);
      expect(
          webworkSerializedBlockText(const WebworkTableBlock([
            ['a', 'b'],
            ['c', ''],
          ])),
          'a b c');
    });
  });
}
