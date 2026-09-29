/// woneprpd5 — a destination the picker offers can be told from its
/// neighbours.
///
/// The picker labelled each C3 section by headline alone, so two sections
/// with the same headline were two identical rows. Whether a headline is
/// ambiguous is a fact about the list, so the label is computed across it.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = 'a0000000-0000-4000-8000-000000000001';
const idCalendar = 'c0000000-0000-4000-8000-000000000001';
const idAlpha = 'b0000000-0000-4000-8000-00000000000a';
const idBeta = 'b0000000-0000-4000-8000-00000000000b';

WebworkSection section(String id, String headline, WebworkSectionType type,
        [List<String> children = const []]) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: type,
      children: [
        for (final c in children) WebworkChild(ref: WebworkRef(sectionId: c)),
      ],
    );

List<WebworkICalTodoTarget> targetsOf(List<WebworkSection> sections) {
  final doc = WebworkDocument(rootId: idRoot);
  sections.forEach(doc.adoptSection);
  return WebworkICalImportPlan.compute(
    import: const WebworkICalImport(),
    target: doc.sections[idCalendar]!,
  ).todoTargets;
}

void main() {
  test('WONEPRPD5-1: a headline that names one section is the whole label',
      () {
    final targets = targetsOf([
      section(idRoot, 'Handbook', WebworkSectionType.container,
          [idCalendar, 'd1', 'd2']),
      section(idCalendar, 'Calendar', WebworkSectionType.calendar),
      section('d1', 'Team tasks', WebworkSectionType.todo),
      section('d2', 'Release tasks', WebworkSectionType.todo),
    ]);
    expect(targets.map((t) => t.label), ['Team tasks', 'Release tasks']);
  });

  test('WONEPRPD5-2: two sections with one headline are told apart by where '
      'they sit', () {
    final targets = targetsOf([
      section(idRoot, 'Handbook', WebworkSectionType.container,
          [idCalendar, idAlpha, idBeta, 'd3']),
      section(idCalendar, 'Calendar', WebworkSectionType.calendar),
      section(idAlpha, 'Alpha', WebworkSectionType.container, ['d1']),
      section(idBeta, 'Beta', WebworkSectionType.container, ['d2']),
      section('d1', 'Tasks', WebworkSectionType.todo),
      section('d2', 'Tasks', WebworkSectionType.todo),
      section('d3', 'Other', WebworkSectionType.todo),
    ]);
    expect(targets.map((t) => t.label), [
      'Tasks — Handbook / Alpha',
      'Tasks — Handbook / Beta',
      'Other',
    ]);
    expect(targets.map((t) => t.headline), ['Tasks', 'Tasks', 'Other'],
        reason: 'the headline itself is unchanged');
  });

  test('WONEPRPD5-3: with the same parent too, the start of the id settles '
      'it', () {
    final targets = targetsOf([
      section(idRoot, 'Handbook', WebworkSectionType.container, [
        idCalendar,
        'd1000000-0000-4000-8000-000000000001',
        'd2000000-0000-4000-8000-000000000002',
      ]),
      section(idCalendar, 'Calendar', WebworkSectionType.calendar),
      section('d1000000-0000-4000-8000-000000000001', 'Tasks',
          WebworkSectionType.todo),
      section('d2000000-0000-4000-8000-000000000002', 'Tasks',
          WebworkSectionType.todo),
    ]);
    expect(targets.map((t) => t.label), [
      'Tasks — Handbook (d1000000)',
      'Tasks — Handbook (d2000000)',
    ]);
    expect(targets.map((t) => t.label).toSet(), hasLength(2));
  });
}
