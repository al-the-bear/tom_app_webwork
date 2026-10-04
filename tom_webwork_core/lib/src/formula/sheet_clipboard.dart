/// Copy, paste and fill of spreadsheet cells (D7 §2.2, §5.4).
///
/// What moves is a cell's **source**: a literal verbatim, a formula with its
/// relative references shifted by the offset and its `$`-absolute parts kept,
/// and a section cell as another transclusion of the same section (D5 §3.2 —
/// shared, not copied). Structural rewriting — a row or column inserted or
/// deleted — is the other consumer of the `$` markers and lives in
/// `formula_rewrite.dart` / `sheet_structure.dart`; the difference is that a
/// structural rewrite keeps *every* reference on its cell, while a copy keeps
/// only the absolute ones.
///
/// Every write here is one D2 §2.3 group: the body and the child slots a
/// pasted section cell needs are one undo step, and a refused paste writes
/// nothing.
library;

import '../model/document.dart';
import '../model/locator.dart';
import '../model/ref.dart';
import '../model/ref_resolver.dart';
import '../model/section.dart';
import '../model/sheet.dart';
import '../ops/reference.dart';
import '../search/section_text.dart';
import '../serialize/plain_text_emitter.dart';
import '../serialize/serialized_block.dart';
import 'formula_engine.dart';
import 'formula_rewrite.dart';
import 'formula_value.dart';

/// [formula] as it reads after being copied [columns] to the right and [rows]
/// down (either may be negative): every relative row or column moves, every
/// `$`-absolute one stays (D7 §2.2).
///
/// A reference whose relative part would move off the sheet — left of `A` or
/// above row 1 — becomes `#REF!`, as in every spreadsheet: there is no cell it
/// could name. A range becomes `#REF!` as a whole when either corner does.
///
/// [sheet], when given, rewrites the §2.3 quoted reference of a cross-section
/// reference — what a paste into another document needs, because a locator is
/// written relative to the document holding it. A reference to another sheet
/// is shifted like a local one: copying `='#x'!A1` one row down reads `A2`
/// there.
///
/// A formula that does not parse is returned unchanged: it is `#ERROR!`
/// wherever it is, and a rewrite that cannot read it has nothing to move. So
/// is a formula a zero offset and no [sheet] rewrite leave alone, so that a
/// copy does not reformat the source it copies.
String webworkShiftFormula(
  String formula, {
  required int columns,
  required int rows,
  String? Function(String sheet)? sheet,
}) {
  if (columns == 0 && rows == 0 && sheet == null) return formula;
  return webworkRewriteFormula(
    formula,
    (reference) => _shift(reference, columns, rows, sheet),
  );
}

FormulaNode _shift(
  FormulaNode reference,
  int columns,
  int rows,
  String? Function(String sheet)? rebase,
) {
  String? sheetOf(String? written) =>
      written == null || rebase == null ? written : (rebase(written) ?? written);
  int? column(int at, bool absolute) {
    final moved = absolute ? at : at + columns;
    return moved < 0 ? null : moved;
  }

  int? row(int at, bool absolute) {
    final moved = absolute ? at : at + rows;
    return moved < 1 ? null : moved;
  }

  switch (reference) {
    case CellReference():
      final c = column(reference.address.column, reference.absoluteColumn);
      final r = row(reference.address.row, reference.absoluteRow);
      if (c == null || r == null) return const ErrorLiteral(FormulaError.ref);
      return CellReference(
        CellAddress(c, r),
        absoluteColumn: reference.absoluteColumn,
        absoluteRow: reference.absoluteRow,
        sheet: sheetOf(reference.sheet),
      );
    case RangeReference():
      final c1 = column(reference.start.column, reference.startAbsoluteColumn);
      final r1 = row(reference.start.row, reference.startAbsoluteRow);
      final c2 = column(reference.end.column, reference.endAbsoluteColumn);
      final r2 = row(reference.end.row, reference.endAbsoluteRow);
      if (c1 == null || r1 == null || c2 == null || r2 == null) {
        return const ErrorLiteral(FormulaError.ref);
      }
      // A range with one absolute corner can turn inside out when the other
      // corner moves past it; the rectangle is the same, so each axis is put
      // back in order with its `$` marker travelling with its coordinate.
      final (left, leftAbs, right, rightAbs) = c1 <= c2
          ? (c1, reference.startAbsoluteColumn, c2, reference.endAbsoluteColumn)
          : (c2, reference.endAbsoluteColumn, c1, reference.startAbsoluteColumn);
      final (top, topAbs, bottom, bottomAbs) = r1 <= r2
          ? (r1, reference.startAbsoluteRow, r2, reference.endAbsoluteRow)
          : (r2, reference.endAbsoluteRow, r1, reference.startAbsoluteRow);
      return RangeReference(
        CellAddress(left, top),
        CellAddress(right, bottom),
        startAbsoluteColumn: leftAbs,
        startAbsoluteRow: topAbs,
        endAbsoluteColumn: rightAbs,
        endAbsoluteRow: bottomAbs,
        sheet: sheetOf(reference.sheet),
      );
    default:
      return reference;
  }
}

