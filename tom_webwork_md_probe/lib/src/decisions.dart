/// The decisions that are the host's (`doc/md_browser_page_protocol.md`,
/// section 6), answered from Dart: the guarded line edit and the inline marks,
/// through the TomSpecs runtime (`tom_som_dart_runtime`).
///
/// A port of the extension's `applyMdLineEdit`
/// (`src/utils/markdownBrowserEdits.ts`) and `review-marks.ts`
/// (`decideMark`, `commentMark`, `decideAllChanges`, `decideAuthorChanges`,
/// `reviewMarkEdit`), which do the same through the runtime's TypeScript
/// twin. test/decisions_test.dart holds the two to one result.
library;

import 'package:tom_som_dart_runtime/tom_som_dart_runtime.dart';

/// The outcome of a decision: the new text, or why it was refused.
class DecisionResult {
  const DecisionResult.ok(this.text) : ok = true, reason = null;
  const DecisionResult.refused(this.reason) : ok = false, text = null;

  final bool ok;
  final String? text;
  final String? reason;

  Map<String, Object?> toJson() =>
      ok ? {'ok': true, 'text': text} : {'ok': false, 'reason': reason};
}

/// Protocol section 6.1: replace lines [startLine]..[endLine] (exclusive) of
/// [fileText] with [replacement], only while they still hold [expected]. A CRLF
/// file keeps its line endings; the comparison ignores them.
DecisionResult applyMdLineEdit(
  String fileText, {
  required int startLine,
  required int endLine,
  required String expected,
  required String replacement,
}) {
  final eol = fileText.contains('\r\n') ? '\r\n' : '\n';
  final lines = fileText.split(RegExp(r'\r?\n'));
  if (startLine < 0 || endLine < startLine || endLine > lines.length) {
    return DecisionResult.refused(
      'Lines ${startLine + 1}–$endLine are not in the file '
      '(${lines.length} lines). Reload the document.',
    );
  }
  final current = lines.sublist(startLine, endLine).join('\n');
  if (current != expected.replaceAll('\r\n', '\n')) {
    return const DecisionResult.refused(
      'The file changed since it was shown here. Reload the document and try '
      'again.',
    );
  }
  final next = [
    ...lines.sublist(0, startLine),
    ...replacement.replaceAll(RegExp(r'\r\n|\r'), '\n').split('\n'),
    ...lines.sublist(endLine),
  ];
  return DecisionResult.ok(next.join(eol));
}

const String _scratch = 'text';

/// The kinds that are changes; highlights and comments are not.
const Set<SpecMarkKind> _changeKinds = {
  SpecMarkKind.insertion,
  SpecMarkKind.deletion,
  SpecMarkKind.substitution,
};

(SpecDocument, SpecReviewAnnotations) _scratchOf(String text) {
  final doc = SpecDocument()..setContent(_scratch, text);
  return (doc, SpecReviewAnnotations(doc));
}

/// [text] with one mark decided: the [occurrence]-th (0-based) mark whose
/// markup is [markup]; `accept` takes a change (and removes a highlight or a
/// comment, the text it was on staying), `reject` undoes it.
DecisionResult decideMark(
  String text, {
  required String markup,
  required int occurrence,
  required bool accept,
}) {
  final (doc, notes) = _scratchOf(text);
  final same = notes.listMarks().where((m) => m.markup == markup).toList();
  if (occurrence >= same.length || occurrence < 0) {
    return DecisionResult.refused(
      'The mark $markup is not in the text (any more). Reload the document.',
    );
  }
  notes.decideMarks({
    same[occurrence].id: accept
        ? SpecMarkDecision.accept
        : SpecMarkDecision.reject,
  }, revision: notes.revision());
  return DecisionResult.ok(doc.content(_scratch) ?? '');
}

/// [text] with a comment written on a change (`comment`) or a comment's text
/// replaced (`edit`), through the runtime, which refuses what SOM section
/// 11.9.3 refuses.
DecisionResult commentMark(
  String text, {
  required String markup,
  required int occurrence,
  required bool edit,
  required String comment,
}) {
  final (doc, notes) = _scratchOf(text);
  final same = notes.listMarks().where((m) => m.markup == markup).toList();
  if (occurrence >= same.length || occurrence < 0) {
    return DecisionResult.refused(
      'The mark $markup is not in the text (any more). Reload the document.',
    );
  }
  try {
    if (edit) {
      notes.editMarkComment(
        same[occurrence].id,
        comment.trim(),
        revision: notes.revision(),
      );
    } else {
      notes.commentChange(
        same[occurrence].id,
        comment.trim(),
        revision: notes.revision(),
      );
    }
  } on Object catch (e) {
    return DecisionResult.refused(
      e is SpecReviewAnnotationError ? e.message : '$e',
    );
  }
  return DecisionResult.ok(doc.content(_scratch) ?? '');
}

/// [text] with every change mark accepted or rejected (comments and
/// highlights stay), and how many were decided.
(String, int) decideAllChanges(String text, {required bool accept}) {
  final (doc, notes) = _scratchOf(text);
  final changes = notes
      .listMarks()
      .where((m) => _changeKinds.contains(m.markKind))
      .toList();
  if (changes.isEmpty) return (text, 0);
  final value = accept ? SpecMarkDecision.accept : SpecMarkDecision.reject;
  notes.decideMarks({
    for (final m in changes) m.id: value,
  }, revision: notes.revision());
  return (doc.content(_scratch) ?? '', changes.length);
}

/// [text] with every change mark [author] made (SOM section 11.9.8) accepted or
/// rejected, and how many.
(String, int) decideAuthorChanges(
  String text, {
  required String author,
  required bool accept,
}) {
  final (doc, notes) = _scratchOf(text);
  final changes = notes
      .listMarks()
      .where(
        (m) => _changeKinds.contains(m.markKind) && m.authors.contains(author),
      )
      .toList();
  if (changes.isEmpty) return (text, 0);
  final value = accept ? SpecMarkDecision.accept : SpecMarkDecision.reject;
  notes.decideMarks({
    for (final m in changes) m.id: value,
  }, revision: notes.revision());
  return (doc.content(_scratch) ?? '', changes.length);
}

/// Protocol section 6.2: [fileText] with one mark of a block decided. The lines
/// [startLine]..[endLine] must still hold [expected]; the decided block
/// replaces them. [decision]: `accept`, `reject`, `remove`, `comment`, `edit`.
DecisionResult reviewMarkEdit(
  String fileText, {
  required int startLine,
  required int endLine,
  required String expected,
  required String markup,
  required int occurrence,
  required String decision,
  String? text,
}) {
  final check = applyMdLineEdit(
    fileText,
    startLine: startLine,
    endLine: endLine,
    expected: expected,
    replacement: expected,
  );
  if (!check.ok) return check;
  final block = expected.replaceAll('\r\n', '\n');
  final decided = decision == 'comment' || decision == 'edit'
      ? commentMark(
          block,
          markup: markup,
          occurrence: occurrence,
          edit: decision == 'edit',
          comment: text ?? '',
        )
      : decideMark(
          block,
          markup: markup,
          occurrence: occurrence,
          accept: decision != 'reject',
        );
  if (!decided.ok) return decided;
  return applyMdLineEdit(
    fileText,
    startLine: startLine,
    endLine: endLine,
    expected: expected,
    replacement: decided.text!,
  );
}
