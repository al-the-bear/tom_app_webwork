/// wonecmpc31 — Forge's history contract on the D2 §7 history: **dirty is
/// measured against the saved state.** Undoing back to what was last stored
/// makes the document clean again, undoing past it dirty, and a saved state
/// that a new edit discarded from the redo future cannot be returned to.
///
/// Kept by `WebworkUndoStack`, which knows the position the last save landed
/// at; `WebworkDocument.markAtStoredState` clears the flag without counting a
/// save.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const _root = 'c3100000-0000-4000-8000-000000000001';
const _text = 'c3100000-0000-4000-8000-000000000002';

/// A document as it is after a load: clean, with a history bound to it.
(WebworkDocument, WebworkUndoStack) _loaded() {
  final doc = WebworkDocument(rootId: _root);
  doc.attachSection(
    WebworkSection(
      id: _root,
      headline: 'Root',
      type: WebworkSectionType.container,
    ),
  );
  doc.attachSection(
    WebworkSection(
      id: _text,
      headline: 'Notes',
      type: WebworkSectionType.text,
    ),
  );
  doc.markClean();
  return (doc, WebworkUndoStack(doc));
}

void main() {
  test(
    'WONECMPC31-S1: an edit undone on a loaded document leaves it clean, and '
    'redone dirty again [1104]',
    () async {
      final (doc, history) = _loaded();
      doc.updateHeadline(_text, 'Notes, revised');
      expect(doc.dirty, isTrue);
      await history.undo();
      expect(doc.dirty, isFalse, reason: 'back at what is stored');
      expect(doc.unsavedSectionIds, isEmpty);
      await history.redo();
      expect(doc.dirty, isTrue);
    },
  );

  test(
    'WONECMPC31-S2: after a save, undoing back to it is clean and undoing '
    'past it dirty; the save is not counted again [1104]',
    () async {
      final (doc, history) = _loaded();
      doc.updateHeadline(_text, 'one');
      doc.markClean(); // a save landed here
      final saves = doc.saveCount;
      doc.updateHeadline(_text, 'two');
      expect(doc.dirty, isTrue);
      await history.undo();
      expect(doc.dirty, isFalse, reason: 'back at the save');
      expect(doc.saveCount, saves, reason: 'nothing was written');
      await history.undo();
      expect(doc.dirty, isTrue, reason: 'undone past the save');
      await history.redo();
      expect(doc.dirty, isFalse, reason: 'redone to the save');
    },
  );

  test(
    'WONECMPC31-S3: a saved state a new edit discarded from the redo future '
    'is not returned to [1104]',
    () async {
      final (doc, history) = _loaded();
      doc.updateHeadline(_text, 'saved');
      doc.markClean();
      await history.undo();
      expect(doc.dirty, isTrue);
      doc.updateHeadline(_text, 'another way');
      await history.undo();
      expect(doc.dirty, isTrue,
          reason: 'the stored content is no longer anywhere in the history');
    },
  );
}
