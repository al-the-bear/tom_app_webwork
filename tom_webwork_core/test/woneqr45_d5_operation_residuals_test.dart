/// woneqr45 — the D5 residuals the conformance ledger found (F6 rows 4 and
/// 22, the §6 indent finding), core half.
///
/// * §1.2: a sheet range holding a section cell is refused, as a text range
///   holding an embed block already was. The cell used to move into the new
///   sheet and leave the host's slot behind with nothing placing it.
/// * §9: every structural operation is a set of D2 §2.3 calls in one group.
///   The table below is §9's, asserted against what each operation records —
///   including merge resolution, which wrote a conflict's chosen version by
///   detaching the section and attaching another.
/// * §6: list indents compose additively across nested embeds in the §7
///   visitor: an embed under a list item stands at that item's depth, and
///   what it holds is indented from there, once.
library;

import 'package:tom_formula/tom_formula.dart';
import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = '45000000-0000-4000-8000-000000000001';
const idHost = '45000000-0000-4000-8000-000000000002';
const idNew = '45000000-0000-4000-8000-000000000003';
const idPart = '45000000-0000-4000-8000-000000000004';
const idEmbedded = '45000000-0000-4000-8000-000000000005';

const libLoc = '/w/lib.webwork';
const hostLoc = '/w/host.webwork';
const idLibRoot = '45000000-0000-4000-8000-0000000000a0';
const idLibA = '45000000-0000-4000-8000-0000000000a1';

final t0 = DateTime.utc(2026, 10, 4, 9);

Map<String, Object?> paragraph(String id, String text) => {
      'id': id,
      'type': 'paragraph',
      'data': {
        'delta': [
          {'insert': text},
        ],
      },
    };

Map<String, Object?> listItem(String id, String text,
        {List<Map<String, Object?>> children = const []}) =>
    {
      'id': id,
      'type': 'bulleted_list',
      'data': {
        'delta': [
          {'insert': text},
        ],
      },
      if (children.isNotEmpty) 'children': children,
    };

Map<String, Object?> embed(String id, String ref) => {
      'id': id,
      'type': webworkEmbedBlockType,
      'data': {webworkEmbedRefKey: ref},
    };

WebworkSection text(String id, String headline, List<Map<String, Object?>> b,
        {List<WebworkChild>? children}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      created: t0,
      modified: t0,
      content: {'format': webworkDocFormat, 'blocks': b},
      children: children,
    );

WebworkDocument documentWith(List<WebworkSection> sections) {
  final document = WebworkDocument(rootId: idRoot)
    ..attachSection(WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      created: t0,
      modified: t0,
      children: [
        for (final s in sections) WebworkChild(ref: WebworkRef.section(s.id)),
      ],
    ));
  for (final section in sections) {
    document.attachSection(section);
  }
  return document;
}

String Function() counter([String prefix = 'n']) {
  var next = 0;
  return () => '$prefix${next++}';
}

// ── §9: the D2 calls a recorded group is made of ───────────────────────────

/// Collects the one top-level inverse each operation records.
class _Recorder implements WebworkMutationRecorder {
  final List<WebworkMutation> entries = [];

  @override
  void record(WebworkMutation mutation) => entries.add(mutation);

  @override
  void recordAnnotation(WebworkAnnotationEdit edit) =>
      throw UnsupportedError('no annotation is recorded in this test');

  @override
  Future<T> group<T>(String label, Future<T> Function() body) => body();
}

/// The D2 §2.3 calls behind [mutation], named as D5 §9 names them.
///
/// The inverse kinds are what the document records, so this is what was
/// called: a [WebworkSectionAdded] is `createSection` (or its structural half,
/// `attachSection`), a [WebworkSectionRemoved] `deleteSection`, a
/// [WebworkChildrenEdit] the slot calls (`insertChild` / `removeChild` /
/// `setChildren` — one primitive), a [WebworkConflictEdit] the §8.4 record's
/// retirement. A [WebworkSectionEdit] names the field updates it reverses —
/// a group keeps one per section, so the fields that differ between its
/// capture and the section now are the `update*` calls made.
Set<String> d2Calls(WebworkMutation mutation, WebworkDocument document) {
  final calls = <String>{};
  void walk(WebworkMutation m) {
    switch (m) {
      case WebworkMutationGroup():
        m.steps.forEach(walk);
      case WebworkSectionAdded():
        calls.add('createSection');
      case WebworkSectionRemoved():
        calls.add('deleteSection');
      case WebworkChildrenEdit():
        calls.add('slots');
      case WebworkConflictEdit():
        calls.add('resolveConflict');
      case WebworkSectionEdit():
        final now = document.sections[m.sectionId];
        if (now == null) break;
        if (!webworkDeepEquals(m.previousContent, now.content)) {
          calls.add('updateContent');
        }
        if (m.previousHeadline != now.headline) calls.add('updateHeadline');
        if (!webworkDeepEquals(m.previousCategories, now.categories)) {
          calls.add('updateCategories');
        }
        if (m.previousType != now.type) calls.add('updateType');
      case WebworkPreferencesEdit():
        calls.add('updatePreferences');
    }
  }

  walk(mutation);
  return calls;
}

