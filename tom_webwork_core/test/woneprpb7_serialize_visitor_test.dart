/// D5 §7 serialize visitor + the per-type projections it delegates to.
///
/// The load-bearing claim of this file is a **negative** one: the visitor owns
/// no per-type formatting. That is easy to assert once and lose forever, so it
/// is asserted three ways, none of which is a comment:
///
/// * **Equality.** For every body-bearing type, the visitor's plain text is the
///   type's own `plainTextLines(...)`, line for line. Not "looks similar" —
///   equal. If a future edit inlines a todo's `(priority, due …)` facets into
///   the visitor, the two stop agreeing here rather than in a user's clipboard.
/// * **Substitution.** Override one entry of the projection table with a
///   sentinel and the visitor's output for that type becomes the sentinel and
///   nothing else. There is no second path by which a body could reach the
///   stream.
/// * **Totality.** The table covers all nine `WebworkSectionType` values, and a
///   visitor handed an incomplete table throws rather than printing a section
///   as nothing.
///
/// The rest is the visitor's own three jobs — traversal (§7 walk order), §6
/// scope rebasing, and the §8 tree cut — plus the S9 password exclusion, which
/// is structural here for the same reason: a password body has no projection
/// that could emit a field.
library;

import 'dart:io';

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:tom_formula/tom_formula.dart';
import 'package:test/test.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const idRoot = 'f7000000-0000-4a5b-8c6d-000000000001';
const idText = 'f7000000-0000-4a5b-8c6d-000000000002';
const idTodo = 'f7000000-0000-4a5b-8c6d-000000000003';
const idSheet = 'f7000000-0000-4a5b-8c6d-000000000004';
const idCalendar = 'f7000000-0000-4a5b-8c6d-000000000005';
const idScript = 'f7000000-0000-4a5b-8c6d-000000000006';
const idPassword = 'f7000000-0000-4a5b-8c6d-000000000007';
const idBoard = 'f7000000-0000-4a5b-8c6d-000000000008';
const idTasks = 'f7000000-0000-4a5b-8c6d-000000000009';
const idDataset = 'f7000000-0000-4a5b-8c6d-00000000000c';
const idChild = 'f7000000-0000-4a5b-8c6d-00000000000a';
const idEmbedded = 'f7000000-0000-4a5b-8c6d-00000000000b';
const idMissing = 'f7000000-0000-4a5b-8c6d-0000000000ff';

const idItemA = 'a7000000-0000-4a5b-8c6d-00000000000a';
const idItemB = 'a7000000-0000-4a5b-8c6d-00000000000b';

const todoCodec = WebworkTodoCodec();
const boardCodec = WebworkBoardCodec();
const sheetCodec = WebworkSheetCodec();
const calendarCodec = WebworkCalendarCodec();
const scriptCodec = WebworkScriptCodec();
const richTextCodec = WebworkRichTextCodec();
const datasetCodec = WebworkDatasetCodec();
const plain = WebworkPlainTextEmitter();

WebworkDocument documentWith(List<WebworkSection> sections, {String? rootId}) {
  final document = WebworkDocument(rootId: rootId ?? sections.first.id);
  for (final section in sections) {
    document.attachSection(section);
  }
  return document;
}

WebworkSection container(String id, String headline, List<WebworkChild> kids) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.container,
      children: kids,
    );

/// The visitor's plain text for the whole run.
List<String> serializeLines(
  WebworkDocument document,
  String rootId, {
  WebworkSerializeProfile profile = const WebworkSerializeProfile(),
}) =>
    plain.emit(
      WebworkSerializeVisitor().serialize(document, rootId, profile: profile).blocks,
    );

// ---------------------------------------------------------------------------
// Fixtures — one section per body-bearing type, each with its own projection's
// expected output computed from the type, never spelled out here.
// ---------------------------------------------------------------------------

WebworkSection textSection() {
  final content = <String, Object?>{
    'format': webworkDocFormat,
    'blocks': [
      {
        'type': 'paragraph',
        'data': {
          'delta': [
            {'insert': 'First paragraph.'},
          ],
        },
      },
      {
        'type': 'heading',
        'data': {
          'level': 1,
          'delta': [
            {'insert': 'A body heading'},
          ],
        },
      },
      {
        'type': 'bulleted_list',
        'data': {
          'delta': [
            {'insert': 'A bullet'},
          ],
        },
      },
    ],
  };
  return WebworkSection(
    id: idText,
    headline: 'Notes',
    type: WebworkSectionType.text,
    content: content,
  );
}

