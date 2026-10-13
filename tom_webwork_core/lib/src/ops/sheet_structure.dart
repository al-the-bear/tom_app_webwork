/// D7 §6: inserting and deleting spreadsheet rows and columns.
///
/// A row or column operation is not a cell-map edit. It moves every cell after
/// the insertion point, and with them every thing that names a cell by
/// address: the formulas of this sheet, the D7 §2.3 references other sheets
/// hold into it, the column widths and row heights, and the D7 §7 annotation
/// anchors. Renumbering the cells alone would leave every one of those
/// pointing at whatever now sits at the old address, which is the one outcome
/// the operation must never produce.
///
/// The work is split by where each half lives, because the halves reach
/// different stores:
///
/// * [webworkRestructureSheet] — the sheet itself and every sheet **in the
///   same document** that reads it, through the D2 §2.3 mutation API as one
///   group. This is the part a D32 script performs, because a script's world
///   is one document.
/// * [webworkRewriteForeignSheetReferences] — sheets in **other loaded
///   documents**. Each document has its own mutation stream, so the inverses
///   are captured rather than recorded, for the caller to put into the
///   history of the document where the gesture happened.
/// * [webworkReanchorSheetAnnotations] — the D11 anchors, which live in the
///   folder's collaboration store and not in any document.
///
/// Sheets that are not loaded are not rewritten: they resolve by address and
/// may drift, which is the documented D7 §6 limitation.
library;

import '../collaboration/annotation_edit.dart';
import '../collaboration/annotation_store.dart';
import '../formula/formula_engine.dart';
import '../formula/formula_rewrite.dart';
import '../formula/formula_value.dart';
import '../model/document.dart';
import '../model/mutation.dart';
import '../model/ref.dart';
import '../model/section.dart';
import '../model/sheet.dart';

/// Which way a [WebworkSheetShift] runs.
enum WebworkSheetAxis { row, column }

/// One D7 §6 operation: insert or delete [count] rows or columns starting at
/// the **0-based** index [at].
///
/// 0-based because that is the D32 §2.4 coordinate system for indices
/// (`cellAt`, `range`); an A1 address is the other one, and a row index is
/// never one of those. Row index 0 is row `1`.
class WebworkSheetShift {
  final WebworkSheetAxis axis;
  final int at;
  final int count;
  final bool insert;

  WebworkSheetShift._(this.axis, this.at, this.count, this.insert) {
    if (at < 0) throw RangeError.value(at, 'at', 'must not be negative');
    if (count < 1) throw RangeError.value(count, 'count', 'must be positive');
  }

  WebworkSheetShift.insertRows(int at, {int count = 1})
    : this._(WebworkSheetAxis.row, at, count, true);
  WebworkSheetShift.deleteRows(int at, {int count = 1})
    : this._(WebworkSheetAxis.row, at, count, false);
  WebworkSheetShift.insertColumns(int at, {int count = 1})
    : this._(WebworkSheetAxis.column, at, count, true);
  WebworkSheetShift.deleteColumns(int at, {int count = 1})
    : this._(WebworkSheetAxis.column, at, count, false);

  /// The history label — what a person reads next to Undo.
  String get label {
    final noun = axis == WebworkSheetAxis.row ? 'row' : 'column';
    return '${insert ? 'Insert' : 'Delete'} $noun${count == 1 ? '' : 's'}';
  }

  /// Where the 0-based coordinate [c] on this axis goes, or null when it was
  /// deleted.
  int? _moveIndex(int c) {
    if (c < at) return c;
    if (insert) return c + count;
    if (c < at + count) return null;
    return c - count;
  }

  int _coordinate(CellAddress a) =>
      axis == WebworkSheetAxis.row ? a.row - 1 : a.column;

  CellAddress _withCoordinate(CellAddress a, int c) =>
      axis == WebworkSheetAxis.row
      ? CellAddress(a.column, c + 1)
      : CellAddress(c, a.row);

  /// Where the cell at [address] goes, or null when it was deleted.
  CellAddress? _moveAddress(CellAddress address) {
    final moved = _moveIndex(_coordinate(address));
    return moved == null ? null : _withCoordinate(address, moved);
  }

