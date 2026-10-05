/// woneqrb6 — the D5 §7 visitor expands a sheet's section cell and a
/// script's embed marker **in place**, by the D5 §1.1 placement rule the frame
/// applies (`webworkUnplacedEmbeds`).
///
/// A table cell cannot hold a block stream, so a section cell shows the
/// reference label (`↳ <headline>`) and the section follows immediately after
/// the table, in cell order (D7 §7). A script's marker splits the fence: the
/// code before, the section, the code after (D33 §7). Only the slots no body
/// places come after the body, once. Every consumer of the stream — print,
/// clipboard, the model's context — gets the placement from the one walk.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = 'b6000000-0000-4000-8000-000000000001';
const idSheet = 'b6000000-0000-4000-8000-0000000000a1';
const idScript = 'b6000000-0000-4000-8000-0000000000b1';
const idNotes = 'b6000000-0000-4000-8000-0000000000c1';
const idOther = 'b6000000-0000-4000-8000-0000000000c2';
const idHost = 'b6000000-0000-4000-8000-0000000000d1';
const idMissing = 'b6000000-0000-4000-8000-0000000000ff';

final t0 = DateTime.utc(2026, 10, 5, 9);

const plain = WebworkPlainTextEmitter();
const html = WebworkHtmlEmitter();

WebworkChild slot(String id) =>
    WebworkChild(ref: WebworkRef.section(id), embedded: true);

Map<String, Object?> paragraph(String id, String text) => {
      'id': id,
      'type': 'paragraph',
      'data': {
        'delta': [
          {'insert': text},
        ],
      },
    };

Map<String, Object?> embed(String id, String ref) => {
      'id': id,
      'type': webworkEmbedBlockType,
      'data': {webworkEmbedRefKey: ref},
    };

WebworkSection section(
  String id,
  String headline,
  WebworkSectionType type,
  Map<String, Object?> content, {
  List<WebworkChild> children = const [],
}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: type,
      created: t0,
      modified: t0,
      content: content,
      children: children,
    );

WebworkSection text(String id, String headline, List<Map<String, Object?>> b,
        {List<WebworkChild> children = const []}) =>
    section(id, headline, WebworkSectionType.text,
        {'format': webworkDocFormat, 'blocks': b},
        children: children);

WebworkSection notes() =>
    text(idNotes, 'Notes', [paragraph('n0', 'note text')]);

/// A sheet with a value in A1, a section cell in B1 and a value in A2.
WebworkSection sheet(String cellRef, {List<WebworkChild>? children}) =>
    section(
      idSheet,
      'Budget',
      WebworkSectionType.spreadsheet,
      {
        'cells': {
          'A1': {'value': 2},
          'B1': {r'$ref': cellRef},
          'A2': {'value': 3},
        },
      },
      children: children ?? [slot(cellRef.substring(1))],
    );

String marker(String id, {String indent = ''}) =>
    webworkScriptEmbedMarkerLine(WebworkRef.section(id), indent: indent);

WebworkSection script(
  String id,
  String headline,
  String source, {
  List<WebworkChild> children = const [],
}) =>
    section(id, headline, WebworkSectionType.script,
        {'language': 'dart', 'source': source},
        children: children);

WebworkDocument documentWith(List<WebworkSection> sections,
    {String? rootId}) {
  final document = WebworkDocument(rootId: rootId ?? idRoot);
  if (rootId == null) {
    document.attachSection(WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      created: t0,
      modified: t0,
      children: [
        for (final s in sections) WebworkChild(ref: WebworkRef.section(s.id)),
      ],
    ));
  }
  for (final s in sections) {
    document.attachSection(s);
  }
  return document;
}

List<String> lines(WebworkDocument document, String rootId,
        {WebworkSerializeTarget target = WebworkSerializeTarget.clipboard}) =>
    plain.emit(WebworkSerializeVisitor()
        .serialize(document, rootId,
            profile: WebworkSerializeProfile(target: target))
        .blocks);

WebworkSerializedStream stream(WebworkDocument document, String rootId) =>
    WebworkSerializeVisitor().serialize(document, rootId);