/// One row of the §9 table: an operation, the document it runs on, and the
/// calls it is.
class _Row {
  final String operation;
  final WebworkDocument Function() document;
  final void Function(WebworkDocument document) run;
  final Set<String> calls;

  const _Row(this.operation, this.document, this.run, this.calls);
}

WebworkDocument _hostWithPart() {
  final part = text(idPart, 'Part', [paragraph('p1', 'Moved back')]);
  final host = text(idHost, 'Host', [
    paragraph('h1', 'Before'),
    embed('e1', '#$idPart'),
  ], children: [
    const WebworkChild(ref: WebworkRef.section(idPart), embedded: true),
  ]);
  return documentWith([host])..attachSection(part);
}

WebworkSection _versionOf(WebworkDocument d,
        {String? headline, String? body, List<String>? categories}) =>
    WebworkSection(
      id: idHost,
      headline: headline ?? d.sections[idHost]!.headline,
      type: WebworkSectionType.text,
      created: t0,
      modified: t0,
      categories: categories ?? d.sections[idHost]!.categories,
      content: body == null
          ? d.sections[idHost]!.content
          : {
              'format': webworkDocFormat,
              'blocks': [paragraph('h1', body)],
            },
      children: d.sections[idHost]!.children,
    );

WebworkDocument _conflicted() {
  final d = documentWith(
      [text(idHost, 'Host', [paragraph('h1', 'ours')])]);
  d.recordConflict(TomConflictRecord<WebworkSection>(
    key: idHost,
    retained: _versionOf(d, body: 'theirs'),
  ));
  return d;
}

