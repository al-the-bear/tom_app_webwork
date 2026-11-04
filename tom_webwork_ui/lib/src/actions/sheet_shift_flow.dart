/// The shell's half of D7 §6: the parts of a row/column operation that no
/// single document can reach.
///
/// Core rewrites the sheet and the sheets of its own document
/// (`webworkRestructureSheet`). What is left needs the workspace: sheets in the
/// **other open documents** that read this one, and the **annotation anchors**
/// in the folder's collaboration store. Both land in the history of the
/// document where the gesture happened, inside the same entry, so one Undo
/// reverses all of it.
library;

import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../shell/app_state.dart';

/// Applies [shift] to the spreadsheet [section] with the whole D7 §6 rewrite,
/// as **one** history entry.
///
/// What the grid's row and column commands call. A section in no open
/// document is still restructured, through core alone: with no workspace
/// there are no other documents and no annotation store to follow it.
Future<void> runWebworkSheetShift(
  WebworkAppState app,
  WebworkSection section,
  WebworkSheetShift shift,
) async {
  final document = section.document;
  final locator = document == null ? null : app.workspace.locatorOf(document);
  final history = locator == null ? null : app.undoFor(locator);
  if (locator == null || history == null) {
    webworkRestructureSheet(section, shift);
    return;
  }
  final record = WebworkSheetShiftRecord(section.id, shift);
  final edits = await history.group(shift.label, () async {
    webworkRestructureSheet(section, shift);
    return _follow(app, locator, history, [record]);
  });
  await _deliver(app, locator, history, edits, shift.label);
}

/// Follows the shifts a script run applied (D32 §2.4) into what the run could
/// not reach, recording into the history group the caller has open.
///
/// For [runWebworkScriptSection], which runs the script inside that group so
/// the run's own entry and these writes are one.
Future<List<WebworkAnnotationEdit>> followWebworkSheetShifts(
  WebworkAppState app,
  String locator,
  WebworkUndoStack history,
  List<WebworkSheetShiftRecord> records,
) => _follow(app, locator, history, records);

/// Delivers what [followWebworkSheetShifts] wrote, reporting a refused
/// delivery through the history rather than throwing: the anchors moved, and
/// only their delivery did not (D11 §7.3).
Future<void> deliverWebworkSheetShiftAnnotations(
  WebworkAppState app,
  String locator,
  WebworkUndoStack history,
  List<WebworkAnnotationEdit> edits,
  String label,
) => _deliver(app, locator, history, edits, label);

Future<List<WebworkAnnotationEdit>> _follow(
  WebworkAppState app,
  String locator,
  WebworkUndoStack history,
  List<WebworkSheetShiftRecord> records,
) async {
  final home = app.workspace.documents[locator];
  final others = [
    for (final document in app.workspace.documents.values)
      if (!identical(document, home)) document,
  ];
  final store = app.annotationsFor(locator);
  final author = app.annotations?.author;
  final edits = <WebworkAnnotationEdit>[];
  for (final record in records) {
    for (final (document, inverse) in webworkRewriteForeignSheetReferences(
      record.sectionId,
      record.shift,
      others,
    )) {
      history.recordForeign(document, inverse);
    }
    if (store == null || author == null) continue;
    final moved = await webworkReanchorSheetAnnotations(
      store,
      record.sectionId,
      record.shift,
      author: author,
      now: DateTime.now().toUtc(),
    );
    moved.forEach(history.recordAnnotation);
    edits.addAll(moved);
  }
  return edits;
}

Future<void> _deliver(
  WebworkAppState app,
  String locator,
  WebworkUndoStack history,
  List<WebworkAnnotationEdit> edits,
  String label,
) async {
  if (edits.isEmpty) return;
  final store = edits.first.store;
  try {
    await store.flush();
  } catch (error) {
    history.onFailure(
      webworkAnnotationDeliveryNotice(
        scope: store.scope.folder,
        sectionId: edits.first.sectionId,
        label: label,
        error: error,
      ),
    );
  }
}