/// A rectangle of copied cells: their sources, where they came from, and the
/// plain-text flavor a target that is not a spreadsheet receives.
class WebworkSheetClip {
  /// Where the cells were copied from.
  final WebworkCellRect source;

  /// The populated cells of [source], by their address there. An address of
  /// [source] with no entry was empty, and pastes as empty.
  final Map<CellAddress, WebworkSheetCell> cells;

  /// The document the cells were copied in — what a paste into another
  /// document rebases their locators from.
  final WebworkDocument? document;

  /// [document]'s locator, when the copier knew it.
  final String? locator;

  /// The D5 §8 plain-text flavor: the computed values, never the formulas.
  final String text;

  const WebworkSheetClip({
    required this.source,
    required this.cells,
    required this.text,
    this.document,
    this.locator,
  });
}

/// A clip of [text] that came from outside Webwork, to be pasted at [at].
///
/// Rows are lines; cells are split on tabs — what every spreadsheet puts on
/// the clipboard — or, for a line written as a Markdown table row
/// (`| a | b |`, the text flavor [webworkCopySheetCells] produces), on its
/// pipes, with the `| --- |` rule line dropped. Each cell is read as the grid
/// reads a typed entry (D7 §5.1): a leading `=` is a formula, numeric text a
/// number, anything else a string, and an empty cell is empty. Formulas are
/// taken as written and not shifted: text carries no position to shift from.
WebworkSheetClip webworkSheetClipFromText(String text, {required CellAddress at}) {
  final lines = text.replaceAll('\r\n', '\n').split('\n');
  while (lines.isNotEmpty && lines.last.isEmpty) {
    lines.removeLast();
  }
  final table = lines.isNotEmpty &&
      lines.every((line) {
        final t = line.trim();
        return t.length >= 2 && t.startsWith('|') && t.endsWith('|');
      });
  final rows = <List<String>>[];
  for (final line in lines) {
    if (!table) {
      rows.add(line.split('\t'));
      continue;
    }
    final t = line.trim();
    final cells = t
        .substring(1, t.length - 1)
        .split(RegExp(r'(?<!\\)\|'))
        .map((cell) => cell.trim().replaceAll(r'\|', '|'))
        .toList();
    if (cells.every((cell) => RegExp(r'^:?-{3,}:?$').hasMatch(cell))) continue;
    rows.add(cells);
  }
  final width = rows.isEmpty
      ? 1
      : rows.map((row) => row.length).reduce((a, b) => a > b ? a : b);
  final cells = <CellAddress, WebworkSheetCell>{};
  for (var r = 0; r < rows.length; r++) {
    for (var c = 0; c < rows[r].length; c++) {
      final raw = rows[r][c];
      if (raw.isEmpty) continue;
      cells[CellAddress(at.column + c, at.row + r)] = raw.startsWith('=')
          ? WebworkSheetCell.formula(raw)
          : WebworkSheetCell.value(num.tryParse(raw) ?? raw);
    }
  }
  return WebworkSheetClip(
    source: WebworkCellRect(
      at,
      CellAddress(
        at.column + width - 1,
        at.row + (rows.isEmpty ? 1 : rows.length) - 1,
      ),
    ),
    cells: cells,
    text: text,
  );
}

