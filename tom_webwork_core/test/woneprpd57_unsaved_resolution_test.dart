/// WONEPRPD57 — the history knows whether a resolution is among the unsaved
/// changes.
///
/// The predicate reads the undo stack and the document's save count. Nothing
/// sets a flag, so there is nothing that can disagree with the history.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = 'd5700000-0000-4000-8000-000000000001';
const idIntro = 'd5700000-0000-4000-8000-000000000002';

WebworkDocument doc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Root',
    type: WebworkSectionType.container,
  ));
  doc.createSection(id: idIntro, type: WebworkSectionType.text);
  doc.updateContent(idIntro, {'text': 'the merge chose this'});
  doc.recordConflict(TomConflictRecord<WebworkSection>(
    key: idIntro,
    loser: '.history/x/1.webwork.yaml',
    retained: WebworkSection(
      id: idIntro,
      headline: 'Intro',
      type: WebworkSectionType.text,
      content: {'text': 'the side that lost'},
    ),
  ));
  doc.markClean();
  return doc;
}

/// What D5 §5's confirm does: the chosen version and the record's retirement,
/// one group.
void resolve(WebworkDocument doc) {
  doc.runGroup(webworkResolveConflictLabel, () {
    doc.updateContent(idIntro, {'text': 'what the user chose'},
        label: webworkResolveConflictLabel);
    doc.resolveConflict(idIntro);
  });
}

bool pending(WebworkUndoStack stack) =>
    stack.hasUnsaved(webworkResolveConflictLabel);

void main() {
  test('WONEPRPD57-1: a resolution made and not saved is named [0929]', () {
    final d = doc();
    final stack = WebworkUndoStack(d);
    expect(pending(stack), isFalse);
    resolve(d);
    expect(pending(stack), isTrue);
  });

  test('WONEPRPD57-2: an ordinary edit is not [0929]', () {
    final d = doc();
    final stack = WebworkUndoStack(d);
    d.updateHeadline(idIntro, 'Renamed');
    expect(d.dirty, isTrue);
    expect(pending(stack), isFalse);
  });

  test('WONEPRPD57-3: a save retires it, by whichever path [0929]', () {
    final d = doc();
    final stack = WebworkUndoStack(d);
    resolve(d);
    d.markClean();
    expect(pending(stack), isFalse);
    d.updateHeadline(idIntro, 'Edited after the save');
    expect(pending(stack), isFalse,
        reason: 'the resolution is stored; only the rename is not');
  });

  test('WONEPRPD57-4: undone, it is withdrawn; redone, it is back [0929]',
      () async {
    final d = doc();
    final stack = WebworkUndoStack(d);
    resolve(d);
    await stack.undo();
    expect(pending(stack), isFalse);
    await stack.redo();
    expect(pending(stack), isTrue);
  });

  test(
      'WONEPRPD57-5: saved, then undone and redone with no save between — '
      'what is stored still holds it, so it is not unsaved [0929]', () async {
    final d = doc();
    final stack = WebworkUndoStack(d);
    resolve(d);
    d.markClean();
    await stack.undo();
    await stack.redo();
    expect(pending(stack), isFalse);
  });

  test(
      'WONEPRPD57-6: saved while undone, then redone — what is stored does '
      'not hold it [0929]', () async {
    final d = doc();
    final stack = WebworkUndoStack(d);
    resolve(d);
    await stack.undo();
    d.markClean();
    await stack.redo();
    expect(pending(stack), isTrue);
  });

  test('WONEPRPD57-7: the question can be asked of any label [0929]',
      () {
    final d = doc();
    final stack = WebworkUndoStack(d);
    d.runGroup('Rename', () => d.updateHeadline(idIntro, 'x'));
    expect(stack.hasUnsaved('Rename'), isTrue);
    expect(webworkResolveConflictLabel, 'Resolve conflict');
  });
}
