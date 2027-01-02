/// Route 2's review engine: every text-changing decision on one block,
/// through the TomSpecs runtime (`tom_som_dart_runtime`) — the same calls
/// route 1's Dart host makes, without a page in between. The block's text is
/// one content value of a scratch document, so the runtime's rules decide
/// what it becomes.
library;

import 'package:tom_som_dart_runtime/tom_som_dart_runtime.dart';

import '../decisions.dart';
import 'md_inline.dart';

/// What is done with one mark.
enum MdMarkDecision {
  /// Take a change; remove a highlight or a comment, keeping its text.
  accept,

  /// Undo a change.
  reject,
}

const String _value = 'block';

(SpecDocument, SpecReviewAnnotations) _scratch(String text) {
  final doc = SpecDocument()..setContent(_value, text);
  return (doc, SpecReviewAnnotations(doc));
}

SpecMarkKind _specKind(MdMarkKind k) => switch (k) {
  MdMarkKind.insertion => SpecMarkKind.insertion,
  MdMarkKind.deletion => SpecMarkKind.deletion,
  MdMarkKind.substitution => SpecMarkKind.substitution,
  MdMarkKind.highlight => SpecMarkKind.highlight,
  MdMarkKind.comment => SpecMarkKind.comment,
};

/// The marks of [text] as the runtime reads them.
List<SpecMarkEntry> mdRuntimeMarks(String text) =>
    _scratch(text).$2.listMarks();

/// [text] with the mark [mark] decided. Refused when the runtime does not
/// see that mark at that place (the text changed underneath).
DecisionResult mdDecideMark(
  String text,
  MdInlineMark mark,
  MdMarkDecision decision,
) {
  final (doc, notes) = _scratch(text);
  final marks = notes.listMarks();
  if (mark.index >= marks.length ||
      marks[mark.index].markKind != _specKind(mark.kind)) {
    return const DecisionResult.refused(
      'The mark is not there any more. Reload the document.',
    );
  }
  notes.decideMarks({
    marks[mark.index].id: decision == MdMarkDecision.accept
        ? SpecMarkDecision.accept
        : SpecMarkDecision.reject,
  }, revision: notes.revision());
  return DecisionResult.ok(doc.content(_value) ?? '');
}

/// [text] with the passage `start..end` commented as a commented highlight
/// `{== passage ==}{>> comment <<}` with the attribution token
/// `{@author time}` (SOM sections 11.9.3 and 11.9.10). Checked against the
/// runtime: it must read back as one highlight with that comment and author.
DecisionResult mdCommentPassage(
  String text, {
  required int start,
  required int end,
  required String comment,
  required String author,
  String? at,
}) {
  if (start < 0 || end > text.length || start >= end) {
    return const DecisionResult.refused('Select a passage to comment.');
  }
  final passage = text.substring(start, end);
  if (passage.trim().isEmpty || passage.contains('\n\n')) {
    return const DecisionResult.refused(
      'A comment goes on a passage within one paragraph.',
    );
  }
  final c = comment.trim();
  if (c.isEmpty || c.contains('<<}') || c.contains('\n\n')) {
    return const DecisionResult.refused(
      'The comment is empty or holds a mark delimiter or a blank line.',
    );
  }
  // The attribution token (SOM section 11.9.10), as the runtime writes it; the
  // runtime keeps its own formatter private, and reads this one back below.
  final time = at == null ? systemReviewTime() : normalizeReviewTime(at);
  final token = '{@$author $time}';
  final before = mdRuntimeMarks(text).length;
  final next =
      '${text.substring(0, start)}{==$passage==}{>>$c<<}$token'
      '${text.substring(end)}';
  final marks = mdRuntimeMarks(next);
  final made = marks.where(
    (m) =>
        m.markKind == SpecMarkKind.highlight &&
        m.comment == c &&
        m.authors.contains(author),
  );
  if (marks.length != before + 1 || made.isEmpty) {
    return const DecisionResult.refused(
      'The passage holds a mark; comment a passage outside marks.',
    );
  }
  return DecisionResult.ok(next);
}

/// [text] rewritten to [edited] as a tracked change (`setMarked`): the
/// difference written as marks with [author]'s attribution token.
DecisionResult mdTrackedEdit(
  String text,
  String edited, {
  required String author,
  String? at,
}) {
  final (doc, notes) = _scratch(text);
  try {
    notes.setMarked(path: _value, text: edited, author: author, at: at);
  } on SpecReviewAnnotationError catch (e) {
    return DecisionResult.refused(e.message);
  }
  return DecisionResult.ok(doc.content(_value) ?? '');
}

/// The text a tracked edit starts from: the changes accepted, comments and
/// highlights kept.
String mdEditableText(String text) => decideAllChanges(text, accept: true).$1;

/// [text] (a question block) with [answer] written as the team answer of
/// [questionId].
DecisionResult mdAnswer(
  String text,
  String questionId,
  String answer, {
  String? at,
}) {
  final (doc, notes) = _scratch(text);
  try {
    notes.setAnswer(questionId, answer, at: at);
  } on SpecReviewAnnotationError catch (e) {
    return DecisionResult.refused(e.message);
  }
  return DecisionResult.ok(doc.content(_value) ?? '');
}