  /// [anchor] moved with its cell (D7 §7), null when its cell was deleted, and
  /// unchanged when it is not an A1 address at all — a block id is opaque
  /// (D2 §4.1), and one this operation cannot read is not one it may touch.
  String? moveAnchor(String anchor) {
    final CellAddress address;
    try {
      address = CellAddress.parse(anchor);
    } on FormatException {
      return anchor;
    }
    return _moveAddress(address)?.encode();
  }

  /// [reference] pointing at the same cells after the shift (D7 §2.2).
  ///
  /// **Every** reference moves, `$`-absolute ones included: `$` governs copy
  /// and fill, and a structural edit keeps a reference on its cell whatever its
  /// markers say. The markers themselves are kept, so the next fill behaves as
  /// the author set it up to. A reference whose cell was deleted becomes the
  /// `#REF!` literal. A range keeps whatever of it survives — an insert inside
  /// it widens it, a delete inside it narrows it — and is `#REF!` only when
  /// none of it does.
  FormulaNode _moveReference(FormulaNode reference) {
    switch (reference) {
      case CellReference():
        final moved = _moveAddress(reference.address);
        if (moved == null) return const ErrorLiteral(FormulaError.ref);
        return CellReference(
          moved,
          absoluteColumn: reference.absoluteColumn,
          absoluteRow: reference.absoluteRow,
          sheet: reference.sheet,
        );
      case RangeReference():
        final low = _coordinate(reference.start);
        final high = _coordinate(reference.end);
        int? first;
        int? last;
        for (var c = low; c <= high; c++) {
          final moved = _moveIndex(c);
          if (moved == null) continue;
          first ??= moved;
          last = moved;
        }
        if (first == null) return const ErrorLiteral(FormulaError.ref);
        return RangeReference(
          _withCoordinate(reference.start, first),
          _withCoordinate(reference.end, last!),
          startAbsoluteColumn: reference.startAbsoluteColumn,
          startAbsoluteRow: reference.startAbsoluteRow,
          endAbsoluteColumn: reference.endAbsoluteColumn,
          endAbsoluteRow: reference.endAbsoluteRow,
          sheet: reference.sheet,
        );
      default:
        return reference;
    }
  }

  /// [sheet] with this shift applied: cells re-keyed (deleted ones dropped),
  /// its own formulas rewritten, column definitions re-lettered with their
  /// widths, row overrides renumbered with their heights.
  ///
  /// A formula's D7 §2.3 references into *other* sheets are left alone —
  /// nothing about those sheets moved. A reference *back into* this sheet by
  /// its own section id is a local reference in all but spelling, so
  /// [selfId] moves it too.
  WebworkSheet applyTo(WebworkSheet sheet, {String? selfId}) {
    final cells = <CellAddress, WebworkSheetCell>{};
    for (final entry in sheet.cells.entries) {
      final moved = _moveAddress(entry.key);
      if (moved == null) continue;
      final formula = entry.value.formula;
      cells[moved] = formula == null
          ? entry.value
          : WebworkSheetCell.formula(
              rewriteFormula(
                formula,
                readsThisSheet: (s) => s == null || _names(s, selfId),
              ),
            );
    }
    return WebworkSheet(
      columns: axis == WebworkSheetAxis.column
          ? _columns(sheet.columns)
          : sheet.columns,
      cells: cells,
      rows: axis == WebworkSheetAxis.row ? _rows(sheet.rows) : sheet.rows,
    );
  }

  /// [formula] with each reference [readsThisSheet] accepts moved, given the
  /// reference's §2.3 sheet string (null for the formula's own sheet).
  String rewriteFormula(
    String formula, {
    required bool Function(String? sheet) readsThisSheet,
  }) => webworkRewriteFormula(
    formula,
    (reference) =>
        readsThisSheet(switch (reference) {
          CellReference(:final sheet) => sheet,
          RangeReference(:final sheet) => sheet,
          _ => null,
        })
        ? _moveReference(reference)
        : reference,
  );