/// A lightweight-row dataset (D25 §2.2 case 2) — the kind a wave-1 build both
/// stores and renders.
WebworkSection datasetSection() => WebworkSection(
      id: idDataset,
      headline: 'Clients',
      type: WebworkSectionType.dataset,
      content: const {
        'schema': [
          {'name': 'name', 'type': 'text'},
          {'name': 'tier', 'type': 'select', 'options': ['gold', 'silver']},
        ],
        'records': [
          {'id': '00000000-0000-4000-8000-0000000000e1', 'name': 'Acme', 'tier': 'gold'},
          {'id': '00000000-0000-4000-8000-0000000000e2', 'name': 'Globex', 'tier': 'silver'},
        ],
      },
    );

WebworkSection todoSection() {
  final section = WebworkSection(
    id: idTodo,
    headline: 'Tasks',
    type: WebworkSectionType.todo,
  );
  todoCodec.storeListInSection(
    section,
    WebworkTodoList(items: [
      TomItem(
        id: idItemA,
        headline: 'Ship it',
        priority: TomTodoPriority.high,
        due: DateTime.utc(2026, 8, 3),
      ),
      TomItem(
        id: idItemB,
        headline: 'Already done',
        status: TomTodoStatus.completed,
      ),
    ]),
  );
  return section;
}

WebworkSheet sampleSheet() => WebworkSheet(
      columns: const [
        WebworkSheetColumn(key: 'A'),
        WebworkSheetColumn(key: 'B'),
      ],
      cells: {
        const CellAddress(0, 1): FormulaCell.value(2),
        const CellAddress(1, 1): FormulaCell.formula('=A1*3'),
      },
    );

WebworkSection sheetSection() {
  final section = WebworkSection(
    id: idSheet,
    headline: 'Budget',
    type: WebworkSectionType.spreadsheet,
  );
  sheetCodec.storeSheetInSection(section, sampleSheet());
  return section;
}

List<CalendarAppointment> sampleAppointments() => [
      CalendarAppointment(
        id: 'ap-2',
        title: 'Retro',
        start: DateTime.utc(2026, 8, 5, 15),
        end: DateTime.utc(2026, 8, 5, 16),
        location: 'Room 2',
      ),
      CalendarAppointment(
        id: 'ap-1',
        title: 'Standup',
        start: DateTime.utc(2026, 8, 4, 9),
        end: DateTime.utc(2026, 8, 4, 9, 15),
      ),
    ];

WebworkSection calendarSection() {
  final section = WebworkSection(
    id: idCalendar,
    headline: 'Schedule',
    type: WebworkSectionType.calendar,
  );
  calendarCodec.storeAppointmentsInSection(section, sampleAppointments());
  return section;
}

const sampleScript = WebworkScript(source: 'void main() {\n  print(1);\n}');

WebworkSection scriptSection() {
  final section = WebworkSection(
    id: idScript,
    headline: 'Build',
    type: WebworkSectionType.script,
  );
  scriptCodec.storeScriptInSection(section, sampleScript);
  return section;
}

/// A kanban board plus the todo section its cards come from.
(WebworkSection board, WebworkSection tasks) boardSections() {
  final board = WebworkSection(
    id: idBoard,
    headline: 'Board',
    type: WebworkSectionType.kanban,
  );
  boardCodec.storeBoardInSection(
    board,
    boardCodec.boardFromContent({
      'columns': [
        {
          'name': 'Open',
          'match': {'type': 'todo', 'status': 'not-started'},
        },
        {
          'name': 'Done',
          'match': {'type': 'todo', 'status': 'completed'},
        },
      ],
    }),
  );
  final tasks = WebworkSection(
    id: idTasks,
    headline: 'Tasks',
    type: WebworkSectionType.todo,
  );
  todoCodec.storeListInSection(
    tasks,
    WebworkTodoList(items: [
      TomItem(id: idItemA, headline: 'Open one'),
      TomItem(
        id: idItemB,
        headline: 'Closed one',
        status: TomTodoStatus.completed,
      ),
    ]),
  );
  return (board, tasks);
}