final _rows = <_Row>[
  _Row(
    'Extract (§1)',
    () => documentWith([
      text(idHost, 'Host', [paragraph('h1', 'Keep'), paragraph('h2', 'Go')]),
    ]),
    (d) => webworkExtractSelection(
      host: d.sections[idHost]!,
      selection: const WebworkBlockRange(1, 1),
      target: WebworkSectionType.text,
      newSectionId: idNew,
      newId: counter(),
    ),
    {'createSection', 'updateContent', 'slots'},
  ),
  _Row(
    'Extract, type-changing (§2)',
    () => documentWith([
      text(idHost, 'Host', [paragraph('h1', 'Keep'), paragraph('h2', 'Go')]),
    ]),
    (d) => webworkExtractSelection(
      host: d.sections[idHost]!,
      selection: const WebworkBlockRange(1, 1),
      target: WebworkSectionType.todo,
      newSectionId: idNew,
      newId: counter(),
    ),
    {'createSection', 'updateContent', 'slots'},
  ),
  _Row(
    'Inline (§3.1)',
    _hostWithPart,
    (d) => webworkInlineEmbedded(
      host: d.sections[idHost]!,
      ref: const WebworkRef.section(idPart),
      newId: counter(),
    ),
    {'updateContent', 'slots', 'deleteSection'},
  ),
  _Row(
    'Inline, copy variant (§3.1)',
    _hostWithPart,
    (d) => webworkInlineEmbedded(
      host: d.sections[idHost]!,
      ref: const WebworkRef.section(idPart),
      newId: counter(),
      mode: WebworkInlineMode.copy,
    ),
    {'updateContent', 'slots'},
  ),
  _Row(
    'Reference (§3.2)',
    () => documentWith([
      WebworkSection(
        id: idHost,
        headline: 'Host',
        type: WebworkSectionType.container,
        created: t0,
        modified: t0,
      ),
      text(idPart, 'Part', [paragraph('p1', 'Shown twice')]),
    ]),
    (d) => webworkInsertReference(
      host: d.sections[idHost]!,
      ref: const WebworkRef.section(idPart),
      newId: counter(),
      embedded: false,
    ),
    {'slots'},
  ),
  _Row(
    'Reference, embedded in a body (§3.2)',
    () => documentWith([
      text(idHost, 'Host', [paragraph('h1', 'Here')]),
      text(idPart, 'Part', [paragraph('p1', 'Shown twice')]),
    ]),
    (d) => webworkInsertReference(
      host: d.sections[idHost]!,
      ref: const WebworkRef.section(idPart),
      newId: counter(),
    ),
    {'updateContent', 'slots'},
  ),
  _Row(
    'Integrate (§4)',
    () => documentWith([
      text(idHost, 'Host', [
        paragraph('h1', 'Here'),
        embed('e1', 'lib.webwork#$idLibA'),
      ], children: [
        WebworkChild(
            ref: WebworkRef.parse('lib.webwork#$idLibA'), embedded: true),
      ]),
    ]),
    (d) => webworkIntegrateReferences(
      host: d,
      integrations: const [
        WebworkIntegration(
            sourceLocator: libLoc, mode: WebworkIntegrationMode.shallow),
      ],
      resolver: WebworkOpenDocuments({
        hostLoc: d,
        libLoc: WebworkDocument.of(rootId: idLibRoot, sections: [
          WebworkSection(
            id: idLibRoot,
            headline: 'Library',
            type: WebworkSectionType.container,
            created: t0,
            modified: t0,
            children: [const WebworkChild(ref: WebworkRef.section(idLibA))],
          ),
          text(idLibA, 'Chapter', [paragraph('a1', 'From the library')]),
        ]),
      }),
      hostEncrypted: false,
    ),
    {'createSection', 'updateContent', 'slots'},
  ),
  _Row(
    'Merge resolve (§5), a version',
    _conflicted,
    (d) => webworkResolveSectionConflict(
      d,
      idHost,
      _versionOf(d,
          headline: 'Host, theirs', body: 'theirs', categories: ['+review']),
    ),
    {'updateContent', 'updateHeadline', 'updateCategories', 'resolveConflict'},
  ),
  _Row(
    'Merge resolve (§5), a deletion',
    _conflicted,
    (d) => webworkResolveSectionConflict(d, idHost, null),
    {'slots', 'deleteSection', 'resolveConflict'},
  ),
];

