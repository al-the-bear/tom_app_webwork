/// woneprpd84 — a document mutation whose undo throws is kept, whole, and
/// reported.
///
/// woneprpc68 fixed the consequence for annotations by making their reversal
/// not throw; the cause stood in `DefaultUndoManager`, which popped the entry
/// before awaiting it, for every other entry. The manager now keeps the
/// entry (its guarantee, stated on it and held by its own suite), a composite
/// puts back what it had already reversed, `captureInverses` rolls back a
/// half-applied inverse, and `WebworkUndoStack` reports the failure through
/// its sink. The ordinary case is the one asserted: an undo against a section
/// a merge has since removed.
library;

import 'package:test/test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = 'd8400000-0000-4000-8000-000000000001';
const idA = 'd8400000-0000-4000-8000-000000000002';
const idB = 'd8400000-0000-4000-8000-000000000003';

WebworkDocument doc() => WebworkDocument(rootId: idRoot)
  ..attachSection(
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: idA)),
        WebworkChild(ref: WebworkRef(sectionId: idB)),
      ],
    ),
  )
  ..attachSection(
    WebworkSection(id: idA, headline: 'A', type: WebworkSectionType.text),
  )
  ..attachSection(
    WebworkSection(id: idB, headline: 'B', type: WebworkSectionType.text),
  );

/// What a merge does to a section it has decided is gone: takes it out with
/// no user mutation recorded, so the history still holds entries about it.
void mergeRemoves(WebworkDocument d, String id) =>
    d.captureInverses('merge', () => d.detachSection(id));

void main() {
  late WebworkDocument d;
  late List<TomDiagnosticNotice> notices;
  late WebworkUndoStack history;

  setUp(() {
    d = doc();
    notices = [];
    history = WebworkUndoStack(d, onFailure: notices.add);
  });

  test('D84-01: an undo against a removed section keeps the entry on the '
      'undo side and reports it [0930]', () async {
    d.updateHeadline(idA, 'A, revised');
    expect(history.undoCount, 1);
    mergeRemoves(d, idA);

    await history.undo();

    expect(history.undoCount, 1, reason: 'still on the undo side');
    expect(history.redoCount, 0, reason: 'nothing was undone');
    expect(history.canUndo, isTrue);
    final notice = notices.single;
    expect(notice.operation, 'document.reverse');
    expect(notice.level, TomDiagnosticLevel.error);
    expect(notice.message, contains('Rename'));
    expect(notice.message, contains('Nothing in the step was changed'));
    expect(notice.fields['error'], 'ArgumentError');
    expect(notice.fields.values.join(), isNot(contains('A, revised')),
        reason: 'no section content in a finding');
  });

  test('D84-02: a composite whose older half fails puts the newer half '
      'back, so the document is as it was before the attempt [0930]', () async {
    d.runGroup('Rename both', () {
      d.updateHeadline(idA, 'A, revised');
      d.updateHeadline(idB, 'B, revised');
    });
    expect(history.undoCount, 1);
    mergeRemoves(d, idA);

    await history.undo();

    expect(d.sections[idB]!.headline, 'B, revised',
        reason: 'the B half was reversed and then put back');
    expect(history.undoCount, 1);
    expect(history.redoCount, 0);
    expect(notices.single.operation, 'document.reverse');
  });

  test('D84-03: once the section is back, the same entry undoes whole '
      '[0930]', () async {
    d.runGroup('Rename both', () {
      d.updateHeadline(idA, 'A, revised');
      d.updateHeadline(idB, 'B, revised');
    });
    final removed = d.sections[idA]!;
    mergeRemoves(d, idA);
    await history.undo();
    expect(notices, hasLength(1));

    // The merge is reconsidered: the section returns the same way it left.
    d.captureInverses('merge', () => d.attachSection(removed));
    await history.undo();

    expect(d.sections[idA]!.headline, 'A');
    expect(d.sections[idB]!.headline, 'B');
    expect(history.undoCount, 0);
    expect(history.redoCount, 1);
    expect(notices, hasLength(1), reason: 'the retry is not a second finding');

    await history.redo();
    expect(d.sections[idA]!.headline, 'A, revised');
    expect(d.sections[idB]!.headline, 'B, revised');
  });

  test('D84-04: a redo that fails keeps the entry on the redo side [0930]', () async {
    d.updateHeadline(idA, 'A, revised');
    await history.undo();
    expect(history.redoCount, 1);
    mergeRemoves(d, idA);

    await history.redo();

    expect(history.redoCount, 1);
    expect(history.undoCount, 0);
    expect(notices.single.operation, 'document.reverse');
  });
}