/// Copies [rect] of [section], a spreadsheet section.
///
/// The cells travel as sources ([WebworkSheetClip.cells]); [WebworkSheetClip.text]
/// is what a target that is not a spreadsheet gets (D7 §5.4 → D5 §8): the
/// computed values of [engine] (one is built over the section when none is
/// given), and for a section cell the section's own plain text, as the
/// serializer expands an embed in place. One cell is its bare value; a larger
/// range is the projection's table, through the one plain-text emitter.
WebworkSheetClip webworkCopySheetCells(
  WebworkSection section,
  WebworkCellRect rect, {
  SheetEngine? engine,
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
}) {
  const codec = WebworkSheetCodec();
  final sheet = codec.sheetFromSection(section);
  engine ??= SheetEngine.forSection(section, resolver: resolver);
  final document = section.document;
  final cells = <CellAddress, WebworkSheetCell>{
    for (final entry in sheet.cells.entries)
      if (rect.contains(entry.key)) entry.key: entry.value,
  };
  String textOf(CellAddress address) {
    final cell = cells[address];
    if (cell == null) return '';
    if (cell.kind == WebworkSheetCellKind.section) {
      final target = document?.resolveRef(cell.ref!, resolver: resolver);
      return target == null
          ? cell.ref!.encode()
          : webworkSectionPlainText(target).trim();
    }
    return engine!.valueOf(address).display;
  }

  final rows = [
    for (var r = rect.topLeft.row; r <= rect.bottomRight.row; r++)
      [
        for (var c = rect.topLeft.column; c <= rect.bottomRight.column; c++)
          textOf(CellAddress(c, r)),
      ],
  ];
  final text = rect.width == 1 && rect.height == 1
      ? rows.single.single
      : const WebworkPlainTextEmitter().emitText([WebworkTableBlock(rows)]);
  return WebworkSheetClip(
    source: rect,
    cells: cells,
    text: text,
    document: document,
    locator: document == null ? null : resolver.locatorOf(document),
  );
}

/// Pastes [clip] into [host] with its top-left cell at [at] (D7 §5.4), and
/// returns the rectangle written.
///
/// Every cell of the clip's rectangle is written, the empty ones as empty, so
/// a paste replaces what was under it. Formulas shift by the offset from the
/// clip's top-left to [at] ([webworkShiftFormula]); a section cell becomes
/// another transclusion of the same section, and [host] gains an embedded
/// child slot for a section it held no slot for — the cell is a place of the
/// reference, and a reference without its slot is not one (D5 §3.2).
///
/// Into **another document** the locators are rebased: a reference keeps
/// naming the section it named, written relative to the document it now sits
/// in (format spec §4.1). That needs both documents' locators — from [clip]
/// and from [resolver] — and where either is unknown the references are
/// written as they were.
///
/// Refused with a [WebworkReferenceRefused], before anything is written, when
/// a pasted section cell would make [host] embed itself, or when a rebased
/// locator crosses a storage backend (D3 §2.2). One undo group, labelled
/// [label].
WebworkCellRect webworkPasteSheetCells({
  required WebworkSection host,
  required WebworkSheetClip clip,
  required CellAddress at,
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  String label = 'Paste cells',
}) {
  final document = _documentOf(host);
  final rebase = _rebaser(clip, document, resolver);
  final columns = at.column - clip.source.topLeft.column;
  final rows = at.row - clip.source.topLeft.row;
  final writes = <CellAddress, WebworkSheetCell?>{};
  for (var r = clip.source.topLeft.row; r <= clip.source.bottomRight.row; r++) {
    for (var c = clip.source.topLeft.column;
        c <= clip.source.bottomRight.column;
        c++) {
      final cell = clip.cells[CellAddress(c, r)];
      writes[CellAddress(c + columns, r + rows)] = cell == null
          ? null
          : _moved(cell, columns: columns, rows: rows, rebase: rebase);
    }
  }
  _write(host, writes, resolver: resolver, label: label);
  return WebworkCellRect(
    at,
    CellAddress(
      at.column + clip.source.width - 1,
      at.row + clip.source.height - 1,
    ),
  );
}