void main() {
  group('WONEQR45-1 D5 §1.2 — a sheet range holding a section cell', () {
    WebworkDocument sheetDocument() {
      final d = documentWith([
        WebworkSection(
          id: idHost,
          headline: 'Budget',
          type: WebworkSectionType.spreadsheet,
          created: t0,
          modified: t0,
          content: {
            'cells': {
              'A1': {'value': 'Rent'},
              'B1': {'value': 10},
              'A2': {r'$ref': '#$idEmbedded'},
              'B2': {'value': 20},
            },
          },
          children: [
            const WebworkChild(
                ref: WebworkRef.section(idEmbedded), embedded: true),
          ],
        ),
      ]);
      d.attachSection(text(idEmbedded, 'Notes', [paragraph('n1', 'x')]));
      return d;
    }

    test('WONEQR45-1a: is refused naming the cell, and nothing is written '
        '[1004]', () {
      final d = sheetDocument();
      final host = d.sections[idHost]!;
      final before = Map<String, Object?>.of(host.content);
      final count = d.sections.length;
      final recorder = _Recorder();
      d.recorder = recorder;

      expect(
        () => webworkExtractSelection(
          host: host,
          selection: WebworkCellRange(CellRect.parse('A1:B2')),
          target: WebworkSectionType.spreadsheet,
          newSectionId: idNew,
          newId: counter(),
        ),
        throwsA(isA<WebworkExtractionRefused>()
            .having((e) => e.itemIds, 'itemIds', ['A2'])
            .having((e) => e.reason, 'reason', contains('already a part'))
            .having((e) => e.reason, 'reason', contains('A2'))),
      );
      expect(host.content, before);
      expect(host.children.single.ref, const WebworkRef.section(idEmbedded));
      expect(d.sections, hasLength(count));
      expect(recorder.entries, isEmpty);
    });

    test('WONEQR45-1b: is refused for every target, not only a sheet [1004]',
        () {
      for (final target in webworkExtractionTargets(
          WebworkSectionType.spreadsheet)) {
        expect(
          () => webworkExtractSelection(
            host: sheetDocument().sections[idHost]!,
            selection: WebworkCellRange(CellRect.parse('A2:B2')),
            target: target,
            newSectionId: idNew,
            newId: counter(),
          ),
          throwsA(isA<WebworkExtractionRefused>()),
          reason: target.name,
        );
      }
    });

    test('WONEQR45-1c: a range beside the section cell still extracts, and '
        'the cell keeps its place [1004]', () {
      final d = sheetDocument();
      final host = d.sections[idHost]!;
      webworkExtractSelection(
        host: host,
        selection: WebworkCellRange(CellRect.parse('B1:B2')),
        target: WebworkSectionType.spreadsheet,
        newSectionId: idNew,
        newId: counter(),
      );
      final left = const WebworkSheetCodec().sheetFromSection(host);
      expect(left.cells[CellAddress.parse('A2')]!.ref,
          const WebworkRef.section(idEmbedded));
      expect(left.cells[CellAddress.parse('B1')]!.ref,
          const WebworkRef.section(idNew));
    });
  });

  group('WONEQR45-2 D5 §9 — merge resolution through the update operations',
      () {
    test('WONEQR45-2a: the chosen version is written into the same section '
        'object, and no section is removed or added [1004]', () {
      final d = _conflicted();
      final live = d.sections[idHost]!;
      final recorder = _Recorder();
      d.recorder = recorder;

      webworkResolveSectionConflict(d, idHost, _versionOf(d, body: 'theirs'));

      expect(identical(d.sections[idHost], live), isTrue,
          reason: 'an edit of the section, not a replacement of it');
      expect(const WebworkRichTextCodec().textLines(live.content), ['theirs']);
      expect(d.conflictFor(idHost), isNull);
      expect(recorder.entries, hasLength(1), reason: 'one group (D2 §7)');
      final steps = (recorder.entries.single as WebworkMutationGroup).steps;
      expect(steps.whereType<WebworkSectionAdded>(), isEmpty);
      expect(steps.whereType<WebworkSectionRemoved>(), isEmpty);
      expect(steps.last, isA<WebworkConflictEdit>(),
          reason: 'the record retires after the write (§8.4)');
    });

    test('WONEQR45-2b: undo restores the version and the record; redo '
        'settles both again [1004]', () async {
      final d = _conflicted();
      final stack = WebworkUndoStack(d);
      addTearDown(stack.dispose);
      webworkResolveSectionConflict(d, idHost, _versionOf(d, body: 'theirs'));
      expect(stack.undoCount, 1);

      await stack.undo();
      expect(const WebworkRichTextCodec().textLines(d.sections[idHost]!.content),
          ['ours']);
      expect(d.conflictFor(idHost), isNotNull);

      await stack.redo();
      expect(const WebworkRichTextCodec().textLines(d.sections[idHost]!.content),
          ['theirs']);
      expect(d.conflictFor(idHost), isNull);
    });

    test('WONEQR45-2c: confirming the version already live writes only the '
        'retirement [1004]', () {
      final d = _conflicted();
      final recorder = _Recorder();
      d.recorder = recorder;
      webworkResolveSectionConflict(d, idHost, d.sections[idHost]!.clone());
      expect(d2Calls(recorder.entries.single, d), {'resolveConflict'});
    });

    test('WONEQR45-2d: a version the document no longer holds is attached '
        'again [1004]', () {
      final d = _conflicted();
      final chosen = _versionOf(d, body: 'theirs');
      d.deleteSection(idHost);
      webworkResolveSectionConflict(d, idHost, chosen);
      expect(d.sections[idHost], isNotNull);
      expect(d.conflictFor(idHost), isNull);
    });

    test('WONEQR45-2e: a triple from any caller is a conflict, with the '
        'merge\'s own choice of winner [1004]', () {
      final d = _conflicted();
      final older = _versionOf(d, body: 'older');
      final newer = WebworkSection(
        id: idHost,
        headline: 'Host',
        type: WebworkSectionType.text,
        created: t0,
        modified: t0.add(const Duration(hours: 1)),
        content: _versionOf(d, body: 'newer').content,
      );
      expect(
          webworkSectionConflict(
                  sectionId: idHost, ours: older, theirs: newer)
              .chosen,
          same(newer));
      expect(
          webworkSectionConflict(
                  sectionId: idHost, ours: null, theirs: older)
              .chosen,
          same(older),
          reason: 'an edit beats a deletion');
      expect(
        () => webworkSectionConflict(
            sectionId: idHost, ours: null, theirs: null),
        throwsArgumentError,
      );
    });
  });

  group('WONEQR45-2 D5 §9 — the operation ↔ model mapping', () {
    for (final row in _rows) {
      test('WONEQR45-2m ${row.operation}: ${row.calls.join(' + ')} in one '
          'group [1004]', () {
        final d = row.document();
        final recorder = _Recorder();
        d.recorder = recorder;
        row.run(d);
        expect(recorder.entries, hasLength(1),
            reason: 'one composite undo group');
        expect(d2Calls(recorder.entries.single, d), row.calls);
      });
    }

    test('WONEQR45-2z: the table covers every structural operation D5 §9 '
        'lists [1004]', () {
      final named = {for (final r in _rows) r.operation.split(' (').first};
      expect(named, containsAll(
          ['Extract', 'Inline', 'Reference', 'Integrate', 'Merge resolve']));
    });
  });

  group('WONEQR45-3 D5 §6 — indent composition in the §7 visitor', () {
    // Host: "h0" at 0, then a list item at 0 whose child (indent 1) is an
    // embed of B. B: "b0" at 0, "b1" under it at 1, then an embed of C at 0.
    // C: "c0" at 0, then an embed of D at 0. D: "d0" at 0.
    const idB = '45000000-0000-4000-8000-0000000000b0';
    const idC = '45000000-0000-4000-8000-0000000000c0';
    const idD = '45000000-0000-4000-8000-0000000000d0';

    WebworkDocument nested() => documentWith([
          text(idHost, 'Host', [
            listItem('h0', 'h0', children: [embed('eb', '#$idB')]),
          ], children: [
            const WebworkChild(ref: WebworkRef.section(idB), embedded: true),
          ]),
        ])
          ..attachSection(text(idB, 'B', [
            listItem('b0', 'b0', children: [listItem('b1', 'b1')]),
            embed('ec', '#$idC'),
          ], children: [
            const WebworkChild(ref: WebworkRef.section(idC), embedded: true),
          ]))
          ..attachSection(text(idC, 'C', [
            listItem('c0', 'c0'),
            embed('ed', '#$idD'),
          ], children: [
            const WebworkChild(ref: WebworkRef.section(idD), embedded: true),
          ]))
          ..attachSection(text(idD, 'D', [listItem('d0', 'd0')]));

    Map<String, int> indents(List<WebworkSerializedBlock> blocks) => {
          for (final block in blocks)
            ...switch (block) {
              WebworkListItemBlock(:final text, :final indent) => {
                  text: indent
                },
              WebworkEmbedBlock(:final blocks) => indents(blocks),
              _ => const <String, int>{},
            },
        };

    List<WebworkSerializedBlock> hostBlocks() => WebworkSerializeVisitor()
        .serialize(nested(), idHost)
        .blocks;

    test('WONEQR45-3a: what an embed holds is indented from where the embed '
        'stands, once per level [1004]', () {
      expect(indents(hostBlocks()), {
        'h0': 0,
        // B stands under h0, at 1: its own 0 and 1 are 1 and 2.
        'b0': 1,
        'b1': 2,
        // C stands at B's 0, which is 1; D at C's 0, which is 1.
        'c0': 1,
        'd0': 1,
      });
    });

    test('WONEQR45-3b: the embed block records where it stands, and the '
        'plain text emitter draws each line at its own indent [1004]', () {
      final blocks = hostBlocks();
      final b = blocks.whereType<WebworkEmbedBlock>().single;
      expect(b.indent, 1);
      final c = b.blocks.whereType<WebworkEmbedBlock>().single;
      expect(c.indent, 1,
          reason: 'C is at 0 in B, and B stands at 1: composed, not 1 + 1');

      final lines = const WebworkPlainTextEmitter().emit(blocks);
      expect(lines, containsAllInOrder([
        '- h0',
        '  - b0',
        '    - b1',
        '  - c0',
        '  - d0',
      ]));
    });

    test('WONEQR45-3c: the projection carries the list depth an embed sits '
        'at [1004]', () {
      final projected = const WebworkRichTextCodec()
          .project(nested().sections[idHost]!.content);
      expect(projected.whereType<WebworkEmbedBlock>().single.indent, 1);
    });
  });
}