  List<WebworkSheetColumn> _columns(List<WebworkSheetColumn> columns) {
    // §1.1: a column's key is its position's letters, so the list is rebuilt
    // positionally and re-lettered; a width travels with its column.
    final widths = <double?>[for (final c in columns) c.width];
    // Past the declared columns there is nothing to shift: an insert there
    // declares nothing (the codec declares a column when a cell lands in it).
    if (insert) {
      if (at < widths.length) {
        widths.insertAll(at, List<double?>.filled(count, null));
      }
    } else if (at < widths.length) {
      final end = at + count > widths.length ? widths.length : at + count;
      widths.removeRange(at, end);
    }
    return [
      for (var i = 0; i < widths.length; i++)
        WebworkSheetColumn(
          key: CellAddress.lettersFromColumnIndex(i),
          width: widths[i],
        ),
    ];
  }

  List<WebworkSheetRow> _rows(List<WebworkSheetRow> rows) => [
    for (final row in rows)
      if (_moveIndex(row.row - 1) case final moved?)
        WebworkSheetRow(row: moved + 1, height: row.height),
  ];

  /// Whether the §2.3 sheet string [sheet] names the section [sectionId].
  ///
  /// Matched on the section id alone: the id is a UUID, and the locator in
  /// front of it is relative to whichever document holds the formula, so two
  /// spellings of one target are routine and two targets with one id are not.
  static bool _names(String sheet, String? sectionId) {
    if (sectionId == null) return false;
    try {
      return WebworkRef.parse(sheet).sectionId == sectionId;
    } on FormatException {
      return false;
    }
  }

  /// The wire form a D32 script command carries.
  Map<String, Object?> toMap() => {
    'axis': axis.name,
    'at': at,
    'count': count,
    'insert': insert,
  };

  static WebworkSheetShift fromMap(Map<String, Object?> map) =>
      WebworkSheetShift._(
        WebworkSheetAxis.values.byName(map['axis']! as String),
        map['at']! as int,
        map['count']! as int,
        map['insert']! as bool,
      );

  @override
  bool operator ==(Object other) =>
      other is WebworkSheetShift &&
      other.axis == axis &&
      other.at == at &&
      other.count == count &&
      other.insert == insert;

  @override
  int get hashCode => Object.hash(axis, at, count, insert);

  @override
  String toString() => '$label at $at (x$count)';
}

/// A shift applied to one section — what a script run reports so that the
/// parts a script cannot reach (other documents, the collaboration store) can
/// follow it.
class WebworkSheetShiftRecord {
  final String sectionId;
  final WebworkSheetShift shift;

  const WebworkSheetShiftRecord(this.sectionId, this.shift);

  @override
  bool operator ==(Object other) =>
      other is WebworkSheetShiftRecord &&
      other.sectionId == sectionId &&
      other.shift == shift;

  @override
  int get hashCode => Object.hash(sectionId, shift);
}

/// Applies [shift] to the spreadsheet [host] and rewrites every other
/// spreadsheet **of the same document** whose formulas read it, as **one**
/// D2 §2.3 group labelled [label] (default: the shift's own).
///
/// Refuses a section that is not a spreadsheet or not in a document, before
/// writing anything.
void webworkRestructureSheet(
  WebworkSection host,
  WebworkSheetShift shift, {
  String? label,
}) {
  if (host.type != WebworkSectionType.spreadsheet) {
    throw StateError(
      'Section ${host.id} is ${host.type.name}, not a spreadsheet',
    );
  }
  final document = host.document;
  if (document == null) {
    throw StateError('Section ${host.id} is not in a document');
  }
  const codec = WebworkSheetCodec();
  document.runGroup(label ?? shift.label, () {
    final sheet = codec.sheetFromSection(host);
    codec.storeSheetInSection(
      host,
      shift.applyTo(sheet, selfId: host.id),
      label: label ?? shift.label,
    );
    _rewriteReaders(document.sections.values, host.id, shift, label);
  });
}

