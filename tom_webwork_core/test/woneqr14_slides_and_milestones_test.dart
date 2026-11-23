/// woneqr14 — the wave-1 halves of D22 and D19.
///
/// D22: the `presentation` field's codec properties, the slide-list IR built
/// from the one serialize walk (both filters, embedded sections, placeholders,
/// password exclusion, determinism) and the D5 §8 presentation profile.
/// D19: the `tag` facet in the §5.2 grammar and the `milestone` block on a
/// manual column, in the extended key orders.
library;

import 'dart:convert';

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

import 'support/published_schemas.dart';

const idDeck = 'f0000000-0000-4000-8000-000000000001';
const idIntro = 'f0000000-0000-4000-8000-000000000002';
const idChart = 'f0000000-0000-4000-8000-000000000003';
const idBody = 'f0000000-0000-4000-8000-000000000004';
const idDetail = 'f0000000-0000-4000-8000-000000000005';
const idLogin = 'f0000000-0000-4000-8000-000000000006';
const idGone = 'f0000000-0000-4000-8000-0000000000ff';
final t0 = DateTime.utc(2026, 10, 1, 9);

Map<String, Object?> text(String words) => {
  'format': webworkDocFormat,
  'blocks': [
    {
      'type': WebworkBlockType.paragraph.wire,
      'data': {
        'delta': [
          {'insert': words},
        ],
      },
    },
  ],
};

WebworkChild slot(String id, {bool embedded = false}) =>
    WebworkChild(ref: WebworkRef.section(id), embedded: embedded);

/// Deck → intro (a slide, embedding a chart), body (prose, with a detail
/// slide below it), a password section and a broken reference.
WebworkDocument deck({WebworkPresentation? rootMarker}) {
  final doc = WebworkDocument(rootId: idDeck);
  void add(
    String id,
    String headline,
    WebworkSectionType type, {
    Map<String, Object?>? content,
    List<WebworkChild> children = const [],
    WebworkPresentation? presentation,
  }) => doc.attachSection(
    WebworkSection(
      id: id,
      headline: headline,
      type: type,
      created: t0,
      content: content,
      children: children,
      presentation: presentation,
    ),
  );
  add(
    idDeck,
    'Quarterly review',
    WebworkSectionType.container,
    presentation:
        rootMarker ??
        const WebworkPresentation(deck: true, background: '#112233'),
    children: [slot(idIntro), slot(idBody), slot(idLogin), slot(idGone)],
  );
  add(
    idIntro,
    'Highlights',
    WebworkSectionType.text,
    content: text('Revenue up.'),
    children: [slot(idChart, embedded: true)],
    presentation: const WebworkPresentation(
      slide: true,
      layout: WebworkSlideLayout.bullets,
      notes: 'Say the number slowly.',
      background: 'gradient-dusk',
    ),
  );
  add(idChart, 'Chart', WebworkSectionType.text, content: text('A chart.'));
  add(
    idBody,
    'Narrative',
    WebworkSectionType.text,
    content: text('Long prose.'),
    children: [slot(idDetail)],
  );
  add(
    idDetail,
    'Detail',
    WebworkSectionType.text,
    content: text('One detail.'),
    presentation: const WebworkPresentation(slide: true),
  );
  add(
    idLogin,
    'Bank login',
    WebworkSectionType.password,
    content: {'username': 'u', 'password': TomProtectedValue.of('secret')},
  );
  doc.markClean();
  return doc;
}

