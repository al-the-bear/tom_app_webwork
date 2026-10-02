/// woneprp5 — the per-UUID merge, given its common ancestor (D1 §8.3).
///
/// The GitHub backend's retry loop (`WebworkDocumentStore._converge`) is the
/// only caller that matters in wave 1, and it exposed the gap these tests
/// close: merging **two** sides can only ask "do they differ?", so every
/// section the local editor touched came back as a conflict and every section
/// the local editor *deleted* was resurrected by the remote's untouched copy.
/// With the ancestor, each section is classified by **who changed it**, and
/// only genuine disagreements are surfaced.
///
/// The storage-level consequences are asserted in
/// `woneprp5_github_storage_test.dart` (WONEPRP5-16/-17/-18); these tests pin
/// the merge itself, where the rules are.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'support/section_fixtures.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000000001';
const idIntro = '7f3c9e21-2222-4a5b-8c6d-000000000002';
const idTasks = '7f3c9e21-3333-4a5b-8c6d-000000000003';

final t0 = DateTime.utc(2026, 7, 20, 12);

WebworkDocument ancestorDoc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    created: t0,
    modified: t0,
    children: [
      WebworkChild(ref: WebworkRef(sectionId: idIntro)),
      WebworkChild(ref: WebworkRef(sectionId: idTasks)),
    ],
  ));
  doc.attachSection(WebworkSection(
    id: idIntro,
    headline: 'Introduction',
    type: WebworkSectionType.text,
    created: t0,
    modified: t0,
    content: {'text': 'original intro'},
  ));
  doc.attachSection(WebworkSection(
    id: idTasks,
    headline: 'Open Tasks',
    type: WebworkSectionType.text,
    created: t0,
    modified: t0,
    content: {'text': 'original tasks'},
  ));
  return doc;
}

/// A copy of [doc] with one section's body replaced, stamped [at].
WebworkDocument withEdit(
  WebworkDocument doc,
  String sectionId,
  String text, {
  required DateTime at,
}) {
  final clone = doc.clone();
  final section = clone.sections[sectionId]!;
  clone.putSection(WebworkSection(
    id: section.id,
    headline: section.headline,
    type: section.type,
    categories: section.categories,
    created: section.created,
    modified: at,
    children: section.children,
    content: {'text': text},
  ));
  return clone;
}

/// A copy of [doc] without [sectionId].
WebworkDocument without(WebworkDocument doc, String sectionId) {
  final clone = doc.clone();
  clone.detachSection(sectionId);
  return clone;
}

void main() {
  group('woneprp5 three-way per-UUID merge', () {
    test(
        'WONEPRP5-26: edits to different sections are not a conflict — the '
        'ancestor says who changed what [0727]', () {
      final base = ancestorDoc();
      final ours = withEdit(base, idIntro, 'our intro',
          at: t0.add(const Duration(minutes: 1)));
      final theirs = withEdit(base, idTasks, 'their tasks',
          at: t0.add(const Duration(minutes: 2)));

      final result = webworkMergeDocuments(ours, theirs, base: base);

      expect(result.conflicts, isEmpty,
          reason: 'neither side touched what the other changed');
      expect(result.merged.sections[idIntro]!.content['text'], 'our intro');
      expect(result.merged.sections[idTasks]!.content['text'], 'their tasks');
    });

    test(
        'WONEPRP5-27: a section only we changed is kept even though it '
        'differs from the container [0727]', () {
      final base = ancestorDoc();
      final ours = withEdit(base, idIntro, 'our intro',
          at: t0.add(const Duration(minutes: 1)));

      // The remote is exactly the ancestor: nobody else has saved.
      final result = webworkMergeDocuments(ours, base.clone(), base: base);

      expect(result.conflicts, isEmpty,
          reason: 'differing from the ancestor is not disagreement');
      expect(result.merged.sections[idIntro]!.content['text'], 'our intro');
    });

    test(
        'WONEPRP5-28: a section we deleted stays deleted — the remote\'s '
        'untouched copy does not resurrect it [0727]', () {
      final base = ancestorDoc();
      final ours = without(base, idTasks);

      final result = webworkMergeDocuments(ours, base.clone(), base: base);

      expect(result.conflicts, isEmpty);
      expect(result.merged.sections.containsKey(idTasks), isFalse);
    });

    test(
        'WONEPRP5-29: a section they deleted is removed from our copy too '
        '[0727]', () {
      final base = ancestorDoc();
      final theirs = without(base, idTasks);

      final result = webworkMergeDocuments(base.clone(), theirs, base: base);

      expect(result.conflicts, isEmpty);
      expect(result.merged.sections.containsKey(idTasks), isFalse);
    });

    test(
        'WONEPRP5-30: deleting a section the other side edited is a conflict, '
        'and the edit wins — content is never dropped silently [0727]', () {
      final base = ancestorDoc();
      final ours = without(base, idIntro);
      final theirs = withEdit(base, idIntro, 'their intro',
          at: t0.add(const Duration(minutes: 5)));

      final result = webworkMergeDocuments(ours, theirs, base: base);

      expect(result.conflicts, hasLength(1));
      final conflict = result.conflicts.single;
      expect(conflict.sectionId, idIntro);
      expect(conflict.ours, isNull, reason: 'our side is the deletion');
      expect(conflict.chosen.content['text'], 'their intro');
      // A deletion has no version to snapshot, so it contributes no history.
      expect(conflict.loser, isNull);
      expect(result.losersForHistory, isEmpty);
      expect(result.merged.sections[idIntro]!.content['text'], 'their intro');
    });

    test(
        'WONEPRP5-31: both sides making the same edit is agreement, not a '
        'conflict [0727]', () {
      final base = ancestorDoc();
      final at = t0.add(const Duration(minutes: 4));
      final ours = withEdit(base, idIntro, 'same text', at: at);
      final theirs = withEdit(base, idIntro, 'same text', at: at);

      final result = webworkMergeDocuments(ours, theirs, base: base);

      expect(result.conflicts, isEmpty);
      expect(result.merged.sections[idIntro]!.content['text'], 'same text');
    });

    test(
        'WONEPRP5-32: both sides editing the same section differently is a '
        'conflict; the newer stamp wins and the loser is kept for history '
        '[0727]', () {
      final base = ancestorDoc();
      final ours = withEdit(base, idIntro, 'ours (older)',
          at: t0.add(const Duration(minutes: 1)));
      final theirs = withEdit(base, idIntro, 'theirs (newer)',
          at: t0.add(const Duration(minutes: 9)));

      final result = webworkMergeDocuments(ours, theirs, base: base);

      expect(result.conflicts, hasLength(1));
      expect(result.conflicts.single.chosen.content['text'], 'theirs (newer)');
      expect(result.losersForHistory[idIntro]!.content['text'],
          'ours (older)');
      expect(result.merged.sections[idIntro]!.content['text'],
          'theirs (newer)');
    });

    test(
        'WONEPRP5-33: with an empty ancestor every section is an addition, so '
        'two unrelated documents merge without spurious conflicts [0727]', () {
      final ours = ancestorDoc();
      final theirs = ancestorDoc()
        ..detachSection(idIntro)
        ..detachSection(idTasks);

      // The honest "I cannot name an ancestor" case: nothing is shared.
      final result = webworkMergeDocuments(
        ours,
        theirs,
        base: WebworkDocument(rootId: idRoot),
      );

      // Only the root exists on both sides, and identically.
      expect(result.conflicts, isEmpty);
      expect(result.merged.sections.keys.toSet(), {idRoot, idIntro, idTasks});
    });
  });
}