/// Rewrites the D7 §2.3 references into [hostId] held by the spreadsheets of
/// each document in [documents], for a [shift] already applied to the host.
///
/// Each document's writes go through its own mutation API but are **captured**
/// rather than recorded ([WebworkDocument.captureInverses]): the gesture
/// happened in the host's document, and its one undo entry has to reverse
/// these too. The returned inverses are that caller's to record — in the
/// shell, `WebworkUndoStack.recordForeign`. A document with nothing to rewrite
/// returns nothing.
List<(WebworkDocument, WebworkMutation)> webworkRewriteForeignSheetReferences(
  String hostId,
  WebworkSheetShift shift,
  Iterable<WebworkDocument> documents, {
  String? label,
}) {
  final out = <(WebworkDocument, WebworkMutation)>[];
  for (final document in documents) {
    if (document.sections.containsKey(hostId)) continue;
    final group = document.captureInverses(
      label ?? shift.label,
      () => _rewriteReaders(document.sections.values, hostId, shift, label),
    );
    if (group.isNotEmpty) out.add((document, group));
  }
  return out;
}

void _rewriteReaders(
  Iterable<WebworkSection> sections,
  String hostId,
  WebworkSheetShift shift,
  String? label,
) {
  const codec = WebworkSheetCodec();
  for (final section in sections.toList()) {
    if (section.id == hostId ||
        section.type != WebworkSectionType.spreadsheet) {
      continue;
    }
    final sheet = codec.sheetFromSection(section);
    var changed = false;
    final cells = <CellAddress, WebworkSheetCell>{};
    for (final entry in sheet.cells.entries) {
      final formula = entry.value.formula;
      if (formula == null) {
        cells[entry.key] = entry.value;
        continue;
      }
      final rewritten = shift.rewriteFormula(
        formula,
        readsThisSheet: (s) => s != null && WebworkSheetShift._names(s, hostId),
      );
      if (rewritten != formula) changed = true;
      cells[entry.key] = WebworkSheetCell.formula(rewritten);
    }
    if (!changed) continue;
    codec.storeSheetInSection(
      section,
      WebworkSheet(columns: sheet.columns, cells: cells, rows: sheet.rows),
      label: label ?? shift.label,
    );
  }
}

/// Moves the D11 anchors of [sectionId]'s comments and todos with their cells
/// (D7 §7), returning one reversible edit per annotation that moved.
///
/// An anchor on a deleted cell becomes **section-level** rather than being
/// left on its old address: left there, it would name whatever cell now sits
/// at that address, which is a comment on the wrong row. Section level is what
/// degrade-never-delete shows for an anchor that no longer resolves, so this
/// is that degradation made explicit — and the comment is kept.
///
/// [author] and [now] stamp the edit (D11 §7.2 merges on the stamp, so a move
/// that did not stamp could be lost to a remote copy of the old anchor).
/// Sidecar appointments carry no block anchor and are untouched.
Future<List<WebworkAnnotationEdit>> webworkReanchorSheetAnnotations(
  WebworkAnnotationStore store,
  String sectionId,
  WebworkSheetShift shift, {
  required String author,
  required DateTime now,
  String? label,
}) async {
  await store.loadSection(sectionId);
  final annotations = store.annotationsFor(sectionId);
  final edits = <WebworkAnnotationEdit>[];
  for (final comment in [...annotations.comments]) {
    final anchor = comment.blockId;
    if (anchor == null) continue;
    final moved = shift.moveAnchor(anchor);
    if (moved == anchor) continue;
    final edit = await WebworkCommentEdit.update(
      store,
      sectionId,
      comment.anchoredAt(moved),
      label: label ?? shift.label,
      editedAt: now,
      editor: author,
    );
    if (edit != null) edits.add(edit);
  }
  for (final todo in [...annotations.todos]) {
    final anchor = todo.envelope.blockId;
    if (anchor == null) continue;
    final moved = shift.moveAnchor(anchor);
    if (moved == anchor) continue;
    final edit = await WebworkTodoAnnotationEdit.update(
      store,
      sectionId,
      todo.withEnvelope(todo.envelope.anchoredAt(moved)),
      label: label ?? shift.label,
      editedAt: now,
      editor: author,
    );
    if (edit != null) edits.add(edit);
  }
  return edits;
}