/// Which way [webworkFillSheetCells] fills.
enum WebworkSheetFill {
  /// The top row of the range into every row below it.
  down,

  /// The left column of the range into every column right of it.
  right,
}

/// Fills [range] of [host] from its first row ([WebworkSheetFill.down]) or
/// first column ([WebworkSheetFill.right]), shifting formulas by each target's
/// distance from its source exactly as a paste would (D7 §2.2).
///
/// Returns whether anything changed; a range one row high filled down (or one
/// column wide filled right) has nothing to fill and records nothing. One undo
/// group.
bool webworkFillSheetCells({
  required WebworkSection host,
  required WebworkCellRect range,
  required WebworkSheetFill direction,
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  String? label,
}) {
  const codec = WebworkSheetCodec();
  final sheet = codec.sheetFromSection(host);
  final writes = <CellAddress, WebworkSheetCell?>{};
  final top = range.topLeft;
  final bottom = range.bottomRight;
  if (direction == WebworkSheetFill.down) {
    for (var c = top.column; c <= bottom.column; c++) {
      final source = sheet.cells[CellAddress(c, top.row)];
      for (var r = top.row + 1; r <= bottom.row; r++) {
        writes[CellAddress(c, r)] = source == null
            ? null
            : _moved(source, columns: 0, rows: r - top.row);
      }
    }
  } else {
    for (var r = top.row; r <= bottom.row; r++) {
      final source = sheet.cells[CellAddress(top.column, r)];
      for (var c = top.column + 1; c <= bottom.column; c++) {
        writes[CellAddress(c, r)] = source == null
            ? null
            : _moved(source, columns: c - top.column, rows: 0);
      }
    }
  }
  if (writes.isEmpty) return false;
  return _write(
    host,
    writes,
    resolver: resolver,
    label: label ??
        (direction == WebworkSheetFill.down ? 'Fill down' : 'Fill right'),
  );
}

/// Empties every cell of [range] in [host] (D7 §5.3 *Clear cell*).
///
/// A section cell loses its `$ref` and nothing else: the section itself and
/// [host]'s child slot for it stay, so the section is still in the document,
/// still in the tree, and drawn after the body where the cell no longer places
/// it (D5 §1.1). Returns whether anything changed. One undo entry.
bool webworkClearSheetCells(
  WebworkSection host,
  WebworkCellRect range, {
  String label = 'Clear cells',
}) =>
    _write(
      host,
      {
        for (var r = range.topLeft.row; r <= range.bottomRight.row; r++)
          for (var c = range.topLeft.column; c <= range.bottomRight.column; c++)
            CellAddress(c, r): null,
      },
      label: label,
    );

/// Writes [height] as row [row]'s D7 §1.1 `rows:` override in [host] — what
/// dragging the row divider sets. Null removes the override, so the row goes
/// back to the §6 default. Returns whether the body changed. One undo entry.
bool webworkSetSheetRowHeight(
  WebworkSection host,
  int row,
  double? height, {
  String? label,
}) {
  const codec = WebworkSheetCodec();
  final sheet = codec.sheetFromSection(host);
  sheet.rows.removeWhere((override) => override.row == row);
  if (height != null) sheet.rows.add(WebworkSheetRow(row: row, height: height));
  return codec.storeSheetInSection(
        host,
        sheet,
        label: label ?? 'Row $row height',
      ) !=
      null;
}

/// Writes [width] as column [column]'s (0-based) `columns.width` in [host] —
/// what resizing the column sets. Returns whether the body changed. One undo
/// entry.
bool webworkSetSheetColumnWidth(
  WebworkSection host,
  int column,
  double width, {
  String? label,
}) {
  const codec = WebworkSheetCodec();
  final sheet = codec.sheetFromSection(host);
  if (column < 0 || column >= sheet.columns.length) {
    throw RangeError.index(column, sheet.columns, 'column');
  }
  final key = sheet.columns[column].key;
  sheet.columns[column] = WebworkSheetColumn(key: key, width: width);
  return codec.storeSheetInSection(
        host,
        sheet,
        label: label ?? 'Column $key width',
      ) !=
      null;
}

