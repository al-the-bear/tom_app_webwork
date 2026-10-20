/// wonecodeprpd3 — a §8.4 conflict record is undoable state.
///
/// Confirming a conflict in the D5 §5 merge view does two things: swaps the
/// live section for the chosen version and retires the record. The first was
/// one undo group; the second had no inverse at all, so undoing a resolution
/// put the old section back while the document went on claiming it was
/// settled — unsettled content under a settled record, the one combination
/// §8.4 exists to prevent. Decision (a): the record is document state like any
/// other field, `recordConflict` and `resolveConflict` are §2.3 writes that
/// return a `WebworkConflictEdit`, and the merge view runs the retirement in
/// the same group as the swap. These tests pin the core half; the widget half
/// is WONECODEPRPD3-1 in `tom_webwork_ui`.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = 'd3000000-0000-4000-8000-000000000001';
const idIntro = 'd3000000-0000-4000-8000-000000000002';

WebworkDocument _doc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Root',
    type: WebworkSectionType.container,
  ));
  doc.createSection(id: idIntro, type: WebworkSectionType.text);
  doc.updateContent(idIntro, {'text': 'auto-chosen winner'});
  return doc;
}

TomConflictRecord<WebworkSection> _record({String loser = '.history/x/1.webwork.yaml'}) =>
    TomConflictRecord<WebworkSection>(
      key: idIntro,
      loser: loser,
      retained: WebworkSection(
        id: idIntro,
        headline: 'Intro',
        type: WebworkSectionType.text,
        content: {'text': 'the side that lost'},
      ),
    );

void main() {
  group('WONECODEPRPD3 the record on the undo stack', () {
    test('1: resolving returns an inverse carrying the record whole [0929]',
        () {
      final doc = _doc();
      doc.recordConflict(_record());

      final inverse = doc.resolveConflict(idIntro);

      expect(inverse, isA<WebworkConflictEdit>());
      expect(inverse!.sectionId, idIntro);
      expect(inverse.previousRecord!.loser, '.history/x/1.webwork.yaml');
      expect(inverse.previousRecord!.retained!.content['text'],
          'the side that lost');
      expect(doc.hasConflicts, isFalse);
      expect(doc.resolveConflict(idIntro), isNull,
          reason: 'nothing to resolve is null, like every §2.3 no-op');
    });

    test('2: undo re-records the conflict, retained side included; redo '
        'retires it again [0929]', () async {
      final doc = _doc();
      doc.recordConflict(_record());
      final stack = WebworkUndoStack(doc);
      addTearDown(stack.dispose);

      doc.resolveConflict(idIntro);
      expect(stack.canUndo, isTrue);
      expect(doc.hasConflicts, isFalse);

      await stack.undo();
      expect(doc.hasConflicts, isTrue);
      final restored = doc.conflictFor(idIntro)!;
      expect(restored.loser, '.history/x/1.webwork.yaml');
      expect(restored.retained!.content['text'], 'the side that lost',
          reason: 'a re-recorded conflict must be as resolvable as the '
              'original — without its retained side the merge view would '
              'degrade to two panes the user never saw the first time');
      expect(doc.dirty, isTrue);

      await stack.redo();
      expect(doc.hasConflicts, isFalse);
      expect(stack.canRedo, isFalse);
    });

    test('3: the swap and the retirement are one entry when grouped, and '
        'undo restores both [0929]', () async {
      final doc = _doc();
      doc.recordConflict(_record());
      final stack = WebworkUndoStack(doc);
      addTearDown(stack.dispose);

      // What the D5 §5 confirm does.
      doc.runGroup('Resolve conflict', () {
        doc.updateContent(idIntro, {'text': 'the side that lost'});
        doc.resolveConflict(idIntro);
      });
      expect(doc.sections[idIntro]!.content['text'], 'the side that lost');
      expect(doc.hasConflicts, isFalse);

      await stack.undo();

      expect(doc.sections[idIntro]!.content['text'], 'auto-chosen winner');
      expect(doc.hasConflicts, isTrue,
          reason: 'one undo must not leave unsettled content under a settled '
              'record');
      expect(stack.canUndo, isFalse, reason: 'one gesture, one entry');
    });

    test('4: recording over an existing record is undone back to the '
        'earlier record, not to nothing [0929]', () async {
      final doc = _doc();
      doc.recordConflict(_record(loser: 'first'));
      final stack = WebworkUndoStack(doc);
      addTearDown(stack.dispose);

      final inverse = doc.recordConflict(_record(loser: 'second'));
      expect(inverse!.previousRecord!.loser, 'first');
      expect(doc.conflictFor(idIntro)!.loser, 'second');

      await stack.undo();
      expect(doc.conflictFor(idIntro)!.loser, 'first');
      await stack.redo();
      expect(doc.conflictFor(idIntro)!.loser, 'second');
    });

    test('5: the merge\'s own record reaches no history — the merged document '
        'has no recorder [0929]', () {
      final doc = _doc();
      // A document with no recorder attached, as the merge builds one.
      expect(doc.recorder, isNull);
      doc.recordConflict(_record());
      final stack = WebworkUndoStack(doc);
      addTearDown(stack.dispose);
      expect(stack.canUndo, isFalse,
          reason: 'a record made before the stack existed is not an entry');
    });
  });
}