int count(String haystack, String needle) =>
    needle.allMatches(haystack).length;

void main() {
  group('WONEQRB6-1 a sheet section cell expands at its cell', () {
    test('WONEQRB6-1a: plain text — the label in the cell, the section right '
        'after the table, once [1005]', () {
      final d = documentWith([sheet('#$idNotes'), notes()]);
      expect(lines(d, idSheet), [
        '# Budget',
        '| 2 | ↳ Notes |',
        '| 3 |  |',
        '## Notes',
        'note text',
      ]);
    });

    test('WONEQRB6-1b: HTML — the label in the <td>, the embed section '
        'directly after </table>, once [1005]', () {
      final d = documentWith([sheet('#$idNotes'), notes()]);
      final out = html.emit(stream(d, idSheet).blocks);
      expect(out, contains('<td>↳ Notes</td>'));
      expect(
          out,
          contains('</table>\n'
              '<section class="webwork-embed" data-ref="#$idNotes" '
              'data-section="$idNotes">\n'
              '<h2>Notes</h2>'));
      expect(count(out, 'webwork-embed'), 1);
      expect(count(out, 'note text'), 1);
    });

    test('WONEQRB6-1c: inside a text host the section comes before the '
        "host's next block, not after the host's body [1005]", () {
      final d = documentWith([
        text(idHost, 'Host', [
          paragraph('p0', 'before'),
          embed('e', '#$idSheet'),
          paragraph('p1', 'after'),
        ], children: [slot(idSheet)]),
        sheet('#$idNotes'),
        notes(),
      ]);
      expect(lines(d, idHost), [
        '# Host',
        'before',
        '## Budget',
        '| 2 | ↳ Notes |',
        '| 3 |  |',
        '### Notes',
        'note text',
        'after',
      ]);
    });

    test('WONEQRB6-1d: the projection alone places the cell — the label and '
        'an unexpanded embed block after the table, in row-major cell order '
        '[1005]', () {
      final s = section(
        idSheet,
        'Budget',
        WebworkSectionType.spreadsheet,
        {
          'cells': {
            'B2': {r'$ref': '#$idOther'},
            'A1': {r'$ref': '#$idNotes'},
          },
        },
      );
      final blocks = const WebworkSheetCodec().projectBody(
        WebworkProjectionContext(
          section: s,
          document: documentWith([s, notes()]),
        ),
      );
      expect(blocks, hasLength(3));
      final table = blocks.first as WebworkTableBlock;
      expect(table.rows, [
        ['↳ Notes', ''],
        ['', '↳ #$idOther'],
      ]);
      expect(
        [for (final b in blocks.skip(1)) (b as WebworkEmbedBlock).ref.sectionId],
        [idNotes, idOther],
      );
      expect(
        [for (final b in blocks.skip(1)) (b as WebworkEmbedBlock).blocks],
        everyElement(isEmpty),
        reason: 'expansion is the visitor\'s',
      );
    });
  });

  group('WONEQRB6-2 a script marker expands at its line', () {
    test('WONEQRB6-2a: the code before, the section, the code after [1005]',
        () {
      final d = documentWith([
        script(
          idScript,
          'Build',
          'void main() {\n${marker(idNotes, indent: '  ')}\n  print(1);\n}\n',
          children: [slot(idNotes)],
        ),
        notes(),
      ]);
      expect(lines(d, idScript), [
        '# Build',
        '```dart',
        'void main() {',
        '```',
        '## Notes',
        'note text',
        '```dart',
        '  print(1);',
        '}',
        '',
        '```',
      ]);
      final out = html.emit(stream(d, idScript).blocks);
      expect(
          out,
          contains('<pre><code class="language-dart">void main() {</code></pre>\n'
              '<section class="webwork-embed" data-ref="#$idNotes" '
              'data-section="$idNotes">\n'
              '<h2>Notes</h2>\n'
              '<p>note text</p>\n'
              '</section>\n'
              '<pre><code class="language-dart">  print(1);\n}\n</code></pre>'));
      expect(count(out, 'note text'), 1);
    });

    test('WONEQRB6-2b: a marker on the first or last line leaves no empty '
        'region; two markers split into three places [1005]', () {
      final d = documentWith([
        script(
          idScript,
          'Build',
          '${marker(idNotes)}\nmiddle();\n${marker(idOther)}',
          children: [slot(idNotes), slot(idOther)],
        ),
        notes(),
        text(idOther, 'Other', [paragraph('o0', 'other text')]),
      ]);
      expect(lines(d, idScript), [
        '# Build',
        '## Notes',
        'note text',
        '```dart',
        'middle();',
        '```',
        '## Other',
        'other text',
      ]);
    });

    test('WONEQRB6-2c: a marker with no slot is the placeholder at its line '
        'and is not resolved; a slot with no marker is the placeholder after '
        'the source and is not expanded after the body [1005]', () {
      final d = documentWith([
        script(
          idScript,
          'Build',
          'a();\n${marker(idNotes)}\nb();',
          // The slot names Other, the marker names Notes: neither meets.
          children: [slot(idOther)],
        ),
        notes(),
        text(idOther, 'Other', [paragraph('o0', 'other text')]),
      ]);
      final s = stream(d, idScript);
      expect(plain.emit(s.blocks), [
        '# Build',
        '```dart',
        'a();',
        '```',
        '[${webworkScriptUnmatchedMarkerLabel('#$idNotes')}]',
        '```dart',
        'b();',
        '```',
        '[${webworkScriptUnmarkedSlotLabel(WebworkRef.section(idOther))}]',
      ]);
      expect(plain.emit(s.blocks).join('\n'), isNot(contains('other text')),
          reason: 'the body drew the slot\'s placeholder; the visitor does '
              'not expand it a second time after the body');
      expect(s.warnings, isEmpty,
          reason: 'a mismatch is a placeholder, not a broken reference');
    });

    test('WONEQRB6-2d: the placeholder sentences are the ones the script '
        'body draws [1005]', () {
      expect(webworkScriptUnmatchedMarkerLabel('#x'),
          'No embedded section is attached for this marker: #x');
      expect(webworkScriptUnmarkedSlotLabel(WebworkRef.section(idOther)),
          'Embedded section with no marker in the source: #$idOther');
    });
  });

  test('WONEQRB6-3: a host with one placed and one unplaced slot expands the '
      'unplaced one after the body, once, in slot order [1005]', () {
    final d = documentWith([
      sheet('#$idNotes', children: [slot(idOther), slot(idNotes)]),
      notes(),
      text(idOther, 'Other', [paragraph('o0', 'other text')]),
    ]);
    expect(lines(d, idSheet), [
      '# Budget',
      '| 2 | ↳ Notes |',
      '| 3 |  |',
      '## Notes',
      'note text',
      '## Other',
      'other text',
    ]);
    final s = stream(d, idSheet);
    expect(s.warnings, isEmpty);
    expect(
      [for (final c in webworkUnplacedEmbeds(d.sections[idSheet]!)) c.ref],
      [WebworkRef.section(idOther)],
      reason: 'the frame\'s rule and the visitor\'s are one',
    );
  });

  test('WONEQRB6-4: nested — a sheet cell holding a script whose marker holds '
      'a text section, each one level below its host [1005]', () {
    final d = documentWith([
      sheet('#$idScript'),
      script(
        idScript,
        'Build',
        'run();\n${marker(idNotes)}\ndone();',
        children: [slot(idNotes)],
      ),
      notes(),
    ]);
    expect(lines(d, idSheet), [
      '# Budget',
      '| 2 | ↳ Build |',
      '| 3 |  |',
      '## Build',
      '```dart',
      'run();',
      '```',
      '### Notes',
      'note text',
      '```dart',
      'done();',
      '```',
    ]);
  });

  group('WONEQRB6-5 the §6 guards hold for the newly placed embeds', () {
    test('WONEQRB6-5a: a cycle through a sheet cell is a non-expanding marker '
        '[1005]', () {
      final d = documentWith([
        sheet('#$idHost'),
        text(idHost, 'Host', [embed('e', '#$idSheet')],
            children: [slot(idSheet)]),
      ]);
      final s = stream(d, idSheet);
      expect(plain.emit(s.blocks), [
        '# Budget',
        '| 2 | ↳ Host |',
        '| 3 |  |',
        '## Host',
        '[cycle: Budget]',
      ]);
      expect(s.warnings.single, contains('cycle'));
    });

    test('WONEQRB6-5b: the depth-8 limit through a chain of markers [1005]',
        () {
      String id(int n) => 'b6000000-0000-4000-8000-0000000000e${n.toRadixString(16)}';
      final chain = [
        for (var n = 1; n <= 10; n++)
          script(
            id(n),
            'S$n',
            n < 10 ? marker(id(n + 1)) : 'leaf();',
            children: [if (n < 10) slot(id(n + 1))],
          ),
      ];
      final d = documentWith(chain);
      final s = stream(d, id(1));
      final out = plain.emit(s.blocks);
      expect(out, contains('# S1'));
      expect(out, contains('${'#' * 6} S6'));
      // S7 onwards is past level 6 — a bold paragraph, §6.
      expect(out, contains('**S9**'));
      expect(out, contains('[embedded section: S10]'));
      expect(out, isNot(contains('leaf();')));
      expect(s.warnings.single, contains('nesting limit'));
    });

    test('WONEQRB6-5c: an unresolved section cell — not there, and not loaded '
        '— shows the reference in the cell and the marker after the table '
        '[1005]', () {
      final d = documentWith([
        section(
          idSheet,
          'Budget',
          WebworkSectionType.spreadsheet,
          {
            'cells': {
              'A1': {r'$ref': '#$idMissing'},
              'B1': {r'$ref': 'other.webwork#$idNotes'},
            },
          },
          children: [
            slot(idMissing),
            const WebworkChild(
              ref: WebworkRef(
                  documentLocator: 'other.webwork', sectionId: idNotes),
              embedded: true,
            ),
          ],
        ),
      ]);
      final s = stream(d, idSheet);
      expect(plain.emit(s.blocks), [
        '# Budget',
        '| ↳ #$idMissing | ↳ other.webwork#$idNotes |',
        '[unresolved reference: #$idMissing]',
        '[reference to an unopened document: other.webwork#$idNotes]',
      ]);
      expect(s.unloadedDocuments, {'other.webwork'});
      expect(s.warnings, hasLength(2));
    });
  });

  test('WONEQRB6-6: the model context (D13 §3) shows the same placement '
      '[1005]', () {
    final d = documentWith([
      sheet('#$idScript'),
      script(idScript, 'Build', 'run();\n${marker(idNotes)}\ndone();',
          children: [slot(idNotes)]),
      notes(),
    ]);
    final page = webworkRenderContext(document: d, rootId: idSheet).pages.single;
    expect(page.text, '# Budget\n\n'
        '| 2 | ↳ Build |\n'
        '| 3 |  |\n'
        '## Build\n'
        '```dart\n'
        'run();\n'
        '```\n'
        '### Notes\n'
        'note text\n'
        '```dart\n'
        'done();\n'
        '```');
    expect(count(page.text, 'note text'), 1);
  });

  test('WONEQRB6-7: print and clipboard carry the placement from the one walk '
      '[1005]', () {
    final d = documentWith([
      sheet('#$idNotes'),
      notes(),
    ]);
    final printed = webworkRenderPrint(
      document: d,
      rootId: idSheet,
      request: const WebworkPrintRequest(),
    );
    expect(printed.html, contains('<td>↳ Notes</td>'));
    expect(printed.html, contains('</table>\n<section class="webwork-embed"'));
    expect(count(printed.html, 'note text'), 1);
    final copied = webworkRenderClipboard(document: d, rootId: idSheet);
    expect(copied.text, contains('| 2 | ↳ Notes |\n| 3 |  |\n## Notes'));
    expect(copied.html, contains('</table>\n<section class="webwork-embed"'));
  });
}
