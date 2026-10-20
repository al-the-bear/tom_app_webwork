/// woneprpd8 — a reversal the store refuses is reported, and costs nothing
/// else its place in the history.
///
/// One history entry may span a document and an annotation: a board drop on
/// an anchored card, an import. The manager drops an entry whose undo throws,
/// so a refusal from the annotation's store would take the document's half of
/// the step with it and tell the user nothing.
library;

import 'package:test/test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = 'a0000000-0000-4000-8000-000000000001';
const idText = 'f0000000-0000-4000-8000-000000000001';

final class _Store extends WebworkAnnotationStoreBase {
  _Store(this.scope);

  @override
  final WebworkAnnotationScope scope;

  bool refuseWrites = false;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}

  @override
  Future<void> removeComment(String sectionId, String commentId) {
    if (refuseWrites) throw StateError('the section is locked by a merge');
    return super.removeComment(sectionId, commentId);
  }
}

void main() {
  late WebworkDocument doc;
  late _Store store;
  late List<TomDiagnosticNotice> notices;
  late WebworkUndoStack history;

  setUp(() async {
    doc = WebworkDocument(rootId: idRoot)
      ..createSection(
          id: idRoot, headline: 'Root', type: WebworkSectionType.container)
      ..createSection(
          id: idText,
          headline: 'Notes',
          type: WebworkSectionType.text,
          parentId: idRoot);
    store = _Store(const WebworkAnnotationScope('/folder'));
    await store.load();
    notices = [];
    history = WebworkUndoStack(doc, onFailure: notices.add);
  });

  Future<void> oneStepAcrossBoth() => history.group('Annotate', () async {
        doc.updateHeadline(idText, 'Notes, revised');
        history.recordAnnotation(await WebworkCommentEdit.add(
          store,
          idText,
          WebworkComment(
            id: 'c1',
            body: 'Check this',
            created: DateTime.utc(2026, 9, 29),
            author: 'ada',
          ),
        ));
      });

  test('WONEPRPD8-1: a step across a document and an annotation is one '
      'entry, and undo reverses both', () async {
    await oneStepAcrossBoth();
    expect(history.undoCount, 1);

    await history.undo();

    expect(doc.sections[idText]!.headline, 'Notes');
    expect(store.annotationsFor(idText).comments, isEmpty);
    expect(notices, isEmpty);
  });

  test('WONEPRPD8-2: a refused reversal is reported with what, where and '
      'why, and says which half moved', () async {
    await oneStepAcrossBoth();
    store.refuseWrites = true;

    await history.undo();

    final notice = notices.single;
    expect(notice.operation, 'annotation.reverse');
    expect(notice.level, TomDiagnosticLevel.error);
    expect(notice.message, contains('Add comment'));
    expect(notice.message, contains(idText));
    expect(notice.message, contains('/folder'));
    expect(notice.message, contains('the section is locked by a merge'));
    expect(notice.message, contains('Nothing in the step was changed'));
    expect(notice.fields.values.join(), isNot(contains('Check this')),
        reason: 'what a person wrote does not go to the log');

    // Atomic (woneprpd84): the composite put the document half back, so the
    // step is whole — neither half moved, as the message says.
    expect(doc.sections[idText]!.headline, 'Notes, revised',
        reason: 'the document half was put back, as the message says');
    expect(store.annotationsFor(idText).comments, hasLength(1),
        reason: 'the annotation keeps its value, as the message says');
  });

  test('WONEPRPD8-3: the step stays in the history, on the side it was on, '
      'and trying again completes it', () async {
    await oneStepAcrossBoth();
    store.refuseWrites = true;
    await history.undo();
    expect(history.undoCount, 1, reason: 'still to be undone');
    expect(history.redoCount, 0, reason: 'nothing was undone');

    store.refuseWrites = false;
    await history.undo();

    expect(doc.sections[idText]!.headline, 'Notes');
    expect(store.annotationsFor(idText).comments, isEmpty);
  });

  test('WONEPRPD8-4: a document half reversed before the annotation refuses '
      'is put back, so the step is whole (woneprpd84)', () async {
    // Annotation first, document second: undo reverses the document half
    // first and only then meets the refusal. Without the composite's put-back
    // the headline would stay reversed while the entry stays on the undo
    // side — the next undo would rename it again.
    await history.group('Annotate', () async {
      history.recordAnnotation(await WebworkCommentEdit.add(
        store,
        idText,
        WebworkComment(
          id: 'c2',
          body: 'Check this too',
          created: DateTime.utc(2026, 9, 30),
          author: 'ada',
        ),
      ));
      doc.updateHeadline(idText, 'Notes, revised');
    });
    store.refuseWrites = true;

    await history.undo();

    expect(doc.sections[idText]!.headline, 'Notes, revised',
        reason: 'put back by the composite');
    expect(store.annotationsFor(idText).comments, hasLength(1));
    expect(history.undoCount, 1);
    expect(history.redoCount, 0);
    expect(notices.single.operation, 'annotation.reverse');
  });
}