void main() {
  group('§7 delegation — the visitor renders what the type renders', () {
    /// The shared assertion: run the visitor over a one-section document and
    /// compare everything after the headline line against the type's own
    /// plain-text projection.
    void expectsSameAsType(
      WebworkSection section,
      List<String> ownLines,
    ) {
      final document = documentWith([section]);
      final lines = serializeLines(document, section.id);
      expect(lines.first, '# ${section.headline}',
          reason: 'the visitor owns the headline; the type does not emit it');
      expect(lines.sublist(1), ownLines);
    }

    test('text — the rich-text projection, verbatim', () {
      final section = textSection();
      expectsSameAsType(section, richTextCodec.plainTextLines(section.content));
    });

    test('todo — the checkbox list the todo codec already produced', () {
      final section = todoSection();
      final own = todoCodec.plainTextLines(todoCodec.listFromSection(section));
      // Guard the facet formatting itself, so "equal to the type" cannot be
      // satisfied by both sides being empty.
      expect(own.first, '- [ ] Ship it (high, due 2026-08-03)');
      expect(own.last, '- [x] Already done');
      expectsSameAsType(section, own);
    });

    test('spreadsheet — computed values, not formulas', () {
      final section = sheetSection();
      final own = sheetCodec.plainTextLines(sampleSheet());
      expect(own.single, '| 2 | 6 |',
          reason: '§7: a printed sheet shows 6, never "=A1*3"');
      expectsSameAsType(section, own);
    });

    test('dataset — its stored rows as a table', () {
      final section = datasetSection();
      final own = datasetCodec.plainTextLines(
        WebworkDataset.fromSection(section),
        headline: section.headline,
      );
      // Guard the table itself, so "equal to the type" cannot be satisfied by
      // both sides being empty — the state this entry was in until woneprpc21.
      expect(own.first, '| name | tier |');
      expect(own.last, '| Globex | silver |');
      expectsSameAsType(section, own);
    });

    test('calendar — the date-ordered appointment list', () {
      final section = calendarSection();
      final own = calendarCodec.plainTextLines(sampleAppointments());
      expect(own.first, contains('Standup'),
          reason: '§7: date-ordered, so the earlier appointment leads');
      expectsSameAsType(section, own);
    });

    test('script — a fenced code region, never executed', () {
      final section = scriptSection();
      final own = scriptCodec.plainTextLines(sampleScript);
      expect(own.first, '```dart');
      expect(own.last, '```');
      expectsSameAsType(section, own);
    });

    test('kanban — the board projection, one heading per column', () {
      final (board, tasks) = boardSections();
      final document = documentWith([
        container(idRoot, 'Root', [
          WebworkChild(ref: const WebworkRef(sectionId: idBoard)),
          WebworkChild(ref: const WebworkRef(sectionId: idTasks)),
        ]),
        board,
        tasks,
      ], rootId: idRoot);

      final own = WebworkBoardProjection.build(
        document: document,
        boardSection: board,
      ).plainTextLines();
      expect(own, contains('## Open'));

      final lines = serializeLines(
        document,
        idBoard,
        // The board alone — the todo section it draws from is a sibling, not a
        // child, so `thisPage` vs `subtree` is immaterial here.
      );
      expect(lines.first, '# Board');
      expect(lines.sublist(1), own);
    });

    test('password — Title only, never a field', () {
      final section = WebworkSection(
        id: idPassword,
        headline: 'Mail account',
        type: WebworkSectionType.password,
        content: {'username': 'alexis', 'password': TomProtectedValue.of('hunter2')},
      );
      final document = documentWith([section]);
      final lines = serializeLines(document, idPassword);

      expect(lines, ['# Mail account']);
      expect(lines.join('\n'), isNot(contains('hunter2')));
      expect(lines.join('\n'), isNot(contains('alexis')));
    });
  });

  group('the visitor owns no per-type formatting', () {
    test('the projection table is total over WebworkSectionType', () {
      final table = webworkDefaultSectionProjections();
      expect(table.keys.toSet(), WebworkSectionType.values.toSet());
    });

    test('overriding one entry replaces that type\'s body entirely', () {
      final section = todoSection();
      final document = documentWith([section]);

      final visitor = WebworkSerializeVisitor(
        projections: {
          ...webworkDefaultSectionProjections(),
          WebworkSectionType.todo: (context) =>
              const [WebworkParagraphBlock('SENTINEL')],
        },
      );
      final lines = plain.emit(visitor.serialize(document, idTodo).blocks);

      // Only the headline survives from the visitor; every other line came from
      // the table. If the visitor formatted todos itself, "Ship it" would still
      // be here.
      expect(lines, ['# Tasks', 'SENTINEL']);
    });

    test('a missing table entry throws rather than printing nothing', () {
      final section = todoSection();
      final document = documentWith([section]);
      final table = webworkDefaultSectionProjections()..remove(WebworkSectionType.todo);

      expect(
        () => WebworkSerializeVisitor(projections: table)
            .serialize(document, idTodo),
        throwsA(isA<StateError>()),
      );
    });

    test('the visitor source names no section type', () {
      final source =
          File('lib/src/serialize/serialize_visitor.dart').readAsStringSync();
      // A `switch (section.type)` cannot be written without naming a member,
      // so the absence of any `WebworkSectionType.` reference is the whole
      // claim, checkable by grep and by CI.
      expect(source, isNot(contains('WebworkSectionType.')));
    });
  });

  group('§6 scope-aware rebasing', () {
    test('an embedded section rebases onto its host level', () {
      final embeddedContent = <String, Object?>{
        'format': webworkDocFormat,
        'blocks': [
          {
            'type': 'heading',
            'data': {
              'level': 1,
              'delta': [
                {'insert': 'Inner'},
              ],
            },
          },
        ],
      };
      final embedded = WebworkSection(
        id: idEmbedded,
        headline: 'Embedded',
        type: WebworkSectionType.text,
        content: embeddedContent,
      );
      final host = WebworkSection(
        id: idText,
        headline: 'Host',
        type: WebworkSectionType.text,
        children: [
          WebworkChild(
            ref: const WebworkRef(sectionId: idEmbedded),
            embedded: true,
          ),
        ],
      );
      final document = documentWith([host, embedded]);

      // Host headline = 1. The embed's headline is one level below it, and the
      // embedded body's own `h1` (local level 2) is one below that: §6's
      // min(H + n, 6) with H = 1 then H = 2.
      expect(serializeLines(document, idText), [
        '# Host',
        '## Embedded',
        '### Inner',
      ]);
    });

    test('levels past 6 render as bold paragraphs, not as level-7 headings',
        () {
      // Six nested containers put the innermost headline at level 7.
      final sections = <WebworkSection>[];
      const ids = [idRoot, idText, idTodo, idSheet, idCalendar, idScript, idChild];
      for (var i = 0; i < ids.length; i++) {
        sections.add(container(
          ids[i],
          'L${i + 1}',
          i + 1 < ids.length
              ? [WebworkChild(ref: WebworkRef(sectionId: ids[i + 1]))]
              : const [],
        ));
      }
      final document = documentWith(sections, rootId: idRoot);

      expect(serializeLines(document, idRoot), [
        '# L1',
        '## L2',
        '### L3',
        '#### L4',
        '##### L5',
        '###### L6',
        // §6: past 6 it is a level-6 *bold paragraph*, not a seventh heading
        // level and not a silently-clamped `######`.
        '**L7**',
      ]);
    });

    test('a reference cycle renders a non-expanding marker', () {
      final a = container(idText, 'A', [
        WebworkChild(ref: const WebworkRef(sectionId: idChild)),
      ]);
      final b = container(idChild, 'B', [
        WebworkChild(ref: const WebworkRef(sectionId: idText)),
      ]);
      final document = documentWith([a, b]);

      final stream = WebworkSerializeVisitor().serialize(document, idText);
      expect(plain.emit(stream.blocks), ['# A', '## B', '[cycle: A]']);
      expect(stream.warnings.single, contains('cycle'));
    });

    test('an unresolved reference renders a visible marker', () {
      final host = container(idText, 'Host', [
        WebworkChild(ref: const WebworkRef(sectionId: idMissing)),
      ]);
      final document = documentWith([host]);

      final stream = WebworkSerializeVisitor().serialize(document, idText);
      expect(plain.emit(stream.blocks),
          ['# Host', '[unresolved reference: #$idMissing]']);
      expect(stream.warnings.single, contains('Unresolved'));
    });

    test('embeds deeper than the nesting limit collapse to a marker', () {
      // A chain of embedded sections deeper than the limit.
      final ids = [
        for (var i = 0; i < 5; i++) 'f7000000-0000-4a5b-8c6d-1000000000$i',
      ];
      final sections = <WebworkSection>[
        for (var i = 0; i < ids.length; i++)
          WebworkSection(
            id: ids[i],
            headline: 'E$i',
            type: WebworkSectionType.container,
            children: i + 1 < ids.length
                ? [
                    WebworkChild(
                      ref: WebworkRef(sectionId: ids[i + 1]),
                      embedded: true,
                    ),
                  ]
                : const [],
          ),
      ];
      final document = documentWith(sections, rootId: ids.first);

      final stream = WebworkSerializeVisitor().serialize(
        document,
        ids.first,
        profile: const WebworkSerializeProfile(maxEmbedDepth: 2),
      );
      expect(plain.emit(stream.blocks), [
        '# E0',
        '## E1',
        '### E2',
        '[embedded section: E3]',
      ]);
      expect(stream.warnings.single, contains('nesting limit'));
    });
  });

  group('§8 tree cut', () {
    /// A host with one embedded child and one ordinary child.
    WebworkDocument mixedDocument() => documentWith([
          WebworkSection(
            id: idText,
            headline: 'Page',
            type: WebworkSectionType.container,
            children: [
              WebworkChild(
                ref: const WebworkRef(sectionId: idEmbedded),
                embedded: true,
              ),
              WebworkChild(ref: const WebworkRef(sectionId: idChild)),
            ],
          ),
          container(idEmbedded, 'Embedded', const []),
          container(idChild, 'Sub-section', const []),
        ], rootId: idText);

    test('subtree takes embedded and child sections', () {
      expect(serializeLines(mixedDocument(), idText), [
        '# Page',
        '## Embedded',
        '## Sub-section',
      ]);
    });

    test('thisPage takes the embedded sections but not the child sections', () {
      expect(
        serializeLines(
          mixedDocument(),
          idText,
          profile: const WebworkSerializeProfile(
            scope: WebworkSerializeScope.thisPage,
          ),
        ),
        ['# Page', '## Embedded'],
      );
    });
  });

  group('S9 — password exclusion is structural', () {
    WebworkDocument documentWithPassword() => documentWith([
          container(idRoot, 'Root', [
            WebworkChild(ref: const WebworkRef(sectionId: idPassword)),
          ]),
          WebworkSection(
            id: idPassword,
            headline: 'Mail account',
            type: WebworkSectionType.password,
            content: {'username': 'alexis', 'password': TomProtectedValue.of('hunter2')},
          ),
        ], rootId: idRoot);

    test('a password reached by traversal is excluded with a warning', () {
      final stream =
          WebworkSerializeVisitor().serialize(documentWithPassword(), idRoot);

      expect(plain.emit(stream.blocks),
          ['# Root', '[password section excluded]']);
      expect(stream.warnings.single, contains('explicitly selected'));
    });

    test('a password that IS the root renders its Title', () {
      final stream = WebworkSerializeVisitor()
          .serialize(documentWithPassword(), idPassword);

      expect(plain.emit(stream.blocks), ['# Mail account']);
      expect(stream.warnings, isEmpty);
    });
  });

  group('S10 — refs survive into the output in rewritable form', () {
    test('an expanded embed keeps its ref and the content it produced', () {
      final host = WebworkSection(
        id: idText,
        headline: 'Host',
        type: WebworkSectionType.container,
        children: [
          WebworkChild(
            ref: const WebworkRef(sectionId: idEmbedded),
            embedded: true,
          ),
        ],
      );
      final document =
          documentWith([host, container(idEmbedded, 'Embedded', const [])]);

      final stream = WebworkSerializeVisitor().serialize(document, idText);
      final embed = stream.blocks.whereType<WebworkEmbedBlock>().single;

      expect(embed.ref.sectionId, idEmbedded);
      expect(embed.sectionId, idEmbedded);
      expect(embed.headline, 'Embedded');
      expect(embed.blocks, isNotEmpty);
    });

    test('every page carries the ref that pulled it in and its path', () {
      final document = documentWith([
        container(idRoot, 'Root', [
          WebworkChild(ref: const WebworkRef(sectionId: idChild)),
        ]),
        container(idChild, 'Child', const []),
      ], rootId: idRoot);

      final stream = WebworkSerializeVisitor().serialize(document, idRoot);
      expect(stream.pages.first.ref, isNull);
      expect(stream.pages.first.path, [idRoot]);
      expect(stream.pages.last.ref!.sectionId, idChild);
      expect(stream.pages.last.path, [idRoot, idChild]);
      expect(stream.pages.last.headingLevel, 2);
    });
  });

  group('the HTML flavor is the same stream in the other syntax', () {
    test('a todo list becomes disabled checkboxes, not "- [x]"', () {
      final document = documentWith([todoSection()]);
      final html = const WebworkHtmlEmitter()
          .emit(WebworkSerializeVisitor().serialize(document, idTodo).blocks);

      expect(html, contains('<h1>Tasks</h1>'));
      expect(html, contains('<input type="checkbox" disabled checked'));
      expect(html, contains('Ship it (high, due 2026-08-03)'));
      expect(html, isNot(contains('- [x]')));
    });

    test('a script becomes a language-tagged code region, never a script tag',
        () {
      final document = documentWith([scriptSection()]);
      final html = const WebworkHtmlEmitter()
          .emit(WebworkSerializeVisitor().serialize(document, idScript).blocks);

      expect(html, contains('<pre><code class="language-dart">'));
      expect(html, isNot(contains('<script')));
    });

    test('text is escaped', () {
      expect(WebworkHtmlEmitter.escape('a < b & "c"'),
          'a &lt; b &amp; &quot;c&quot;');
    });
  });
}