void main() {
  group('D22 the presentation field', () {
    test('WONEQR14-1: canonical key order, an empty field omitted, the same '
        'fragment in a bundle file and a KDBX entry [1001]', () async {
      const codec = WebworkSectionCodec();
      const full = WebworkPresentation(
        filter: WebworkDeckFilter.slides,
        aspect: WebworkDeckAspect.fourThree,
        deck: true,
        notes: 'n',
        background: '#000000',
        layout: WebworkSlideLayout.title,
        slide: true,
      );
      final section = WebworkSection(
        id: idIntro,
        headline: 'Slide',
        type: WebworkSectionType.text,
        created: t0,
        presentation: full,
      );
      expect((codec.toMap(section)['presentation'] as Map).keys.toList(), [
        'slide',
        'layout',
        'background',
        'notes',
        'deck',
        'aspect',
        'filter',
      ]);
      final empty = WebworkSection(
        id: idIntro,
        headline: 'Slide',
        type: WebworkSectionType.text,
        created: t0,
        presentation: const WebworkPresentation(),
      );
      expect(codec.encode(empty), isNot(contains('presentation')));

      final doc = deck();
      final medium = TomMemoryBundleMedium();
      await const WebworkBundleStore().save(doc, medium, now: t0);
      final file = medium.files.keys.firstWhere(
        (p) => p.startsWith('highlights--'),
      );
      final kdbx = WebworkKdbxStore();
      final key = Credentials(ProtectedValue.fromString('woneqr14'));
      final container = kdbx.create(doc, key);
      final entry = container.body.rootGroup.entries.firstWhere(
        (e) => e.getString(KdbxKeyCommon.TITLE)?.getText() == 'Highlights',
      );
      expect(
        entry.getString(WebworkKdbxStore.keyContent)?.getText(),
        await medium.readString(file),
        reason: 'mode a and mode b hold byte-identical fragments',
      );
    });

    test('WONEQR14-2: on a password section the field is dropped on write and '
        'ignored on read — and so is template [1001]', () {
      const codec = WebworkSectionCodec();
      final login = WebworkSection(
        id: idLogin,
        headline: 'Bank login',
        type: WebworkSectionType.password,
        created: t0,
        presentation: const WebworkPresentation(slide: true),
        template: true,
      );
      final written = codec.toMap(login);
      expect(written, isNot(contains('presentation')));
      expect(written, isNot(contains('template')));

      final read = codec.fromMap({
        ...written,
        'presentation': {'slide': true},
        'template': true,
      });
      expect(read.presentation, isNull);
      expect(read.template, isFalse);
    });
  });

  group('D22 the slide-list IR', () {
    test('WONEQR14-3: filter all — the root\'s own page is slide 0, child '
        'sections follow depth-first, an embedded section stays inside its '
        'host, a password section is not a slide [1001]', () {
      final slides = webworkSlideList(document: deck(), rootId: idDeck);
      expect(slides.filter, WebworkDeckFilter.all);
      expect(
        [for (final s in slides.slides) s.sectionUuid],
        [idDeck, idIntro, idBody, idDetail, idGone],
      );
      expect([for (final s in slides.slides) s.slideIndex], [0, 1, 2, 3, 4]);

      final intro = slides.slides[1];
      expect(intro.notes, 'Say the number slowly.');
      final embeds = intro.page.blocks.whereType<WebworkEmbedBlock>();
      expect(embeds.single.sectionId, idChart, reason: 'inside its host');
      expect(
        slides.slides.last.placeholder,
        isTrue,
        reason: 'a broken ordinary reference keeps its slot',
      );
      expect(slides.slides.any((s) => s.sectionUuid == idLogin), isFalse);
      expect(slides.background, '#112233');
    });

    test('WONEQR14-4: filter slides — only slide-marked sections, the walk '
        'still descending through prose; a placeholder is skipped with a '
        'warning [1001]', () {
      final slides = webworkSlideList(
        document: deck(),
        rootId: idDeck,
        filter: WebworkDeckFilter.slides,
      );
      expect(
        [for (final s in slides.slides) s.sectionUuid],
        [idIntro, idDetail],
        reason: 'the unmarked root and the prose emit no slide',
      );
      expect([for (final s in slides.slides) s.slideIndex], [0, 1]);
      expect(slides.warnings.any((w) => w.contains('skipped')), isTrue);

      final fromMarker = webworkSlideList(
        document: deck(
          rootMarker: const WebworkPresentation(
            deck: true,
            filter: WebworkDeckFilter.slides,
          ),
        ),
        rootId: idDeck,
      );
      expect(
        fromMarker.slides,
        hasLength(2),
        reason: 'the root\'s own filter applies when none is passed',
      );
    });

    test('WONEQR14-5: a password root is an empty deck, not a Title page '
        '[1001]', () {
      final slides = webworkSlideList(document: deck(), rootId: idLogin);
      expect(slides.isEmpty, isTrue);
      expect(slides.warnings.single, contains('never presented'));
      expect(webworkRenderPresentation(slides, deckTitle: 'x').slideCount, 0);
    });

    test('WONEQR14-6: the IR is deterministic [1001]', () {
      List<(String, int)> run() => [
        for (final s in webworkSlideList(
          document: deck(),
          rootId: idDeck,
        ).slides)
          (s.sectionUuid, s.slideIndex),
      ];
      expect(run(), run());
    });
  });

  group('D22 the presentation profile', () {
    test('WONEQR14-7: one section per slide in the aspect box; notes never on '
        'the face; a colour drawn, a template id carried [1001]', () {
      final slides = webworkSlideList(document: deck(), rootId: idDeck);
      final html = webworkRenderPresentation(
        slides,
        deckTitle: 'Quarterly',
      ).html;
      expect(
        RegExp('<section class="webwork-slide"').allMatches(html).length,
        slides.slides.length,
      );
      expect(html, contains('@page { size: 16in 9in; margin: 0; }'));
      expect(html, isNot(contains('Say the number slowly.')));
      expect(html, contains('background-color: #112233'));
      expect(html, contains('data-background="gradient-dusk"'));
      expect(html, contains('data-layout="bullets"'));
      expect(html, isNot(contains('<div class="webwork-slide-number">')));
      expect(html, isNot(contains('src=')), reason: 'self-contained');

      final numbered = webworkRenderPresentation(
        webworkSlideList(
          document: deck(
            rootMarker: const WebworkPresentation(
              deck: true,
              aspect: WebworkDeckAspect.fourThree,
            ),
          ),
          rootId: idDeck,
        ),
        deckTitle: 'Q',
        slideNumbers: true,
      ).html;
      expect(numbered, contains('size: 4in 3in'));
      expect(numbered, contains('<div class="webwork-slide-number">1</div>'));
    });
  });

  group('D19 the tag facet and the milestone block', () {
    test('WONEQR14-8: tag is the last facet, collapses a single value, and '
        'makes an item-card column [1001]', () {
      final condition = WebworkMatchCondition.fromMap({
        'tag': 'beta',
        'status': 'in-progress',
        'type': 'todo',
      });
      expect(condition.toMap().keys.toList(), ['type', 'status', 'tag']);
      expect(condition.toMap()['tag'], 'beta');
      expect(condition.hasItemFacets, isTrue);
      expect(
        WebworkMatchCondition.fromMap({
          'tag': ['a', 'b'],
        }).toMap()['tag'],
        ['a', 'b'],
      );
      expect(
        () => WebworkMatchCondition.fromMap({'tags': 'x'}),
        throwsFormatException,
      );
    });

    test('WONEQR14-9: a tag column gathers the items carrying a listed tag, '
        'and the todo index answers the same condition [1001]', () {
      const idTodos = 'f0000000-0000-4000-8000-000000000010';
      const idBoard = 'f0000000-0000-4000-8000-000000000011';
      final todos = WebworkSection(
        id: idTodos,
        headline: 'Work',
        type: WebworkSectionType.todo,
        created: t0,
        content: const WebworkTodoCodec().contentFromList(
          WebworkTodoList(
            items: [
              TomItem(id: 'i1', headline: 'Ship beta', tags: ['beta']),
              TomItem(id: 'i2', headline: 'Plan GA', tags: ['ga']),
              TomItem(id: 'i3', headline: 'Both', tags: ['ga', 'beta']),
            ],
          ),
        ),
      );
      final board = WebworkSection(
        id: idBoard,
        headline: 'Milestones',
        type: WebworkSectionType.kanban,
        created: t0,
        content: {
          'columns': [
            {
              'name': 'Beta',
              'match': {'tag': 'beta'},
            },
          ],
        },
      );
      final doc = WebworkDocument(rootId: idTodos)
        ..attachSection(todos)
        ..attachSection(board);
      final projection = WebworkBoardProjection.build(
        document: doc,
        boardSection: board,
        today: t0,
      );
      expect([
        for (final c in projection.columns.single.cards) c.itemId,
      ], unorderedEquals(['i1', 'i3']));

      final index = WebworkTodoIndex.build(sections: [todos]);
      final hits = index.query(WebworkMatchCondition.fromMap({'tag': 'ga'}).lower(today: t0));
      expect([for (final e in hits) e.id], unorderedEquals(['i2', 'i3']));
    });

    test('WONEQR14-10: a drop onto a tag column is a precondition — it never '
        'adds a tag [1001]', () {
      final column = WebworkBoardColumn.condition(
        name: 'Beta',
        match: WebworkMatchCondition.fromMap({'tag': 'beta'}),
      );
      final section = WebworkSection(
        id: 'f0000000-0000-4000-8000-000000000012',
        headline: 'Work',
        type: WebworkSectionType.todo,
        created: t0,
      );
      expect(
        WebworkBoardDrop.plan(
          column: column,
          item: TomItem(id: 'i', headline: 'x', tags: ['ga']),
          section: section,
          categories: const {},
          today: t0,
        ).accepted,
        isFalse,
      );
      expect(
        WebworkBoardDrop.plan(
          column: column,
          item: TomItem(id: 'i', headline: 'x', tags: ['beta']),
          section: section,
          categories: const {},
          today: t0,
        ).accepted,
        isTrue,
      );
    });

    test('WONEQR14-11: a manual column carries a milestone in the key order '
        'name, manual, milestone, order, and round-trips [1001]', () {
      const codec = WebworkBoardCodec();
      final content = {
        'columns': [
          {
            'order': ['#f0000000-0000-4000-8000-000000000010!i1'],
            'milestone': {'target': '2026-12-01'},
            'manual': true,
            'name': 'GA',
          },
        ],
      };
      final board = codec.boardFromContent(content);
      final column = board.columns.single;
      expect(column.milestone, isNotNull);
      expect(column.milestone!.target, DateTime.utc(2026, 12, 1));
      final again = codec.contentFromBoard(board);
      expect(((again['columns'] as List).single as Map).keys.toList(), [
        'name',
        'manual',
        'milestone',
        'order',
      ]);
      expect(codec.contentFromBoard(codec.boardFromContent(again)), again);
      expect(WebworkBoardColumn.manual(name: 'Plain').milestone, isNull);
    });

    test('WONEQR14-12: a milestone is refused on a condition column, without '
        'a target, with a time of day, or with an unknown key [1001]', () {
      const codec = WebworkBoardCodec();
      Map<String, Object?> body(Map<String, Object?> column) => {
        'columns': [column],
      };
      for (final column in [
        {
          'name': 'Q',
          'match': {'type': 'todo'},
          'milestone': {'target': '2026-12-01'},
        },
        {'name': 'A', 'manual': true, 'milestone': <String, Object?>{}},
        {
          'name': 'B',
          'manual': true,
          'milestone': {'target': '2026-12-01T10:00:00Z'},
        },
        {
          'name': 'C',
          'manual': true,
          'milestone': {'target': '2026-12-01', 'owner': 'x'},
        },
      ]) {
        expect(
          () => codec.boardFromContent(body(column)),
          throwsFormatException,
          reason: '$column',
        );
      }
    });
  });

  group('the published schema', () {
    test('WONEQR14-13: a board using the tag facet and a milestone column '
        'validates; a milestone on a condition column does not [1001]', () {
      const codec = WebworkBoardCodec();
      final board = WebworkSection(
        id: 'f0000000-0000-4000-8000-000000000020',
        headline: 'Release',
        type: WebworkSectionType.kanban,
        created: t0,
        content: codec.contentFromBoard(
          codec.boardFromContent({
            'columns': [
              {
                'name': 'Tagged beta',
                'match': {'tag': 'beta', 'status': 'in-progress'},
              },
              {
                'name': 'GA',
                'manual': true,
                'milestone': {'target': '2026-12-01'},
                'order': <String>[],
              },
            ],
          }),
        ),
      );
      expectSectionConforms(board);

      final misplaced =
          jsonDecode(jsonEncode(const WebworkSectionCodec().toMap(board)))
              as Map<String, Object?>;
      ((misplaced['content']! as Map)['columns'] as List)[0]['milestone'] = {
        'target': '2026-12-01',
      };
      expect(sectionSchema.validate(misplaced).isValid, isFalse);
    });
  });
}