WebworkDocument _documentOf(WebworkSection host) {
  if (host.type != WebworkSectionType.spreadsheet) {
    throw StateError('Section ${host.id} is ${host.type.name}, not spreadsheet');
  }
  final document = host.document;
  if (document == null) throw StateError('Section ${host.id} has no document');
  return document;
}

/// [cell] as it reads moved by [columns]/[rows], with its references
/// rewritten through [rebase] when it is pasted into another document.
WebworkSheetCell _moved(
  WebworkSheetCell cell, {
  required int columns,
  required int rows,
  WebworkRef Function(WebworkRef ref)? rebase,
}) =>
    switch (cell.kind) {
      WebworkSheetCellKind.value => cell,
      WebworkSheetCellKind.section =>
        rebase == null ? cell : WebworkSheetCell.section(rebase(cell.ref!)),
      WebworkSheetCellKind.formula => WebworkSheetCell.formula(
          webworkShiftFormula(
            cell.formula!,
            columns: columns,
            rows: rows,
            sheet: rebase == null
                ? null
                : (written) {
                    final WebworkRef ref;
                    try {
                      ref = WebworkRef.parse(written);
                    } on FormatException {
                      return null;
                    }
                    return rebase(ref).encode();
                  },
          ),
        ),
    };

/// How a reference copied in [clip]'s document is written in [target], or
/// null when nothing changes: the same document, or a document pair whose
/// locators are not both known.
WebworkRef Function(WebworkRef ref)? _rebaser(
  WebworkSheetClip clip,
  WebworkDocument target,
  WebworkDocumentResolver resolver,
) {
  final source = clip.document;
  if (source == null || identical(source, target)) return null;
  final from = clip.locator ?? resolver.locatorOf(source);
  final to = resolver.locatorOf(target);
  if (from == null || to == null) return null;
  return (ref) {
    final written = ref.documentLocator;
    final named =
        written == null ? from : webworkAbsoluteLocator(base: from, ref: written);
    if (named == to) return ref.toInternal();
    return ref.toExternal(webworkRelativeLocator(from: to, to: named));
  };
}

/// Writes [writes] (null empties the cell) into [host] with the slots the
/// section cells among them need, as one group. Refuses before writing.
bool _write(
  WebworkSection host,
  Map<CellAddress, WebworkSheetCell?> writes, {
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  required String label,
}) {
  final document = _documentOf(host);
  const codec = WebworkSheetCodec();
  final sheet = codec.sheetFromSection(host);

  final slotted = {for (final child in host.children) child.ref};
  final newSlots = <WebworkRef>[];
  for (final cell in writes.values) {
    final ref = cell?.ref;
    if (ref == null || slotted.contains(ref) || newSlots.contains(ref)) {
      continue;
    }
    webworkCheckReferenceBackend(holder: document, ref: ref, resolver: resolver);
    final cycle =
        webworkReferenceCycle(host: host, ref: ref, resolver: resolver);
    if (cycle != null) {
      final names = [
        for (final section in cycle)
          section.headline.isNotEmpty ? section.headline : section.id,
      ];
      throw WebworkReferenceRefused(
        WebworkReferenceRefusal.cycle,
        'the pasted section would make this sheet embed itself: '
        '${names.join(' → ')}.',
        cycle: names,
      );
    }
    newSlots.add(ref);
  }

  var widest = sheet.columns.length - 1;
  for (final entry in writes.entries) {
    final cell = entry.value;
    if (cell == null) {
      sheet.cells.remove(entry.key);
    } else {
      sheet.cells[entry.key] = cell;
      if (entry.key.column > widest) widest = entry.key.column;
    }
  }
  // A paste past the last column brings the columns it lands in with it: a
  // cell in a column the body does not declare is a cell no grid draws.
  for (var c = sheet.columns.length; c <= widest; c++) {
    sheet.columns.add(
      WebworkSheetColumn(key: CellAddress.lettersFromColumnIndex(c)),
    );
  }

  var changed = false;
  document.runGroup(label, () {
    changed = codec.storeSheetInSection(host, sheet, label: label) != null;
    for (final ref in newSlots) {
      document.insertChild(host.id, null, ref, embedded: true, label: label);
      changed = true;
    }
  });
  return changed;
}
